import Foundation
import Supabase

// Rows from the same Supabase tables the web app uses. Field names follow the columns
// (decoded from snake_case), and anything optional in the database is optional here.

struct TaskItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var description: String?
    var dueDate: String?
    var dueTime: String?
    var priority: String?
    var status: String?
    var estimatedMinutes: Int?
    var actualMinutes: Int?
    var category: String?
    var courseId: String?
    var completedAt: String?
    var createdAt: String?
    var progressPercent: Int?
    var steps: [TaskStep]?

    var isDone: Bool { status == "completed" }
}

/// One step of a task or assignment, stored in the `steps` JSON column (same shape as the web).
struct TaskStep: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var done: Bool
    var minutes: Int?

    init(id: String = "step-" + UUID().uuidString.prefix(8).lowercased(), title: String, done: Bool = false, minutes: Int? = nil) {
        self.id = id; self.title = title; self.done = done; self.minutes = minutes
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? "step-" + UUID().uuidString.prefix(8).lowercased()
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        done = (try? c.decode(Bool.self, forKey: .done)) ?? false
        minutes = try? c.decode(Int.self, forKey: .minutes)
    }

    static func json(_ steps: [TaskStep]) -> AnyJSON {
        .array(steps.map { step in
            var object: Backend.Row = ["id": .string(step.id), "title": .string(step.title), "done": .bool(step.done)]
            if let minutes = step.minutes { object["minutes"] = .integer(minutes) }
            return .object(object)
        })
    }
}

struct EventItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var eventDate: String
    var startTime: String?
    var endTime: String?
    var allDay: Bool?
    var category: String?
    var location: String?
    var description: String?
    var priority: String?
    var linkedTaskId: String?
    var autoPlanned: Bool?
    var repeatType: String?
    var repeatDays: [Int]?
    var source: String?
    var hidden: Bool?

    var isPlanned: Bool { autoPlanned == true }
    var isImported: Bool { source != nil }
    var repeats: Bool { (repeatType ?? "never") != "never" }

    /// Same rules as the web calendar (lib/agenda.ts `eventOccursOn`).
    func occurs(on key: String) -> Bool {
        if eventDate == key { return true }
        let repeat_ = repeatType ?? "never"
        guard repeat_ != "never", key > eventDate, let day = DayKey.date(key), let start = DayKey.date(eventDate) else { return false }
        let weekday = DayKey.weekday(day)
        switch repeat_ {
        case "daily": return true
        case "weekdays": return (1...5).contains(weekday)
        case "weekly": return weekday == DayKey.weekday(start)
        case "biweekly": return DayKey.days(from: start, to: day) % 14 == 0
        case "monthly": return key.suffix(2) == eventDate.suffix(2)
        case "custom": return (repeatDays ?? []).contains(weekday)
        default: return false
        }
    }
}

struct CourseItem: Codable, Identifiable, Hashable {
    var id: String
    var code: String
    var name: String
    var days: String?
    var startTime: String?
    var endTime: String?
    var room: String?
    var color: String?

    var weekdays: [Int] { DayKey.parseCourseDays(days) }
}

struct AssignmentItem: Codable, Identifiable, Hashable {
    var id: String
    var courseId: String?
    var title: String
    var assignmentType: String?
    var dueDate: String?
    var dueTime: String?
    var status: String?
    var estimatedMinutes: Int?
    var gradeWeight: Double?
    var difficulty: Int?
    var score: Double?
    var source: String?
    var hidden: Bool?
    var actualMinutes: Int?
    var notes: String?
    var steps: [TaskStep]?
    var updatedAt: String?

    var isDone: Bool { status == "submitted" || status == "graded" }
    var isImported: Bool { source != nil }
}

struct ExamItem: Codable, Identifiable, Hashable {
    var id: String
    var courseId: String?
    var title: String
    var examDate: String
    var examTime: String?
    var planStudy: Bool?
    var gradeWeight: Double?
    var score: Double?
    var source: String?
    var hidden: Bool?
    var notes: String?

    var isImported: Bool { source != nil }
}

struct HabitItem: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var icon: String?
    var scheduleType: String?
    var targetDays: [Int]?
    var isActive: Bool?

    var symbol: String {
        switch icon {
        case "dumbbell": "dumbbell.fill"
        case "book": "book.fill"
        case "droplet": "drop.fill"
        case "leaf": "leaf.fill"
        default: "target"
        }
    }

    func isDue(on weekday: Int) -> Bool {
        scheduleType != "scheduled" || (targetDays ?? Array(0...6)).contains(weekday)
    }
}

struct HabitLogItem: Codable, Identifiable, Hashable {
    var id: String
    var habitId: String
    var logDate: String
    var completed: Bool?
}

struct NoteItem: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var content: String?
    var pinned: Bool?
    var updatedAt: String?
    var category: String?
}

// MARK: - Dates

/// The database stores days as "yyyy-MM-dd" and times as "HH:mm" or "HH:mm:ss".
enum DayKey {
    private static let calendar = Calendar.current

    static func key(_ date: Date) -> String { NewItem.dateKey(date) }
    static var today: String { key(.now) }

