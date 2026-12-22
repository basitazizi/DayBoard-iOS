import SwiftUI

// MARK: - Answers

/// What the person told us during setup.
struct SetupAnswers: Codable, Equatable {
    var name = ""
    var focus: Set<String> = []
    var courses: [SetupCourse] = []
    var habits: Set<String> = []
    /// Tasks and events added during setup.
    var plans: [SetupPlan] = []
    /// What Smart Scan found and the person confirmed. The picture itself is never kept.
    var scanned: [ScheduleItem] = []
    /// Today card id (`WidgetSlot.Kind.rawValue`) → shown or not.
    var sections: [String: Bool] = [:]
    var accent = "mono"
    var backdrop = "plain"
    var font = "modern"
    /// What to remind about (`ReminderPlan.Group`), or nil when they chose "Not now".
    var reminders: Set<String>?

    private static let key = "pendingSetup"

    static func load() -> SetupAnswers? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SetupAnswers.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    var firstName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first.map(String.init) ?? ""
    }

    /// The Today cards we suggest for what the day is about.
    static func suggestedSections(for focus: Set<String>) -> [String: Bool] {
        // The timeline already shows what's next, so the big "Now & next" card starts off.
        var on: Set<WidgetSlot.Kind> = [.plan]
        if focus.contains("school") || focus.contains("work") { on.insert(.comingUp) }
        if focus.contains("habits") { on.insert(.habits) }
        if focus.contains("school") || focus.contains("projects") { on.insert(.focus) }
        if focus.isEmpty { on.formUnion([.comingUp, .habits]) }
        return Dictionary(uniqueKeysWithValues: SetupSection.all.map { ($0.kind.rawValue, on.contains($0.kind)) })
    }
}

extension SetupAnswers {
    /// Answers saved by an older version have no `plans` or `scanned`; everything missing gets its default.
    init(from decoder: Decoder) throws {
        self.init()
        let box = try decoder.container(keyedBy: CodingKeys.self)
        name = try box.decodeIfPresent(String.self, forKey: .name) ?? name
        focus = try box.decodeIfPresent(Set<String>.self, forKey: .focus) ?? focus
        courses = try box.decodeIfPresent([SetupCourse].self, forKey: .courses) ?? courses
        habits = try box.decodeIfPresent(Set<String>.self, forKey: .habits) ?? habits
        plans = try box.decodeIfPresent([SetupPlan].self, forKey: .plans) ?? plans
        scanned = try box.decodeIfPresent([ScheduleItem].self, forKey: .scanned) ?? scanned
        sections = try box.decodeIfPresent([String: Bool].self, forKey: .sections) ?? sections
        accent = try box.decodeIfPresent(String.self, forKey: .accent) ?? accent
        backdrop = try box.decodeIfPresent(String.self, forKey: .backdrop) ?? backdrop
        font = try box.decodeIfPresent(String.self, forKey: .font) ?? font
        reminders = try box.decodeIfPresent(Set<String>.self, forKey: .reminders)
    }

    /// Everything added so far, whatever kind it is.
    var things: [SetupThing] {
        courses.map {
            SetupThing(key: "course-\($0.id)", title: $0.code.trimmingCharacters(in: .whitespaces).isEmpty ? $0.name : $0.code,
                       detail: [$0.daysText, DayKey.timeLabel($0.start)].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                       symbol: "graduationcap.fill", focus: .school)
        }
        + scanned.map { item in
            SetupThing(key: "scan-\(item.id)", title: item.title.isEmpty ? item.courseCode : item.title, detail: Self.detail(item),
                       symbol: item.kind == .event ? "calendar" : item.kind == .classItem ? "graduationcap.fill" : "doc.text.fill",
                       focus: item.kind == .event ? .work : .school)
        }
        + habits.sorted().map { name in
            SetupThing(key: "habit-\(name)", title: name, detail: "Every day",
                       symbol: habitIdeas.first { $0.name == name }?.symbol ?? "flame.fill", focus: .habits)
        }
        + plans.map {
            SetupThing(key: "plan-\($0.id)", title: $0.title, detail: $0.whenText(),
                       symbol: $0.isEvent ? "calendar" : "checkmark", focus: .guess($0.title))
        }
    }

