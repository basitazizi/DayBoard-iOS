import Foundation
import Supabase

// Data helpers for the tools in More: habits (lib/streaks.ts), notes, focus history
// (lib/focus-history.ts), the assistant (lib/assistant-client.ts) and Canvas (api/canvas).

// MARK: - Habits

extension DataStore {
    private func isRequired(_ habit: HabitItem, _ day: String) -> Bool {
        if habit.scheduleType == "weekly" || habit.scheduleType == "daily" || habit.scheduleType == nil { return true }
        guard let date = DayKey.date(day) else { return true }
        return (habit.targetDays ?? Array(0...6)).contains(DayKey.weekday(date))
    }

    private func previousRequired(_ habit: HabitItem, _ day: String) -> String {
        var cursor = DayKey.adding(-1, to: day)
        for _ in 0..<14 {
            if isRequired(habit, cursor) { return cursor }
            cursor = DayKey.adding(-1, to: cursor)
        }
        return cursor
    }

    /// Days in a row the habit was done, counting only the days it's due (same rule as the web).
    func streak(_ habit: HabitItem, today: String = DayKey.today) -> Int {
        let done = Set(habitLogs.filter { $0.habitId == habit.id && $0.completed != false }.map(\.logDate))
        var cursor = isRequired(habit, today) ? today : previousRequired(habit, today)
        if !done.contains(cursor), cursor == today { cursor = previousRequired(habit, cursor) }
        var count = 0
        for _ in 0..<366 {
            guard done.contains(cursor) else { break }
            count += 1
            cursor = previousRequired(habit, cursor)
        }
        return count
    }

    /// Share of due days the habit was done over the last `days` days (today included).
    func consistency(_ habit: HabitItem? = nil, days: Int = 7, today: String = DayKey.today) -> Double {
        let list = habit.map { [$0] } ?? habits
        var due = 0, done = 0
        for offset in 0..<days {
            let day = DayKey.adding(-offset, to: today)
            for item in list where isRequired(item, day) {
                due += 1
                if isHabitDone(item, on: day) { done += 1 }
            }
        }
        return due == 0 ? 0 : Double(done) / Double(due)
    }

    func dueToday(_ habit: HabitItem) -> Bool { isRequired(habit, DayKey.today) }

    /// Removing a habit keeps its history: it's switched off, like on the web.
    func archiveHabit(_ habit: HabitItem) {
        update("habits", id: habit.id, ["is_active": .bool(false)])
        show(message: "Removed \u{201C}\(habit.name)\u{201D}")
    }

    /// Checks a habit and throws confetti when every habit due today is done.
    func checkIn(_ habit: HabitItem, on day: String = DayKey.today) {
        let wasDone = isHabitDone(habit, on: day)
        toggleHabit(habit, on: day)
        guard !wasDone, day == DayKey.today else { return }
        let due = habits.filter(dueToday)
        if !due.isEmpty, due.allSatisfy({ isHabitDone($0) }) { celebrate() }
    }
}

// MARK: - Focus history

struct FocusRecord: Codable, Identifiable, Hashable {
    var id: String
    var startedAt: Date
    var focusedSeconds: Int
    var taskID: String?
    var reason: String?
}

enum FocusHistory {
    private static var guestURL: URL { URL.applicationSupportDirectory.appending(path: "focus-history.json") }

    static func load(userID: UUID?, days: Int = 60) async -> [FocusRecord] {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now
        guard let userID else {
            guard let data = try? Data(contentsOf: guestURL),
                  let all = try? JSONDecoder().decode([FocusRecord].self, from: data) else { return [] }
            return all.filter { $0.startedAt >= since }
        }
        let rows: [Backend.Row]? = try? await supabase.from("focus_sessions")
            .select("id,started_at,focused_seconds,task_id,focus_reason")
            .eq("user_id", value: userID.uuidString).eq("status", value: "completed")
            .gte("started_at", value: since.ISO8601Format()).order("started_at", ascending: false)
            .execute().value
        return (rows ?? []).compactMap { row in
            guard let id = row["id"]?.stringValue, let started = row["started_at"]?.stringValue,
                  let date = parse(started) else { return nil }
            let seconds = row["focused_seconds"]?.intValue ?? row["focused_seconds"]?.doubleValue.map(Int.init) ?? 0
            return FocusRecord(id: id, startedAt: date, focusedSeconds: seconds, taskID: row["task_id"]?.stringValue, reason: row["focus_reason"]?.stringValue)
        }
    }

