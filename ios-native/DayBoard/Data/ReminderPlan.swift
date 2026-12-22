import Foundation

// Which reminders should be waiting on the phone, worked out with plain values so it can be checked
// without a simulator (Tests/ReminderTests.swift). Reminders.swift hands the result to iOS.

nonisolated enum ReminderPlan {
    /// iOS keeps at most 64 waiting notifications per app. A few are left for the focus timer.
    static let limit = 60
    /// How far ahead reminders are set, so they still arrive if DayBoard isn't opened for a while.
    static let days = 14
    static let prefix = "dayboard-"

    /// What the person can switch on or off by itself.
    enum Group: String, CaseIterable, Codable { case classes, exams, tasks }

    /// Something with a time, on one day.
    struct Entry: Equatable {
        var id: String
        var day: String
        var title: String
        var detail = ""
        /// Minutes after midnight: when it starts, or when it's due.
        var minute: Int
        var isDue = false
        var group = Group.classes
    }

    struct Reminder: Equatable {
        var id: String
        var title: String
        var isDue: Bool
        var minute: Int
        var detail: String
        var fire: Date
        /// The words to show, for anything that isn't "Starts at" or "Due at".
        var body: String?
    }

    /// The soonest reminders that are still in the future, earliest first.
    static func reminders(for entries: [Entry], groups: Set<Group> = Set(Group.allCases), lead: Int, now: Date, calendar: Calendar = .current) -> [Reminder] {
        var seen = Set<String>()
        return entries.compactMap { entry -> Reminder? in
            guard groups.contains(entry.group), let start = date(entry.day, entry.minute, calendar) else { return nil }
            let fire = start.addingTimeInterval(TimeInterval(-lead * 60))
            let id = "\(prefix)\(entry.id)-\(entry.day)"
            guard fire > now, seen.insert(id).inserted else { return nil }
            return Reminder(id: id, title: entry.title, isDue: entry.isDue, minute: entry.minute, detail: entry.detail, fire: fire)
        }
        .sorted { ($0.fire, $0.id) < ($1.fire, $1.id) }
        .prefix(limit).map { $0 }
    }

    private static func date(_ day: String, _ minute: Int, _ calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: minute / 60, minute: minute % 60))
    }

    /// The morning plan arrives at 8:00 AM.
    static let morningMinute = 8 * 60

    /// One message for each morning that has something on it.
    static func mornings(_ days: [(day: String, body: String)], now: Date, calendar: Calendar = .current) -> [Reminder] {
        days.compactMap { item in
            guard !item.body.isEmpty, let fire = date(item.day, morningMinute, calendar), fire > now else { return nil }
            return Reminder(id: "\(prefix)morning-\(item.day)", title: "Your day", isDue: false, minute: morningMinute, detail: "", fire: fire, body: item.body)
        }
    }

    /// Reminders and morning plans share the places iOS gives us: the soonest win.
    static func together(_ a: [Reminder], _ b: [Reminder]) -> [Reminder] {
        (a + b).sorted { ($0.fire, $0.id) < ($1.fire, $1.id) }.prefix(limit).map { $0 }
    }

    /// Waiting reminders that no longer belong: finished, moved, deleted, or from another account.
    static func outdated(waiting: [String], keeping: [Reminder], except: Set<String>) -> [String] {
        let wanted = Set(keeping.map(\.id))
        return waiting.filter { $0.hasPrefix(prefix) && !except.contains($0) && !wanted.contains($0) }
    }

    enum Permission: Equatable { case unknown, granted, denied }

    /// iOS lists DayBoard under Notifications only after the app has asked once on this install. The
    /// Reminders switch is saved with the account, so it can already be on when the phone was never asked.
    static func shouldAsk(remindersOn: Bool, permission: Permission) -> Bool {
        remindersOn && permission == .unknown
    }
}
