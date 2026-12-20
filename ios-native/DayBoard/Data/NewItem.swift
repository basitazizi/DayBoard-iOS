import Foundation
import Supabase

/// Something new from the + sheet. Field names and values match what the web app writes,
/// so items added on the phone show up on dayboard.dev and Android too.
enum NewItem {
    case task(title: String, due: Date?, hasTime: Bool, priority: String)
    case event(title: String, start: Date, end: Date, category: String)
    case habit(name: String, icon: String, days: Set<Int>)
    case note(title: String, content: String)

    var table: String {
        switch self {
        case .task: "tasks"
        case .event: "events"
        case .habit: "habits"
        case .note: "notes"
        }
    }

    /// The row to insert, without `user_id`.
    var row: [String: AnyJSON] {
        switch self {
        case let .task(title, due, hasTime, priority):
            return [
                "title": .string(title),
                "description": .string(""),
                "due_date": due.map { .string(Self.dateKey($0)) } ?? .null,
                "due_time": (hasTime ? due : nil).map { .string(Self.timeKey($0)) } ?? .null,
                "priority": .string(priority),
                "status": .string("not_started"),
                "estimated_minutes": .integer(30),
                "category": .string("Quick"),
                "auto_rollover": .bool(false),
                "steps": .array([])
            ]
        case let .event(title, start, end, category):
            return [
                "title": .string(title),
                "event_date": .string(Self.dateKey(start)),
                "start_time": .string(Self.timeKey(start)),
                "end_time": .string(Self.timeKey(end)),
                "all_day": .bool(false),
                "category": .string(category),
                "repeat_type": .string("never"),
                "auto_planned": .bool(false),
                "priority": .string("medium"),
                "status": .string("upcoming")
            ]
        case let .habit(name, icon, days):
            let everyDay = days.count == 7
            return [
                "name": .string(name),
                "icon": .string(icon),
                "schedule_type": .string(everyDay ? "daily" : "scheduled"),
                "target_days": .array(days.sorted().map { .integer($0) }),
                "target_times_per_week": .null,
                "is_active": .bool(true)
            ]
        case let .note(title, content):
            return [
                "title": .string(title),
                "content": .string(content),
                "pinned": .bool(false),
                "category": .string("General")
            ]
        }
    }

    /// "Added to Tasks" and so on.
    var savedMessage: String {
        switch self {
        case .task: "Added to Tasks"
        case .event: "Added to Calendar"
        case .habit: "Habit added"
        case .note: "Note saved"
        }
    }

    static func dateKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func timeKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }
}

/// Reads and writes rows: to the account (Supabase) when signed in, or to a file on this phone for guests.
/// Every table is filtered by `user_id`, and row-level security on the server enforces the same.
enum Backend {
    typealias Row = [String: AnyJSON]

    static func fetch(_ table: String, userID: UUID?) async throws -> [Row] {
        guard let userID else { return GuestStore.rows(table) }
        var query = supabase.from(table).select().eq("user_id", value: userID.uuidString)
        if table == "habits" { query = query.eq("is_active", value: true) }
        return try await query.execute().value
    }

    static func insert(_ table: String, row: Row, userID: UUID?) async throws -> Row {
        guard let userID else { return try GuestStore.insert(table: table, row: row) }
        var full = row
        full["user_id"] = .string(userID.uuidString)
        return try await supabase.from(table).insert(full).select().single().execute().value
    }

    static func update(_ table: String, id: String, patch: Row, userID: UUID?) async throws {
        guard let userID else { return try GuestStore.update(table: table, id: id, patch: patch) }
        try await supabase.from(table).update(patch).eq("id", value: id).eq("user_id", value: userID.uuidString).execute()
    }

    static func delete(_ table: String, id: String, userID: UUID?) async throws {
        guard let userID else { return try GuestStore.delete(table: table, id: id) }
        try await supabase.from(table).delete().eq("id", value: id).eq("user_id", value: userID.uuidString).execute()
    }

    /// Checks a habit on or off for a day (one row per habit per day).
    static func setHabitLog(habitID: String, day: String, completed: Bool, userID: UUID?) async throws -> Row {
        let row: Row = [
            "habit_id": .string(habitID),
            "log_date": .string(day),
            "completed": .bool(completed),
            "completed_at": completed ? .string(Date.now.ISO8601Format()) : .null
        ]
        guard let userID else { return try GuestStore.upsertHabitLog(row) }
        var full = row
        full["user_id"] = .string(userID.uuidString)
        return try await supabase.from("habit_logs").upsert(full, onConflict: "habit_id,log_date").select().single().execute().value
    }

