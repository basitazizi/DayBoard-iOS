import AppIntents
import Foundation

// Compiled into both the app and the widget extension. The app writes a small summary of the
// day here whenever its data changes; the Home Screen and Lock Screen widgets only read it.
// Nothing here talks to the network.

nonisolated struct WidgetSnapshot: Codable, Hashable, Sendable {
    /// One thing on the day, already formatted for the widget.
    struct Item: Codable, Hashable, Sendable, Identifiable {
        /// "rowID|day|minute": the same id the Live Activity uses, so the app can find it again.
        var id: String
        var title: String
        /// "2 PM – 3:15 PM", "Due 5 PM", "All day", in the person's clock style.
        var time: String
        /// Class, room or place.
        var detail: String
        var icon: String
        /// Minutes from midnight. Nil for all-day things and things with no time.
        var start: Int?
        var end: Int?
        var allDay: Bool
        var done: Bool
        /// Tasks and assignments get a checkbox.
        var canComplete: Bool
        var isExam: Bool
        var tintLight: String
        var tintDark: String
        /// For "Due soon": "Tomorrow", "Fri". Optional so older saved data still loads.
        var dayLabel: String?

        /// When it stops being "next": its end, else its start, else never (until the day ends).
        var over: Int? { allDay ? nil : (end ?? start) }
    }

    /// "yyyy-MM-dd" of the day this describes.
    var day: String
    var items: [Item]
    /// Work due in the next few days (not today), soonest first.
    var dueSoon: [Item]
    /// The first open stretch later today, in minutes from midnight.
    var freeStart: Int?
    var freeEnd: Int?
    /// "1h 30m".
    var freeLabel: String?
    var accentLight: String
    var accentDark: String
    var signedIn: Bool

    /// Things you can finish or attend: all-day notes don't count toward progress.
    var counted: [Item] { items.filter { !$0.allDay } }

    /// How many are done at `minute`. Classes and events count once they're over.
    func finished(at minute: Int) -> Int {
        counted.filter { item in
            if item.canComplete { return item.done }
            guard let over = item.over else { return false }
            return over <= minute
        }.count
    }

    func progress(at minute: Int) -> Double {
        let total = counted.count
        return total == 0 ? 0 : Double(finished(at: minute)) / Double(total)
    }

    /// What's coming up at `minute`, in order: whatever is happening now first, then what's next,
    /// then open work with no time. Done things and things that are over are left out.
    func upcoming(at minute: Int) -> [Item] {
        let open = items.filter { !$0.done && !$0.allDay }
        let timed = open.filter { $0.start != nil }.filter { item in
            if item.canComplete { return true }
            return (item.over ?? 0) > minute
        }
        let untimed = open.filter { $0.start == nil }
        return timed.sorted { ($0.start ?? 0) < ($1.start ?? 0) } + untimed
    }

    /// The minutes in the day when the widget should redraw by itself: every start and end.
    var changeMinutes: [Int] {
        Array(Set(items.flatMap { [$0.start, $0.end].compactMap { $0 } })).sorted()
    }

    /// The same item marked done (or not), so a widget can show the tap at once.
    func marking(_ id: String, done: Bool) -> WidgetSnapshot {
        var copy = self
        if let index = copy.items.firstIndex(where: { $0.id == id }) { copy.items[index].done = done }
        if let index = copy.dueSoon.firstIndex(where: { $0.id == id }) { copy.dueSoon[index].done = done }
        return copy
    }

    static let signedOut = WidgetSnapshot(day: "", items: [], dueSoon: [], accentLight: "6D5EF5", accentDark: "8B7FFF", signedIn: false)
}

// MARK: - Storage

/// Where the app and the widgets meet. Needs the App Group on both targets; without it the
/// widget sees nothing and asks you to open DayBoard.
nonisolated enum WidgetStore {
    static let group = "group.dev.dayboard.app"
    static let kind = "DayBoardToday"
    private static let key = "widget-snapshot"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    static func load() -> WidgetSnapshot? {
        guard let data = defaults?.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    /// Returns false when nothing changed, so the caller can skip reloading the widgets.
    @discardableResult
    static func save(_ snapshot: WidgetSnapshot) -> Bool {
        // Sorted keys, so the same day always gives the same bytes and nothing redraws for no reason.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(snapshot) else { return false }
        if defaults?.data(forKey: key) == data { return false }
        defaults?.set(data, forKey: key)
        return true
    }

    static func clear() { defaults?.removeObject(forKey: key) }
}

// MARK: - The checkbox

/// The app sets this when it launches. Like the Live Activity buttons, iOS runs this in the app,
/// so the tick is saved to your account the same way as a tick in the app.
enum WidgetActions {
    static var toggle: ((_ itemID: String) async -> Void)?
}

struct WidgetToggleIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Check off"
    static let isDiscoverable = false
    @Parameter(title: "Item") var itemID: String

    init() {}
    init(itemID: String) { self.itemID = itemID }

    @MainActor func perform() async throws -> some IntentResult {
        await WidgetActions.toggle?(itemID)
        return .result()
    }
}
