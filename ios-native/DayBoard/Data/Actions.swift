import Foundation

// Quick actions on anything in the agenda (swipe, long-press, the timeline's check button),
// and the time estimates DayBoard suggests for work. Every change can be undone.

extension AgendaEntry {
    /// Tasks and assignments can be checked off.
    var canComplete: Bool { kind == .task || kind == .assignment }

    /// Tasks, assignments and one-off events can move to the next day. Classes and exams can't.
    var canMoveToNextDay: Bool {
        switch source {
        case .task, .assignment: true
        case let .event(event): !event.repeats
        case .course, .exam, .phone: false
        }
    }

    /// The task a focus session would count toward, if there is one.
    var focusTaskID: String? {
        switch source {
        case let .task(task): task.id
        case let .event(event): event.linkedTaskId
        default: nil
        }
    }
}

extension DataStore {
    /// Checks a task or assignment off (or back on), with Undo.
    func toggleDone(_ entry: AgendaEntry) {
        switch entry.source {
        case let .task(task):
            let current = tasks.first { $0.id == task.id } ?? task
            toggleTask(current, undo: true)
        case let .assignment(item):
            let current = assignments.first { $0.id == item.id } ?? item
            setAssignmentDone(current, !current.isDone, undo: true)
        default:
            break
        }
    }

    /// Moves something to the day after the one it's on now, with Undo.
    func moveToNextDay(_ entry: AgendaEntry) {
        switch entry.source {
        case let .task(task): moveToNextDay("tasks", id: task.id, title: task.title, column: "due_date", from: task.dueDate)
        case let .assignment(item): moveToNextDay("assignments", id: item.id, title: item.title, column: "due_date", from: item.dueDate)
        case let .event(event) where !event.repeats:
            moveToNextDay("events", id: event.id, title: event.title, column: "event_date", from: event.eventDate)
        default: break
        }
    }

    func moveToNextDay(_ work: WorkItem) {
        switch work.kind {
        case let .task(task): moveToNextDay("tasks", id: task.id, title: task.title, column: "due_date", from: task.dueDate)
        case let .assignment(item): moveToNextDay("assignments", id: item.id, title: item.title, column: "due_date", from: item.dueDate)
        }
    }

    /// Overdue work and work with no date move to tomorrow, not to the day after they were due.
    private func moveToNextDay(_ table: String, id: String, title: String, column: String, from day: String?) {
        Haptics.tap()
        let today = DayKey.today
        let next = DayKey.adding(1, to: max(day ?? today, today))
        let label = next == DayKey.adding(1, to: today) ? "tomorrow" : DayKey.relativeLabel(next)
        update(table, id: id, [column: .string(next)], undo: "Moved \u{201C}\(title)\u{201D} to \(label)")
    }

    /// Puts a free-time suggestion on the calendar as a study block.
    func schedule(_ free: FreeTime, on day: String = DayKey.today) {
        Haptics.success()
        func time(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }
        var row: Backend.Row = [
            "title": .string(free.title), "event_date": .string(day),
            "start_time": .string(time(free.start)), "end_time": .string(time(free.end)),
            "category": .string("study"), "priority": .string("medium"), "repeat_type": .string("never"),
            "auto_planned": .bool(true), "all_day": .bool(false)
        ]
        if let taskID = free.taskID { row["linked_task_id"] = .string(taskID) }
        Task {
            do {
                try await insert("events", row)
                show(message: "Scheduled \(free.minutes) minutes for \(free.title).")
            } catch {
                show(error: "Couldn't schedule that. Try again.")
            }
        }
    }

    /// How long a piece of work probably takes. Starts from the kind of work ("Read chapter 5"
    /// is about 30 minutes, an essay about 2 hours) and then follows the times you set yourself
    /// on similar work.
    func suggestedMinutes(title: String, type: String? = nil, excluding id: String? = nil) -> Int {
        let bucket = Estimates.bucket(title: title, type: type)
        let mine = tasks.filter { $0.id != id && Estimates.bucket(title: $0.title, type: nil) == bucket }.compactMap(\.estimatedMinutes)
            + assignments.filter { $0.id != id && Estimates.bucket(title: $0.title, type: $0.assignmentType) == bucket }.compactMap(\.estimatedMinutes)
        let set = mine.filter { $0 > 0 }
        guard set.count >= 2 else { return bucket.minutes }
        let average = Double(set.reduce(0, +)) / Double(set.count)
        return max(15, Int((average / 15).rounded()) * 15)
    }
}

enum Estimates {
    /// Choices in the time picker.
    static let choices = [15, 30, 45, 60, 90, 120, 180, 240]

    enum Bucket: Equatable {
        case quick, reading, problems, lab, writing, project, studying, presentation, other

        var minutes: Int {
            switch self {
            case .quick: 15
            case .reading: 30
            case .problems: 45
            case .lab: 60
            case .writing: 120
            case .project: 120
            case .studying: 60
            case .presentation: 90
            case .other: 30
            }
        }
    }

    static func bucket(title: String, type: String?) -> Bucket {
        let text = title.lowercased()
        func has(_ words: [String]) -> Bool {
            words.contains { text.range(of: "\\b\($0)", options: .regularExpression) != nil }
        }
        if has(["email", "call", "text", "reply", "message", "submit", "sign up", "register", "pay", "buy"]) { return .quick }
        if has(["essay", "paper", "report", "draft", "write", "writing"]) || ["paper"].contains(type ?? "") { return .writing }
        if has(["project"]) || type == "project" { return .project }
        if has(["lab"]) || type == "lab" { return .lab }
        if has(["present", "slides", "presentation"]) { return .presentation }
        if has(["study", "review", "exam", "midterm", "final", "quiz", "test"]) || ["quiz", "midterm", "final"].contains(type ?? "") { return .studying }
        if has(["problem", "pset", "homework", "hw", "worksheet", "exercises", "questions"]) || type == "homework" { return .problems }
        if has(["read", "chapter", "pages", "article"]) { return .reading }
        return .other
    }

    /// "45 min", "1h", "1h 30m".
    static func label(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}

/// When each assignment was marked submitted. Tasks save this in `completed_at`; assignments have
/// no such column, so the iPhone keeps the time itself to list the latest submitted first.
enum DoneTimes {
    private static let key = "assignment-done-times"

    static func date(for id: String) -> Date? {
        (UserDefaults.standard.dictionary(forKey: key)?[id] as? Double).map(Date.init(timeIntervalSince1970:))
    }

    static func set(_ date: Date?, for id: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[id] = date?.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Database timestamps, with or without fractions of a second.
    static func parse(_ text: String?) -> Date? {
        guard let text else { return nil }
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}