    // MARK: Several rows at once (Smart Scan)

    /// Saves several rows of one table in one request, so they are saved together or not at all.
    /// Rows carry their own `id` (made on the phone), which is what makes a retry safe.
    static func insertMany(_ table: String, rows: [Row], userID: UUID?) async throws -> [Row] {
        guard !rows.isEmpty else { return [] }
        guard let userID else { return try GuestStore.insertMany(table: table, rows: rows) }
        let full = rows.map { row -> Row in
            var r = row
            r["user_id"] = .string(userID.uuidString)
            return r
        }
        return try await supabase.from(table).insert(full).select().execute().value
    }

    /// Which of these ids are already saved in the account, to finish a save that may have half-succeeded.
    static func existingIDs(_ table: String, ids: [String], userID: UUID?) async throws -> Set<String> {
        guard !ids.isEmpty else { return [] }
        guard let userID else { return Set(GuestStore.rows(table).compactMap { $0["id"]?.stringValue }).intersection(ids) }
        let rows: [Row] = try await supabase.from(table).select("id").in("id", values: ids)
            .eq("user_id", value: userID.uuidString).execute().value
        return Set(rows.compactMap { $0["id"]?.stringValue })
    }

    /// Removes exactly these rows (Undo import), and only your own.
    static func deleteMany(_ table: String, ids: [String], userID: UUID?) async throws {
        guard !ids.isEmpty else { return }
        guard let userID else { return try GuestStore.deleteMany(table: table, ids: Set(ids)) }
        try await supabase.from(table).delete().in("id", values: ids).eq("user_id", value: userID.uuidString).execute()
    }
}

/// Guest data lives in one JSON file in the app's private folder, never on a server.
enum GuestStore {
    typealias Row = [String: AnyJSON]

    private static var url: URL {
        URL.applicationSupportDirectory.appending(path: "guest-data.json")
    }

    private static func load() -> [String: [Row]] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [Row]].self, from: data)) ?? [:]
    }

    private static func save(_ all: [String: [Row]]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: url, options: .atomic)
    }

    static func rows(_ table: String) -> [Row] {
        let rows = load()[table] ?? []
        return table == "habits" ? rows.filter { $0["is_active"]?.boolValue != false } : rows
    }

    static func insert(table: String, row: Row) throws -> Row {
        var all = load()
        var item = row
        item["id"] = .string(UUID().uuidString.lowercased())
        item["created_at"] = .string(Date.now.ISO8601Format())
        item["updated_at"] = .string(Date.now.ISO8601Format())
        all[table, default: []].insert(item, at: 0)
        try save(all)
        return item
    }

    static func update(table: String, id: String, patch: Row) throws {
        var all = load()
        guard let index = all[table]?.firstIndex(where: { $0["id"]?.stringValue == id }) else { return }
        all[table]![index].merge(patch) { _, new in new }
        try save(all)
    }

    static func delete(table: String, id: String) throws {
        var all = load()
        all[table]?.removeAll { $0["id"]?.stringValue == id }
        try save(all)
    }

    /// Saves several rows, keeping an `id` a row already has.
    static func insertMany(table: String, rows: [Row]) throws -> [Row] {
        var all = load()
        let now = Date.now.ISO8601Format()
        let known = Set((all[table] ?? []).compactMap { $0["id"]?.stringValue })
        var saved: [Row] = []
        for row in rows {
            var item = row
            let id = row["id"]?.stringValue ?? UUID().uuidString.lowercased()
            guard !known.contains(id) else { continue }
            item["id"] = .string(id)
            item["created_at"] = .string(now)
            item["updated_at"] = .string(now)
            saved.append(item)
        }
        all[table, default: []].insert(contentsOf: saved, at: 0)
        try save(all)
        return saved
    }

    static func deleteMany(table: String, ids: Set<String>) throws {
        var all = load()
        all[table]?.removeAll { ids.contains($0["id"]?.stringValue ?? "") }
        try save(all)
    }

    static func upsertHabitLog(_ row: Row) throws -> Row {
        var all = load()
        var logs = all["habit_logs"] ?? []
        if let index = logs.firstIndex(where: { $0["habit_id"] == row["habit_id"] && $0["log_date"] == row["log_date"] }) {
            logs[index].merge(row) { _, new in new }
            all["habit_logs"] = logs
            try save(all)
            return logs[index]
        }
        var item = row
        item["id"] = .string(UUID().uuidString.lowercased())
        logs.append(item)
        all["habit_logs"] = logs
        try save(all)
        return item
    }
}