    static func date(_ key: String) -> Date? {
        let parts = key.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func adding(_ days: Int, to key: String) -> String {
        guard let date = date(key), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return self.key(moved)
    }

    /// 0 = Sunday, like the web app.
    static func weekday(_ date: Date) -> Int { calendar.component(.weekday, from: date) - 1 }

    static func days(from: Date, to: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: from), to: calendar.startOfDay(for: to)).day ?? 0
    }

    /// Minutes from midnight for "HH:mm[:ss]".
    static func minutes(_ time: String?) -> Int? {
        guard let time else { return nil }
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// Follows the DayBoard "24-hour clock" setting (shared with the web app).
    static var use24h = false

    static func timeLabel(_ minutes: Int) -> String {
        let hour = (minutes / 60) % 24, minute = minutes % 60
        if use24h { return String(format: "%02d:%02d", hour, minute) }
        let twelve = hour % 12 == 0 ? 12 : hour % 12
        let suffix = hour < 12 ? "AM" : "PM"
        return minute == 0 ? "\(twelve) \(suffix)" : String(format: "%d:%02d %@", twelve, minute, suffix)
    }

    /// Date and time combined, for pickers.
    static func dateTime(_ key: String, _ time: String?) -> Date {
        let day = date(key) ?? .now
        let mins = minutes(time) ?? 9 * 60
        return calendar.date(bySettingHour: mins / 60, minute: mins % 60, second: 0, of: day) ?? day
    }

    /// "Today", "Tomorrow", "Yesterday", or "Mon, Dec 9".
    static func relativeLabel(_ key: String) -> String {
        if key == today { return "Today" }
        if key == adding(1, to: today) { return "Tomorrow" }
        if key == adding(-1, to: today) { return "Yesterday" }
        guard let date = date(key) else { return key }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// Reads class days such as "Mon, Wed", "MWF", "TTh" or "Tue/Thu" (same rules as the web).
    static func parseCourseDays(_ days: String?) -> [Int] {
        guard let text = days?.lowercased(), !text.isEmpty else { return [] }
        var found = Set<Int>()
        for (word, day) in [("sun", 0), ("mon", 1), ("tue", 2), ("wed", 3), ("thu", 4), ("fri", 5), ("sat", 6)] where text.contains(word) {
            found.insert(day)
        }
        if !found.isEmpty { return found.sorted() }
        let letters = Array(text.filter { $0.isLetter })
        guard !letters.isEmpty, letters.count <= 8, letters.allSatisfy({ "mtwrfsuha".contains($0) }) else { return [] }
        var index = 0
        while index < letters.count {
            let pair = index + 1 < letters.count ? String(letters[index...index + 1]) : ""
            switch pair {
            case "th": found.insert(4); index += 2; continue
            case "tu": found.insert(2); index += 2; continue
            case "su": found.insert(0); index += 2; continue
            case "sa": found.insert(6); index += 2; continue
            default: break
            }
            switch letters[index] {
            case "m": found.insert(1)
            case "t": found.insert(2)
            case "w": found.insert(3)
            case "r": found.insert(4)
            case "f": found.insert(5)
            case "s": found.insert(6)
            case "u": found.insert(0)
            default: break
            }
            index += 1
        }
        return found.sorted()
    }
}

// MARK: - Agenda

/// One thing on a day, whatever table it came from.
struct AgendaEntry: Identifiable, Hashable {
    enum Kind: Hashable { case event, study, classTime, task, assignment, exam }
    enum Source: Hashable {
        case event(EventItem)
        case course(CourseItem)
        case task(TaskItem)
        case assignment(AssignmentItem)
        case exam(ExamItem)
        /// From a calendar on this iPhone. Look only.
        case phone(PhoneEvent)
    }

    let id: String
    let kind: Kind
    let source: Source
    let title: String
    let start: Int?
    let end: Int?
    let due: Int?
    let allDay: Bool
    let detail: String
    let done: Bool
    var planned = false
    var imported = false
    var tone: Tone = .accent

    var phoneEvent: PhoneEvent? { if case let .phone(event) = source { event } else { nil } }

    var sortMinute: Int { start ?? due ?? (allDay ? -1 : 24 * 60) }

    var timeText: String {
        if allDay { return "All day" }
        if let start, let end { return "\(DayKey.timeLabel(start)) – \(DayKey.timeLabel(end))" }
        if let start { return DayKey.timeLabel(start) }
        if let due { return "Due \(DayKey.timeLabel(due))" }
        return "Any time"
    }

    var icon: String {
        switch kind {
        case .event: "calendar"
        case .study: "book.closed"
        case .classTime: "graduationcap"
        case .task: done ? "checkmark.circle.fill" : "circle"
        case .assignment: done ? "checkmark.circle.fill" : "doc.text"
        case .exam: "pencil.and.list.clipboard"
        }
    }

    var label: String {
        switch kind {
        case .event: "Event"
        case .study: "Study"
        case .classTime: "Class"
        case .task: "Task"
        case .assignment: "Assignment"
        case .exam: "Exam"
        }
    }
}