    private static func detail(_ item: ScheduleItem) -> String {
        let day = item.kind == .classItem
            ? item.weekdays.sorted().map { ClassEditor.dayNames[$0] }.joined(separator: ", ")
            : item.date.flatMap { DayKey.date($0) }?.formatted(.dateTime.month(.abbreviated).day()) ?? ""
        return [day, item.start.map { DayKey.timeLabel($0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    mutating func remove(_ thing: SetupThing) {
        courses.removeAll { "course-\($0.id)" == thing.key }
        scanned.removeAll { "scan-\($0.id)" == thing.key }
        habits = habits.filter { "habit-\($0)" != thing.key }
        plans.removeAll { "plan-\($0.id)" == thing.key }
    }

    /// Scanning the same page twice doesn't add it twice.
    mutating func add(scanned items: [ScheduleItem]) {
        for item in items where !scanned.contains(where: {
            $0.title.lowercased() == item.title.lowercased() && $0.date == item.date && $0.start == item.start && $0.weekdays == item.weekdays
        }) { scanned.append(item) }
    }
}

/// One thing added during setup, as shown in the list and as a square of the D.
struct SetupThing: Identifiable, Hashable {
    let key: String
    let title: String
    let detail: String
    let symbol: String
    let focus: SetupFocus
    var id: String { key }
}

extension SetupFocus {
    var color: Color { Palette.named(colorKey, custom: nil).accent }
    /// Text and icons on top of `color`.
    var onColor: Color { .dynamic("#ffffff", "#0f1116") }
}

extension SetupPlan {
    /// The row to save, the same as one added with the + button.
    var newItem: NewItem {
        guard isEvent, let date else { return .task(title: title, due: due(), hasTime: hasTime, priority: "medium") }
        let category = switch SetupFocus.guess(title) {
        case .school: "school"
        case .work: "work"
        default: "personal"
        }
        return .event(title: title, start: date, end: date.addingTimeInterval(TimeInterval(minutes * 60)), category: category)
    }
}

/// A class added during setup.
struct SetupCourse: Codable, Identifiable, Hashable {
    var id = UUID()
    var code = ""
    var name = ""
    /// 0 = Sunday … 6 = Saturday.
    var days: Set<Int> = [1, 3]
    /// Minutes after midnight.
    var start = 10 * 60
    var end = 11 * 60 + 15
    var tone = "teal"

    var daysText: String {
        // In English like the web writes them ("Mon, Wed"), whatever the phone's language.
        days.sorted().map { ClassEditor.dayNames[$0] }.joined(separator: ", ")
    }

    var timeText: String { "\(DayKey.timeLabel(start)) – \(DayKey.timeLabel(end))" }

    /// The row the web app writes for a class.
    var row: Backend.Row {
        [
            "code": .string(code.trimmingCharacters(in: .whitespaces)),
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "days": days.isEmpty ? .null : .string(daysText),
            "start_time": .string(TodayWidget.time(start)),
            "end_time": .string(TodayWidget.time(end)),
            "room": .null,
            "color": .string(tone)
        ]
    }
}

/// A card that can go on Today, as offered during setup.
struct SetupSection: Identifiable {
    let kind: WidgetSlot.Kind
    let title: String
    let icon: String
    let tone: Tone
    var id: String { kind.rawValue }

    static let all: [SetupSection] = [
        .init(kind: .plan, title: "Your day, as a timeline", icon: "list.bullet", tone: .accent),
        .init(kind: .upNext, title: "Big “Now & next” card", icon: "clock.fill", tone: .rose),
        .init(kind: .comingUp, title: "Due soon", icon: "calendar.badge.clock", tone: .amber),
        .init(kind: .habits, title: "Habits", icon: "flame.fill", tone: .green),
        .init(kind: .focus, title: "Focus timer", icon: "timer", tone: .blue),
        .init(kind: .brief, title: "Daily brief", icon: "sparkles", tone: .teal),
        .init(kind: .quote, title: "Daily motivation", icon: "quote.opening", tone: .accent)
    ]
}

/// Ready-made habits to pick during setup: name, icon key (as the web saves it), SF Symbol.
let habitIdeas: [(name: String, icon: String, symbol: String)] = [
    ("Drink water", "droplet", "drop.fill"), ("Exercise", "dumbbell", "dumbbell.fill"),
    ("Read 20 minutes", "book", "book.fill"), ("Meditate", "leaf", "leaf.fill"),
    ("Sleep by 11", "target", "moon.fill"), ("Study 1 hour", "book", "graduationcap.fill")
]
