import ActivityKit
import SwiftUI
import UIKit

/// Keeps one Live Activity (Lock Screen and Dynamic Island) showing the running focus session,
/// else the class or event happening now, else what starts or is due within the hour.
/// iOS only lets the app start one while it's open; after that it counts down by itself.
final class LiveActivities {
    static let shared = LiveActivities()

    /// A running focus session, and what its buttons do.
    struct Focus {
        var item: DayBoardActivity.Item
        var done: () async -> Void
        var skip: () -> Void
    }

    private var auth: AuthStore?
    private var store: DataStore?
    private var focus: Focus?

    func configure(auth: AuthStore, store: DataStore) {
        self.auth = auth
        self.store = store
        LiveActivityActions.perform = { [weak self] id, done in await self?.perform(id, done: done) }
        WidgetActions.toggle = { [weak self] id in await self?.toggleFromWidget(id) }
    }

    /// Redraws the Home Screen and Lock Screen widgets if what they show changed.
    func syncWidgets() {
        guard let store else { return }
        WidgetSync.write(store)
    }

    func setFocus(_ focus: Focus?) {
        self.focus = focus
        Task { await sync() }
    }

    // MARK: Showing

    private var showing: [Activity<DayBoardActivity>] {
        Activity<DayBoardActivity>.activities.filter { $0.activityState == .active || $0.activityState == .stale }
    }

    /// Makes the Live Activity match the day. Cheap when nothing changed.
    func sync() async {
        guard let store, store.phase == .ready, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        guard let state = target(in: store) else { await end(); return }
        let content = ActivityContent(state: state, staleDate: state.changesAt)
        if let activity = showing.first {
            Skipped.lastShown = state.item.id
            if activity.content.state != state { await activity.update(content) }
        } else if Skipped.lastShown == state.item.id {
            // It was on screen and is gone, so the person swiped it away. Leave it off.
            Skipped.add(state.item.id)
        } else if (try? Activity.request(attributes: DayBoardActivity(), content: content)) != nil {
            Skipped.lastShown = state.item.id
        }
    }

    func end() async {
        Skipped.lastShown = nil
        for activity in showing { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func target(in store: DataStore) -> DayBoardActivity.ContentState? {
        if let focus, !Skipped.contains(focus.item.id) {
            return .init(item: focus.item, started: true, next: nil)
        }
        return store.liveState { Skipped.contains($0) }
    }

    // MARK: Buttons

    /// Done finishes a focus session, task or assignment. Classes, events and exams have nothing to
    /// check off, so there both buttons move on to the next thing. Skip never changes your data.
    private func perform(_ id: String, done: Bool) async {
        // Gives the save time to finish when the app was asleep.
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }

        if id.hasPrefix("focus-") {
            if let focus, focus.item.id == id {
                if done { await focus.done() } else { focus.skip() }
            }
            await wake()
            await sync()
            return
        }

        if !done { Skipped.add(id) }
        await wake()
        guard let store, store.phase == .ready else { return }
        if done {
            if let entry = store.liveEntry(id), entry.canComplete {
                if !entry.done { store.toggleDone(entry) }
            } else {
                Skipped.add(id)
            }
        }
        await sync()
        await store.lastSave?.value
        // If the save failed the item is open again, so show it again.
        await sync()
    }

    /// The checkbox on a widget. Ticks the task or assignment (or unticks it) and redraws the widgets.
    private func toggleFromWidget(_ id: String) async {
        let background = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(background) }

        // Show the tick straight away, before the save.
        if let shown = WidgetStore.load(), let item = shown.items.first(where: { $0.id == id }) ?? shown.dueSoon.first(where: { $0.id == id }) {
            WidgetStore.save(shown.marking(id, done: !item.done))
        }
        await wake()
        guard let store, store.phase == .ready else { return }
        if let entry = store.liveEntry(id), entry.canComplete {
            store.toggleDone(entry)
            await store.lastSave?.value
        }
        // Whatever happened, the widget now shows what's really saved.
        WidgetSync.write(store)
        await sync()
    }

    /// iOS may start the app just for a button press, before any screen has loaded the data.
    private func wake() async {
        guard let auth, let store, store.phase != .ready else { return }
        if auth.state == .loading {
            let listening = Task { await auth.start() }
            for _ in 0..<50 where auth.state == .loading { try? await Task.sleep(for: .milliseconds(100)) }
            listening.cancel()
        }
        switch auth.state {
        case .signedIn, .guest: await store.load(userID: auth.userID)
        case .signedOut: await end()
        case .loading: break
        }
    }

    /// Items skipped or swiped away, kept on this phone only.
    private enum Skipped {
        private static let key = "live-activity-skipped"

