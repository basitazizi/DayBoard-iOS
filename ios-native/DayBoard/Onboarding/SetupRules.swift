import Foundation

// The plain rules behind first-run setup. Nothing here knows about SwiftUI or Supabase, so they can be
// checked with the command-line tests (Tests/run.sh).

/// What fills someone's days. The raw values are what setup has always saved.
/// In the order their colours run around the D.
nonisolated enum SetupFocus: String, CaseIterable, Hashable {
    case habits, school, work, projects

    var title: String {
        switch self {
        case .habits: "Habits & health"
        case .school: "School"
        case .work: "Work"
        case .projects: "Side projects"
        }
    }

    var symbol: String {
        switch self {
        case .habits: "heart.fill"
        case .school: "graduationcap.fill"
        case .work: "briefcase.fill"
        case .projects: "hammer.fill"
        }
    }

    /// The app colour it wears (a `Palette` key).
    var colorKey: String {
        switch self {
        case .habits: "green"
        case .school: "blue"
        case .work: "violet"
        case .projects: "orange"
        }
    }

    /// A guess from the words, only used for the colour and the event category.
    static func guess(_ text: String) -> SetupFocus {
        func says(_ words: String) -> Bool {
            text.range(of: "\\b(\(words))\\b", options: [.regularExpression, .caseInsensitive]) != nil
        }
        if says("class|lecture|lab|exam|midterm|final|quiz|essay|homework|study|read|reading|assignment") { return .school }
        if says("gym|run|walk|yoga|water|sleep|workout|exercise|doctor|dentist|meditate|swim") { return .habits }
        if says("shift|meeting|email|work|client|report|invoice|interview") { return .work }
        return .projects
    }
}

/// A task or event added during setup, kept on the phone until it can be saved to the board.
nonisolated struct SetupPlan: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    /// The day (and time, with `hasTime`). A task can have none.
    var date: Date?
    var hasTime = false
    var minutes = 60
    var isEvent = false

    /// A task for "today" is still for today when sign-in happens a day later. Events keep their day.
    func due(now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let date, !isEvent, calendar.startOfDay(for: date) < calendar.startOfDay(for: now) else { return date }
        guard hasTime else { return calendar.startOfDay(for: now) }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: now) ?? now
    }

    /// "Today", "Tomorrow", "Friday, 6:00 PM", or "No date".
    func whenText(now: Date = .now, calendar: Calendar = .current) -> String {
        guard let date = due(now: now, calendar: calendar) else { return "No date" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day = switch days {
        case 0: "Today"
        case 1: "Tomorrow"
        case 2...6: date.formatted(.dateTime.weekday(.wide))
        default: date.formatted(.dateTime.month(.abbreviated).day())
        }
        return hasTime ? "\(day), \(date.formatted(date: .omitted, time: .shortened))" : day
    }
}

nonisolated enum SetupOrder {
    /// Keeps things in the order they were added: gone ones drop out, new ones go last.
    static func updated(_ order: [String], with keys: [String]) -> [String] {
        let kept = order.filter(keys.contains)
        return kept + keys.filter { !kept.contains($0) }
    }

    static func headline(count: Int) -> String {
        switch count {
        case 0: "Add three things."
        case 1: "Two more."
        case 2: "One more."
        case 3: "That\u{2019}s a board."
        default: "\(count) things on your board."
        }
    }
}
