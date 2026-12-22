import Foundation
import EventKit
import CryptoKit
import Observation
import UIKit

/// The calendars on this iPhone, shown beside DayBoard's own things. Read only, and only on this
/// phone: what's chosen here is kept in the phone's own settings, never in the account, and events are
/// only ever held in memory.
@Observable
final class PhoneCalendars {
    static let shared = PhoneCalendars()

    enum Access { case notAsked, allowed, blocked }

    private(set) var access = PhoneCalendars.currentAccess
    /// The person chose to connect. Events show only while iOS allows it too.
    private(set) var on = UserDefaults.standard.bool(forKey: Key.on)
    private(set) var calendars: [PhoneCalendarInfo] = []
    private(set) var chosen = Set(UserDefaults.standard.stringArray(forKey: Key.chosen) ?? [])
    private(set) var refreshing = false
    private(set) var refreshedAt: Date?
    /// Goes up whenever the events change, so widgets and the Live Activity can follow.
    private(set) var version = 0
    private var byDay: [String: [PhonePiece]] = [:]

    var countsAsBusy = UserDefaults.standard.object(forKey: Key.busy) as? Bool ?? true {
        didSet { UserDefaults.standard.set(countsAsBusy, forKey: Key.busy); version += 1 }
    }
    /// Off until the person turns it on: widgets and Live Activities can be read on a locked phone.
    var showsInWidgets = UserDefaults.standard.bool(forKey: Key.widgets) {
        didSet { UserDefaults.standard.set(showsInWidgets, forKey: Key.widgets); version += 1 }
    }
    var promptDismissed = UserDefaults.standard.bool(forKey: Key.prompt) {
        didSet { UserDefaults.standard.set(promptDismissed, forKey: Key.prompt) }
    }

    var connected: Bool { on && access == .allowed }
    /// The Calendar tab offers to connect until the person connects or closes the offer.
    var offersToConnect: Bool { !on && access != .blocked && !promptDismissed }

    private enum Key {
        static let on = "phone-calendar-on", chosen = "phone-calendar-chosen", busy = "phone-calendar-busy"
        static let widgets = "phone-calendar-widgets", prompt = "phone-calendar-prompt-dismissed"
        static let all = [on, chosen, busy, widgets, prompt]
    }

    @ObservationIgnored private let reader = CalendarReader()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var request = 0
    /// The days read so far.
    @ObservationIgnored private var range = PhoneCalendars.usualRange()
    @ObservationIgnored private var wantedDay: String?

