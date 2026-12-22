import Foundation
import Supabase

// Data helpers for the tools in More: habits (lib/streaks.ts), notes, focus history
// (lib/focus-history.ts), and Canvas (api/canvas).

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

// MARK: - Website API (Canvas)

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