        static func contains(_ id: String) -> Bool { (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(id) }
        static func add(_ id: String) {
            guard !contains(id) else { return }
            UserDefaults.standard.set(Array(((UserDefaults.standard.stringArray(forKey: key) ?? []) + [id]).suffix(60)), forKey: key)
        }

        /// What was last on screen. Installing an update also clears Live Activities, so this only
        /// counts for the same install; otherwise an update would look like a swipe.
        static var lastShown: String? {
            get {
                let saved = UserDefaults.standard.stringArray(forKey: "live-activity-shown") ?? []
                return saved.count == 2 && saved[1] == Bundle.main.bundlePath ? saved[0] : nil
            }
            set { UserDefaults.standard.set(newValue.map { [$0, Bundle.main.bundlePath] }, forKey: "live-activity-shown") }
        }
    }
}

extension DataStore {
    /// How long before it starts something shows up.
    private static let liveLead = 60

    /// The day and time are part of the id, so skipping today's class leaves the next one alone.
    func liveID(_ entry: AgendaEntry, on day: String) -> String {
        "\(entry.id)|\(day)|\(entry.start ?? entry.due ?? 0)"
    }

    func liveEntry(_ id: String) -> AgendaEntry? {
        let parts = id.split(separator: "|")
        guard parts.count == 3 else { return nil }
        let day = String(parts[1])
        return glanceAgenda(on: day).first { $0.id == String(parts[0]) }
    }

    /// The class or event happening now, else the next thing starting or due within the hour.
    func liveState(now: Date = .now, skipping skipped: (String) -> Bool) -> DayBoardActivity.ContentState? {
        let day = DayKey.key(now)
        let current = Self.minutes(of: now)
        let entries = glanceAgenda(on: day).filter { entry in
            !entry.allDay && !entry.done && (entry.start ?? entry.due) != nil && !skipped(liveID(entry, on: day))
        }
        let later = entries.filter { ($0.start ?? $0.due!) > current }
        // With two at once, the one that started last is the one you just went to.
        if let active = entries.last(where: { $0.start != nil && $0.start! <= current && ($0.end ?? 0) > current }) {
            return .init(item: liveItem(active, on: day), started: true, next: later.first.map { liveItem($0, on: day) })
        }
        guard let next = later.first, (next.start ?? next.due!) - current <= Self.liveLead else { return nil }
        return .init(item: liveItem(next, on: day), started: false, next: later.dropFirst().first.map { liveItem($0, on: day) })
    }

    private func liveItem(_ entry: AgendaEntry, on day: String) -> DayBoardActivity.Item {
        func date(_ minute: Int) -> Date {
            // Overnight events run to midnight on their first day, which is the start of the next one.
            DayKey.dateTime(minute < 24 * 60 ? day : DayKey.adding(1, to: day), String(format: "%02d:%02d", minute / 60 % 24, minute % 60))
        }
        let start = entry.start ?? entry.due ?? 0
        let end = entry.end.flatMap { $0 > start ? $0 : nil }
        let tint = liveTint(entry)
        return .init(id: liveID(entry, on: day), title: entry.title, detail: entry.detail, label: entry.label,
                     icon: entry.kind == .task ? "checklist" : entry.icon, time: entry.timeText,
                     start: date(start), end: end.map(date), isDeadline: entry.start == nil,
                     tintLight: tint.light, tintDark: tint.dark)
    }

    func liveTint(_ tone: Tone) -> (light: String, dark: String) { liveTint(palette.color(tone)) }
    func liveTint(_ entry: AgendaEntry) -> (light: String, dark: String) { liveTint(palette.color(entry)) }

    private func liveTint(_ shown: Color) -> (light: String, dark: String) {
        let color = UIColor(shown)
        func hex(_ style: UIUserInterfaceStyle) -> String {
            color.resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).hexString
        }
        return (hex(.light), hex(.dark))
    }
}

/// Refreshes the Live Activity when the day changes and, while the app is open, as time passes.
struct LiveActivitySync: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .background { watcher }
            .task {
                while !Task.isCancelled {
                    await LiveActivities.shared.sync()
                    LiveActivities.shared.syncWidgets()
                    try? await Task.sleep(for: .seconds(15))
                }
            }
            .onChange(of: scenePhase) { sync() }
    }

    /// Its own small view, so a data change doesn't redraw the tabs.
    private var watcher: some View {
        Watcher(sync: sync)
    }

    private func sync() {
        Task {
            await LiveActivities.shared.sync()
            LiveActivities.shared.syncWidgets()
        }
    }

    private struct Watcher: View {
        @Environment(DataStore.self) private var store
        let sync: () -> Void

        var body: some View {
            Color.clear
                .onChange(of: store.tasks) { sync() }
                .onChange(of: store.assignments) { sync() }
                .onChange(of: store.events) { sync() }
                .onChange(of: store.courses) { sync() }
                .onChange(of: store.exams) { sync() }
                .onChange(of: store.prefs) { sync() }
                .onChange(of: PhoneCalendars.shared.version) { sync() }
        }
    }
}