    static func parse(_ text: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return full.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Saves a finished session: `focus_sessions` + `task_sessions` for accounts, a file for guests.
    static func save(_ record: FocusRecord, ended: Date, plannedMinutes: Int, breakMinutes: Int, rounds: Int, sound: String, userID: UUID?) async throws {
        guard let userID else {
            var all = (try? JSONDecoder().decode([FocusRecord].self, from: Data(contentsOf: guestURL))) ?? []
            all.insert(record, at: 0)
            try FileManager.default.createDirectory(at: guestURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(Array(all.prefix(500))).write(to: guestURL, options: .atomic)
            return
        }
        let start = record.startedAt.ISO8601Format(), end = ended.ISO8601Format()
        let row: Backend.Row = [
            "id": .string(record.id),
            "user_id": .string(userID.uuidString),
            "task_id": record.taskID.map { .string($0) } ?? .null,
            "focus_reason": record.reason.map { .string($0) } ?? .null,
            "started_at": .string(start),
            "segment_started_at": .string(start),
            "ends_at": .string(end),
            "focus_duration": .integer(plannedMinutes),
            "break_duration": .integer(breakMinutes),
            "long_break_duration": .integer(15),
            "break_frequency": .integer(1),
            "long_break_after": .integer(3),
            "session_number": .integer(rounds),
            "total_rounds": .integer(rounds),
            "status": .string("completed"),
            "phase": .string("focus"),
            "remaining_seconds": .integer(0),
            "focused_seconds": .integer(record.focusedSeconds),
            "music": .string(sound),
            "auto_start": .bool(false),
            "updated_at": .string(end)
        ]
        try await supabase.from("focus_sessions").upsert(row).execute()
        if let task = record.taskID {
            let session: Backend.Row = [
                "user_id": .string(userID.uuidString),
                "task_id": .string(task),
                "focus_session_id": .string(record.id),
                "start_time": .string(start),
                "end_time": .string(end),
                "duration": .integer(record.focusedSeconds / 60),
                "type": .string("focus")
            ]
            _ = try? await supabase.from("task_sessions").upsert(session, onConflict: "focus_session_id").execute()
        }
    }
}

// MARK: - Website API (assistant, Canvas)

enum WebAPI {
    enum Failure: LocalizedError {
        case message(String)
        var errorDescription: String? { if case let .message(text) = self { text } else { nil } }
    }

    static func post(_ path: String, body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: Config.apiBase.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = try? await supabase.auth.session.accessToken {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
            throw Failure.message(json["error"] as? String ?? "Something went wrong (\(status)). Try again in a moment.")
        }
        return json
    }
}

/// One thing the assistant offers to add (web DraftItem).
struct AssistantDraft: Identifiable, Hashable {
    let id = UUID()
    var kind: String
    var title: String
    var date: String?
    var time: String?
    var endTime: String?
    var minutes: Int?
    var priority: String?
    var notes: String?
    var location: String?
    var courseID: String?
    var days: String?
}

/// One change to something that exists (reschedule / complete / delete).
struct AssistantChange: Identifiable, Hashable {
    let id = UUID()
    var action: String
    var target: String
    var targetID: String
    var title: String
    var date: String?
    var time: String?
}

extension DataStore {
    /// What the assistant gets to see, the same fields the web sends (buildAssistantContext).
    func assistantContext(name: String, includeNotes: Bool, focus: [FocusRecord]) -> String {
        let now = Date.now
        let today = DayKey.today
        let work = workItems(now: now).filter { !$0.done }.prefix(40)
        let horizon = DayKey.adding(21, to: today)
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        let weekday = DateFormatter()
        weekday.dateFormat = "EEEE"
        let ctx: [String: Any] = [
            "today": today,
            "display_name": name,
            "weekday": weekday.string(from: now),
            "local_time": time.string(from: now),
            "timezone": TimeZone.current.identifier,
            "classes": courses.map { ["id": $0.id, "code": $0.code, "name": $0.name, "days": $0.days ?? ""] },
            "open_work": work.map { item -> [String: Any] in
                var row: [String: Any] = ["id": item.id, "target": item.isTask ? "task" : "assignment", "title": item.title,
                                          "estimated_minutes": item.estimatedMinutes, "progress_percent": Int(item.progress * 100),
                                          "steps": item.steps.map { ["title": $0.title, "done": $0.done] }]
                row["due_date"] = item.dueDate ?? NSNull()
                row["due_time"] = item.dueTime ?? NSNull()
                row["class"] = item.courseLabel.isEmpty ? NSNull() : item.courseLabel
                return row
            },
            "events": events.filter { ($0.eventDate >= today && $0.eventDate <= horizon) || $0.repeats }.prefix(60).map {
                ["id": $0.id, "target": "event", "title": $0.title, "date": $0.eventDate, "start": $0.startTime ?? "", "end": $0.endTime ?? "",
                 "repeat": $0.repeatType ?? "never", "category": $0.category ?? ""]
            },
            "exams": exams.filter { $0.examDate >= today }.map {
                ["id": $0.id, "target": "exam", "title": $0.title, "date": $0.examDate, "time": $0.examTime ?? "", "class": course($0.courseId)?.name ?? ""]
            },
            "schedule_next_8_days": (0..<8).map { offset -> [String: Any] in
                let day = DayKey.adding(offset, to: today)
                return ["date": day, "items": agenda(on: day).map { entry in
                    "\((entry.start ?? entry.due).map { TodayWidget.time($0) } ?? "") \(entry.title)"
                }]
            },
            "habits": habits.map { ["name": $0.name, "done_today": isHabitDone($0), "streak_days": streak($0)] },
            "focus_history": focus.prefix(60).map { ["date": DayKey.key($0.startedAt), "minutes": $0.focusedSeconds / 60, "task_id": $0.taskID ?? ""] },
            "notes": includeNotes ? notes.map { ["id": $0.id, "title": $0.title, "category": $0.category ?? "Quick", "content": $0.content ?? ""] } : []
        ]
        let data = (try? JSONSerialization.data(withJSONObject: ctx)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Adds a draft the person approved, with the same fields the web writes.
    func add(_ draft: AssistantDraft) async throws {
        switch draft.kind {
        case "event", "class":
            let startMin = DayKey.minutes(draft.time) ?? 9 * 60
            let endMin = DayKey.minutes(draft.endTime) ?? startMin + (draft.minutes ?? 60)
            try await insert("events", [
                "title": .string(draft.title), "event_date": .string(draft.date ?? DayKey.today),
                "start_time": .string(TodayWidget.time(startMin)), "end_time": .string(TodayWidget.time(min(endMin, 23 * 60 + 59))),
                "all_day": .bool(false), "category": .string(draft.kind == "class" ? "school" : "personal"),
                "location": draft.location.map { .string($0) } ?? .null, "repeat_type": .string("never"),
                "auto_planned": .bool(false), "priority": .string("medium"), "status": .string("upcoming")
            ])
        case "assignment":
            try await insert("assignments", [
                "title": .string(draft.title), "course_id": draft.courseID.map { .string($0) } ?? .null,
                "assignment_type": .string("homework"), "due_date": .string(draft.date ?? DayKey.adding(7, to: DayKey.today)),
                "due_time": draft.time.map { .string($0) } ?? .null, "status": .string("not_started"),
                "estimated_minutes": .integer(draft.minutes ?? 60)
            ])
        case "exam":
            try await insert("exams", [
                "title": .string(draft.title), "course_id": draft.courseID.map { .string($0) } ?? .null,
                "exam_date": .string(draft.date ?? DayKey.adding(7, to: DayKey.today)),
                "exam_time": draft.time.map { .string($0) } ?? .null, "plan_study": .bool(true)
            ])
        case "habit":
            try await insert("habits", NewItem.habit(name: draft.title, icon: "target", days: Set(0...6)).row)
        case "note":
            try await insert("notes", ["title": .string(draft.title), "content": .string(draft.notes ?? ""), "pinned": .bool(false), "category": .string("Quick")])
        default:
            try await insert("tasks", [
                "title": .string(draft.title), "description": .string(draft.notes ?? ""),
                "due_date": draft.date.map { .string($0) } ?? .null, "due_time": draft.time.map { .string($0) } ?? .null,
                "priority": .string(draft.priority ?? "medium"), "status": .string("not_started"),
                "estimated_minutes": .integer(draft.minutes ?? 30), "category": .string("Quick"),
                "auto_rollover": .bool(false), "steps": .array([])
            ])
        }
    }

    func apply(_ change: AssistantChange) {
        let table = switch change.target {
        case "assignment": "assignments"
        case "event": "events"
        case "exam": "exams"
        default: "tasks"
        }
        switch change.action {
        case "complete":
            if table == "tasks", let task = tasks.first(where: { $0.id == change.targetID }) { if !task.isDone { toggleTask(task) } }
            else if table == "assignments", let item = assignments.first(where: { $0.id == change.targetID }) { setAssignmentDone(item, true) }
        case "delete":
            remove(table, id: change.targetID, name: change.title)
        default:
            var patch: Backend.Row = [:]
            let dateKey = table == "events" ? "event_date" : table == "exams" ? "exam_date" : "due_date"
            let timeKey = table == "events" ? "start_time" : table == "exams" ? "exam_time" : "due_time"
            if let date = change.date { patch[dateKey] = .string(date) }
            if let time = change.time { patch[timeKey] = .string(time) }
            if !patch.isEmpty { update(table, id: change.targetID, patch) }
        }
    }
}