    private static var currentAccess: Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .allowed
        case .notDetermined: .notAsked
        default: .blocked
        }
    }

    private static func usualRange() -> (from: Date, to: Date) {
        let today = Calendar.current.startOfDay(for: .now)
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: today) ?? today }
        return (day(-60), day(400))
    }

    // MARK: Connecting

    /// Asks iOS for access the first time. Returns true when connected.
    @discardableResult
    func connect() async -> Bool {
        if Self.currentAccess == .notAsked { await reader.ask() }
        access = Self.currentAccess
        guard access == .allowed else { return false }
        on = true
        UserDefaults.standard.set(true, forKey: Key.on)
        start()
        await refresh()
        return true
    }

    /// Stops showing events and forgets everything read. iOS access itself is changed in iPhone Settings.
    func disconnect() {
        pending?.cancel()
        request += 1
        on = false
        byDay = [:]
        calendars = []
        chosen = []
        refreshing = false
        showsInWidgets = false
        for key in [Key.on, Key.chosen, Key.widgets] { UserDefaults.standard.removeObject(forKey: key) }
        // They know where it is now; no need to offer it again.
        promptDismissed = true
        version += 1
    }

    /// After deleting an account, nothing about it stays on the phone.
    func forget() {
        disconnect()
        countsAsBusy = true
        promptDismissed = false
        for key in Key.all { UserDefaults.standard.removeObject(forKey: key) }
    }

    func toggle(_ calendar: PhoneCalendarInfo) {
        if chosen.contains(calendar.id) { chosen.remove(calendar.id) } else { chosen.insert(calendar.id) }
        UserDefaults.standard.set(Array(chosen), forKey: Key.chosen)
        refreshSoon()
    }

    // MARK: Staying up to date

    /// Listens for changes made in Apple Calendar or by a sync, and for the clock or time zone changing.
    func start() {
        guard !started else { return }
        started = true
        for name in [Notification.Name.EKEventStoreChanged, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PhoneCalendars.shared.refreshSoon() }
            }
        }
    }

    private func refreshSoon() {
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await refresh()
        }
    }

    func refresh(asking sources: Bool = false) async {
        access = Self.currentAccess
        guard on else { return }
        guard access == .allowed else {
            // Access was taken away in iPhone Settings: stop showing anything right away.
            if !byDay.isEmpty { byDay = [:]; version += 1 }
            calendars = []
            return
        }
        start()
        request += 1
        let mine = request
        refreshing = true
        let usual = Self.usualRange()
        range = (min(range.from, usual.from), max(range.to, usual.to))
        let found = await reader.calendars(refresh: sources)
        guard mine == request else { return }
        if UserDefaults.standard.object(forKey: Key.chosen) == nil {
            chosen = Set(found.filter(\.suggested).map(\.id))
            UserDefaults.standard.set(Array(chosen), forKey: Key.chosen)
        }
        let events = await reader.events(from: range.from, to: range.to, in: chosen)
        // Something newer started, or the person disconnected meanwhile.
        guard mine == request, on else { return }
        let grouped = Dictionary(grouping: events.flatMap { PhoneEvents.pieces(of: $0) }, by: \.day)
        calendars = found
        if grouped != byDay { byDay = grouped; version += 1 }
        refreshing = false
        refreshedAt = .now
    }

    func pieces(on day: String) -> [PhonePiece] {
        guard connected else { return [] }
        readMoreIfNeeded(day)
        return byDay[day] ?? []
    }

    /// Someone browsing far ahead or back in the calendar: read those months too.
    private func readMoreIfNeeded(_ day: String) {
        guard let date = DayKey.date(day), date < range.from || date >= range.to, wantedDay == nil else { return }
        wantedDay = day
        Task {
            let calendar = Calendar.current
            range = (min(range.from, calendar.date(byAdding: .day, value: -120, to: date) ?? date),
                     max(range.to, calendar.date(byAdding: .day, value: 120, to: date) ?? date))
            wantedDay = nil
            await refresh()
        }
    }

    /// Shows the event's day in Apple Calendar.
    static func openInCalendar(_ event: PhoneEvent) {
        if let url = URL(string: "calshow:\(Int(event.start.timeIntervalSinceReferenceDate))") { UIApplication.shared.open(url) }
    }

    static func openPhoneSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// Reads Apple Calendar away from the main thread. There is deliberately nothing here that writes.
private actor CalendarReader {
    private let store = EKEventStore()

    func ask() async {
        _ = try? await store.requestFullAccessToEvents()
        store.reset()
    }

    func calendars(refresh: Bool) -> [PhoneCalendarInfo] {
        if refresh { store.refreshSourcesIfNecessary() }
        return store.calendars(for: .event).map {
            PhoneCalendarInfo(id: $0.calendarIdentifier, title: $0.title, account: $0.source?.title ?? "",
                              color: Self.hex($0.cgColor), suggested: $0.type != .birthday && $0.type != .subscription)
        }
        .sorted { ($0.suggested ? 0 : 1, $0.account, $0.title) < ($1.suggested ? 0 : 1, $1.account, $1.title) }
    }

    func events(from: Date, to: Date, in chosen: Set<String>) -> [PhoneEvent] {
        let calendars = store.calendars(for: .event).filter { chosen.contains($0.calendarIdentifier) }
        guard !calendars.isEmpty else { return [] }
        var out: [String: PhoneEvent] = [:]
        // iOS returns at most four years at a time.
        var cursor = from
        while cursor < to {
            let end = min(to, cursor.addingTimeInterval(365 * 86_400))
            for event in store.events(matching: store.predicateForEvents(withStart: cursor, end: end, calendars: calendars)) {
                guard event.status != .canceled, let start = event.startDate, let finish = event.endDate,
                      event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true else { continue }
                // Every time a repeating event happens has the same Apple id, so the date is part of ours.
                let raw = "\(event.calendarItemIdentifier) \(Int(start.timeIntervalSince1970))"
                let id = SHA256.hash(data: Data(raw.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
                let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                out[id] = PhoneEvent(id: id, title: title.isEmpty ? "Untitled event" : title, start: start, end: finish, allDay: event.isAllDay,
                                     calendarID: event.calendar.calendarIdentifier, calendarName: event.calendar.title, color: Self.hex(event.calendar.cgColor),
                                     location: (event.location ?? "").components(separatedBy: .newlines).joined(separator: ", ").trimmingCharacters(in: .whitespaces),
                                     notes: String((event.notes ?? "").prefix(2000)), busy: event.availability != .free)
            }
            cursor = end
        }
        return Array(out.values)
    }

    private static func hex(_ color: CGColor?) -> String {
        guard let c = color?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, c.count >= 3 else { return "#8a8f9c" }
        return "#" + c.prefix(3).map { String(format: "%02x", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
    }
}
