import Foundation
import UIKit
import SwiftUI
import Observation
import Supabase

/// Everything the screens show, loaded from the same tables and settings the web app uses.
/// Changes appear at once and are saved in the background; if a save fails, the change is undone.
@Observable
final class DataStore {
    typealias Row = Backend.Row

    enum Phase: Equatable { case idle, loading, ready, failed(String) }

    private(set) var phase: Phase = .idle
    private(set) var userID: UUID?

    private(set) var tasks: [TaskItem] = []
    private(set) var events: [EventItem] = []
    private(set) var courses: [CourseItem] = []
    private(set) var assignments: [AssignmentItem] = []
    private(set) var exams: [ExamItem] = []
    private(set) var habits: [HabitItem] = []
    private(set) var habitLogs: [HabitLogItem] = []
    private(set) var notes: [NoteItem] = []
    private(set) var focusMinutesToday = 0

    /// The web app's `user_settings.prefs` and `.profile`, kept whole so keys this app
    /// doesn't use yet (font, backdrop, text size…) are saved back unchanged.
    private(set) var prefs: Row = [:]
    private(set) var profile: Row = [:]
    /// Settings are only written back once they were read, so a failed load can't wipe them.
    /// False until this account's settings have loaded.
    private(set) var settingsReadable = false

    /// A removal that can still be undone.
    struct PendingRemoval: Identifiable, Equatable {
        let id = UUID()
        let table: String
        let row: Row
        let hides: Bool
        let message: String
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }
    private(set) var pendingRemoval: PendingRemoval?
    private(set) var errorMessage: String?
    /// Changes each time something is finished, so the confetti overlay can fire.
    private(set) var celebration: UUID?
    /// A background photo, kept on this phone only (same as the web).
    private(set) var wallpaper: UIImage? = DataStore.loadWallpaper()
    private(set) var toast: String?

    private var raw: [String: [Row]] = [:]
    private var removalTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    /// The latest change being saved, so a Live Activity button can wait for it.
    @ObservationIgnored private(set) var lastSave: Task<Void, Never>?

    static let tables = ["tasks", "events", "courses", "assignments", "exams", "habits", "habit_logs", "notes"]

    // MARK: Loading

    func load(userID: UUID?) async {
        if userID != self.userID { phase = .idle; raw = [:]; settingsReadable = false }
        self.userID = userID
        if phase != .ready { phase = .loading }
        do {
            var loaded: [String: [Row]] = [:]
            try await withThrowingTaskGroup(of: (String, [Row]).self) { group in
                for table in Self.tables {
                    group.addTask { (table, try await Backend.fetch(table, userID: userID)) }
                }
                for try await (table, rows) in group { loaded[table] = rows }
            }
            // Something removed a moment ago (still undoable) stays out of the fresh copy.
            if let removal = pendingRemoval, let id = removal.row["id"]?.stringValue {
                loaded[removal.table]?.removeAll { $0["id"]?.stringValue == id }
            }
            raw = loaded
            Self.tables.forEach(rebuild)
            phase = .ready
        } catch {
            if raw.isEmpty { phase = .failed("Couldn't load your DayBoard. Check your connection and try again.") }
        }
        await loadSettings()
        await loadFocus()
        await Reminders.reschedule(self)
        await Reminders.askIfNeeded(self)
    }

    private func loadSettings() async {
        if let userID {
            do {
                let rows: [Row] = try await supabase.from("user_settings").select("prefs,profile")
                    .eq("user_id", value: userID.uuidString).limit(1).execute().value
                prefs = rows.first?["prefs"]?.objectValue ?? [:]
                profile = rows.first?["profile"]?.objectValue ?? [:]
                settingsReadable = true
            } catch {
                settingsReadable = false
            }
        } else {
            prefs = Self.guestObject("guest-prefs")
            profile = Self.guestObject("guest-profile")
            settingsReadable = true
        }
        DayKey.use24h = clock24
    }

    private func loadFocus() async {
        guard let userID else { focusMinutesToday = 0; return }
        let start = Calendar.current.startOfDay(for: .now).ISO8601Format()
        let rows: [Row]? = try? await supabase.from("focus_sessions").select("focused_seconds")
            .eq("user_id", value: userID.uuidString).eq("status", value: "completed")
            .gte("started_at", value: start).execute().value
        let seconds = (rows ?? []).compactMap { $0["focused_seconds"]?.intValue ?? $0["focused_seconds"]?.doubleValue.map(Int.init) }.reduce(0, +)
        focusMinutesToday = seconds / 60
    }

    private func rebuild(_ table: String) {
        let rows = raw[table] ?? []
        let visible = rows.filter { $0["hidden"]?.boolValue != true }
        switch table {
        case "tasks": tasks = Self.decode(rows).filter { $0.status != "cancelled" }
        case "events": events = Self.decode(visible)
        case "courses": courses = Self.decode(rows)
        case "assignments": assignments = Self.decode(visible)
        case "exams": exams = Self.decode(visible)
        case "habits": habits = Self.decode(rows.filter { $0["is_active"]?.boolValue != false })
        case "habit_logs": habitLogs = Self.decode(rows)
        case "notes": notes = Self.decode(rows)
        default: break
        }
        // Anything finished, moved, added or removed changes which reminders should be waiting.
        if phase == .ready, ["tasks", "events", "courses", "assignments", "exams"].contains(table) { Reminders.refreshSoon(self) }
    }

    private static func decode<T: Decodable>(_ rows: [Row]) -> [T] {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return rows.compactMap { row in
            guard let data = try? encoder.encode(row) else { return nil }
            return try? decoder.decode(T.self, from: data)
        }
    }

    // MARK: Changes

    /// Adds a row and shows it right away. Returns the saved row, with its new id.
    @discardableResult
    func insert(_ table: String, _ row: Row) async throws -> Row {
        let saved = try await Backend.insert(table, row: row, userID: userID)
        raw[table, default: []].insert(saved, at: 0)
        rebuild(table)
        return saved
    }

    /// Adds several rows of one table in one request (Smart Scan) and shows them. All or nothing.
    @discardableResult
    func insertMany(_ table: String, _ rows: [Row]) async throws -> [Row] {
        let saved = try await Backend.insertMany(table, rows: rows, userID: userID)
        let savedIDs = Set(saved.compactMap { $0["id"]?.stringValue })
        raw[table, default: []].removeAll { savedIDs.contains($0["id"]?.stringValue ?? "") }
        raw[table, default: []].insert(contentsOf: saved, at: 0)
        rebuild(table)
        return saved
    }

    /// Removes exactly these rows (Smart Scan's Undo import). Nothing else is touched.
    /// Every row of a table as the app knows it, hidden Canvas items included (Smart Scan checks these
    /// so a scan never brings back something the person hid).
    func everything<T: Decodable>(_ table: String) -> [T] { Self.decode(raw[table] ?? []) }

    /// Saves a change and waits for the answer, for Smart Scan's confirmed updates. Items from Canvas
    /// get their `edited_fields` marked like any other edit. Returns the old values, for Undo import.
    @discardableResult
    func updateNow(_ table: String, id: String, _ patch: Row) async throws -> Row {
        guard let index = raw[table]?.firstIndex(where: { $0["id"]?.stringValue == id }) else { return [:] }
        let current = raw[table]![index]
        var patch = patch
        patch.merge(Self.editedFields(table, current: current, patch: patch)) { _, new in new }
        var previous: Row = [:]
        for key in patch.keys { previous[key] = current[key] ?? .null }
        try await Backend.update(table, id: id, patch: patch, userID: userID)
        if let i = raw[table]?.firstIndex(where: { $0["id"]?.stringValue == id }) {
            raw[table]![i].merge(patch) { _, new in new }
            rebuild(table)
        }
        return previous
    }

    func deleteMany(_ table: String, ids: [String]) async throws {
        try await Backend.deleteMany(table, ids: ids, userID: userID)
        let gone = Set(ids)
        raw[table]?.removeAll { gone.contains($0["id"]?.stringValue ?? "") }
        rebuild(table)
    }

    /// Saves a change to one row. With `undo`, a bar offers to put the old values back
    /// ("Moved to tomorrow · Undo").
    func update(_ table: String, id: String, _ patch: Row, undo message: String? = nil) {
        let before = raw[table]
        guard let index = raw[table]?.firstIndex(where: { $0["id"]?.stringValue == id }) else { return }
        let current = raw[table]![index]
        var patch = patch
        patch.merge(Self.editedFields(table, current: current, patch: patch)) { _, new in new }
        if let message {
            var previous: Row = [:]
            for key in patch.keys { previous[key] = current[key] ?? .null }
            showUndo(Undoable(table: table, rowID: id, previous: previous, message: message))
        }
        raw[table]![index].merge(patch) { _, new in new }
        rebuild(table)
        lastSave = Task {
            do { try await Backend.update(table, id: id, patch: patch, userID: userID) }
            catch {
                raw[table] = before
                rebuild(table)
                show(error: "Couldn't save that change. It was undone.")
            }
        }
    }

    /// A change that can still be undone, such as marking done or moving to tomorrow.
    struct Undoable: Identifiable, Equatable {
        let id = UUID()
        let table: String
        let rowID: String
        let previous: Row
        let message: String
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }
    private(set) var undoable: Undoable?

    private func showUndo(_ change: Undoable) {
        undoable = change
        Task {
            try? await Task.sleep(for: .seconds(6))
            if undoable?.id == change.id { undoable = nil }
        }
    }

    func undoChange() {
        guard let change = undoable else { return }
        undoable = nil
        Haptics.tap()
        update(change.table, id: change.rowID, change.previous)
    }

    /// Items imported from Canvas: a field you change yourself is listed in `edited_fields`,
    /// so the next Canvas sync leaves it alone (same rules as the web, lib/canvas/rows.ts).
    private static func editedFields(_ table: String, current: Row, patch: Row) -> Row {
        let fieldMaps: [String: [String: String]] = [
            "assignments": ["title": "title", "due_date": "dueDate", "due_time": "dueTime", "course_id": "courseId",
                            "assignment_type": "assignmentType", "estimated_minutes": "estimatedMinutes", "notes": "notes"],
            "exams": ["title": "title", "exam_date": "dueDate", "exam_time": "dueTime", "course_id": "courseId",
                      "notes": "notes", "study_minutes_goal": "estimatedMinutes"],
            "events": ["title": "title", "event_date": "dueDate", "start_time": "dueTime", "end_time": "endTime", "description": "notes"]
        ]
        guard current["source"]?.stringValue == "canvas", let map = fieldMaps[table], patch["edited_fields"] == nil else { return [:] }
        let changed = patch.compactMap { key, value -> String? in
            guard let field = map[key], !same(current[key] ?? .null, value, key: key) else { return nil }
            return field
        }
        guard !changed.isEmpty else { return [:] }
        var fields = (current["edited_fields"]?.arrayValue ?? []).compactMap(\.stringValue)
        for field in changed where !fields.contains(field) { fields.append(field) }
        var extra: Row = ["edited_fields": .array(fields.map { .string($0) })]
        // Changing the date yourself also clears the "Due date changed in Canvas" note.
        if changed.contains("dueDate") || changed.contains("dueTime") { extra["source_date_changed"] = .bool(false) }
        return extra
    }

    /// The same value as the database would see it: "14:00" and "14:00:00" are one time,
    /// an empty note is no note, and 45 is 45.0.
    private static func same(_ a: AnyJSON, _ b: AnyJSON, key: String) -> Bool {
        if a == b { return true }
        if key.hasSuffix("_time") { return DayKey.minutes(a.stringValue) == DayKey.minutes(b.stringValue) }
        func blank(_ value: AnyJSON) -> Bool { value == .null || value.stringValue?.isEmpty == true }
        if blank(a) && blank(b) { return true }
        if let x = a.doubleValue ?? a.intValue.map(Double.init), let y = b.doubleValue ?? b.intValue.map(Double.init) { return x == y }
        return false
    }

    /// Removes an item with a few seconds to undo. Items imported from Canvas are hidden
    /// instead of deleted, so the next sync doesn't bring them back (same as the web app).
    func remove(_ table: String, id: String, name: String) {
        commitPendingRemoval()
        guard let index = raw[table]?.firstIndex(where: { $0["id"]?.stringValue == id }) else { return }
        let row = raw[table]![index]
        let hides = ["events", "assignments", "exams"].contains(table) && (row["source"].map { $0 != .null } ?? false)
        raw[table]!.remove(at: index)
        rebuild(table)
        Haptics.tap()
        let removal = PendingRemoval(table: table, row: row, hides: hides, message: hides ? "Hidden \u{201C}\(name)\u{201D}" : "Deleted \u{201C}\(name)\u{201D}")
        pendingRemoval = removal
        removalTask = Task {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, pendingRemoval?.id == removal.id else { return }
            commitPendingRemoval()
        }
    }

    func undoRemoval() {
        guard let removal = pendingRemoval else { return }
        removalTask?.cancel()
        pendingRemoval = nil
        raw[removal.table, default: []].insert(removal.row, at: 0)
        rebuild(removal.table)
    }

    func commitPendingRemoval() {
        guard let removal = pendingRemoval, let id = removal.row["id"]?.stringValue else { return }
        removalTask?.cancel()
        pendingRemoval = nil
        Task {
            do {
                if removal.hides {
                    try await Backend.update(removal.table, id: id, patch: ["hidden": .bool(true)], userID: userID)
                    var hidden = removal.row
                    hidden["hidden"] = .bool(true)
                    raw[removal.table, default: []].append(hidden)
                } else {
                    try await Backend.delete(removal.table, id: id, userID: userID)
                }
            } catch {
                raw[removal.table, default: []].insert(removal.row, at: 0)
                rebuild(removal.table)
                show(error: "Couldn't remove that. It's back on your list.")
            }
        }
    }

    func toggleTask(_ task: TaskItem, undo: Bool = false) {
        let done = !task.isDone
        if done { Haptics.success() } else { Haptics.tap() }
        if done { celebrate() }
        update("tasks", id: task.id, [
            "status": .string(done ? "completed" : "not_started"),
            "completed_at": done ? .string(Date.now.ISO8601Format()) : .null,
            "progress_percent": .integer(done ? 100 : 0)
        ], undo: undo ? (done ? "Done: \u{201C}\(task.title)\u{201D}" : "Marked not done") : nil)
    }

    func setAssignmentDone(_ item: AssignmentItem, _ done: Bool, undo: Bool = false) {
        if done { Haptics.success(); celebrate() } else { Haptics.tap() }
        DoneTimes.set(done ? .now : nil, for: item.id)
        update("assignments", id: item.id, ["status": .string(done ? "submitted" : "not_started")],
               undo: undo ? (done ? "Submitted: \u{201C}\(item.title)\u{201D}" : "Marked not submitted") : nil)
    }

    func isHabitDone(_ habit: HabitItem, on day: String = DayKey.today) -> Bool {
        habitLogs.contains { $0.habitId == habit.id && $0.logDate == day && $0.completed != false }
    }

    func toggleHabit(_ habit: HabitItem, on day: String = DayKey.today) {
        let done = !isHabitDone(habit, on: day)
        if done { Haptics.success() } else { Haptics.tap() }
        let before = raw["habit_logs"]
        let patch: Row = ["habit_id": .string(habit.id), "log_date": .string(day), "completed": .bool(done)]
        if let index = raw["habit_logs"]?.firstIndex(where: { $0["habit_id"]?.stringValue == habit.id && $0["log_date"]?.stringValue == day }) {
            raw["habit_logs"]![index].merge(patch) { _, new in new }
        } else {
            var row = patch
            row["id"] = .string(UUID().uuidString.lowercased())
            raw["habit_logs", default: []].append(row)
        }
        rebuild("habit_logs")
        Task {
            do { _ = try await Backend.setHabitLog(habitID: habit.id, day: day, completed: done, userID: userID) }
            catch {
                raw["habit_logs"] = before
                rebuild("habit_logs")
                show(error: "Couldn't save that check-in.")
            }
        }
    }

    /// Confetti, if the person hasn't turned celebrations off.
    func celebrate(force: Bool = false) {
        guard celebrate || force else { return }
        celebration = UUID()
    }

    /// A short message at the bottom of the screen ("Scheduled 45 minutes…").
    func show(message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(3))
            if toast == message { toast = nil }
        }
    }

    func setSteps(_ item: WorkItem, _ steps: [TaskStep]) {
        let json = TaskStep.json(steps)
        switch item.kind {
        case let .task(task):
            let progress = steps.isEmpty ? 0 : Int(Double(steps.filter(\.done).count) / Double(steps.count) * 100)
            var patch: Row = ["steps": json, "progress_percent": .integer(progress)]
            if !steps.isEmpty, task.status == "not_started", steps.contains(where: \.done) { patch["status"] = .string("in_progress") }
            update("tasks", id: task.id, patch)
        case let .assignment(assignment):
            var patch: Row = ["steps": json]
            if !steps.isEmpty, assignment.status == "not_started", steps.contains(where: \.done) { patch["status"] = .string("in_progress") }
            update("assignments", id: assignment.id, patch)
        }
    }

    func show(error: String) {
        errorMessage = error
        Haptics.warning()
        Task {
            try? await Task.sleep(for: .seconds(3.5))
            if errorMessage == error { errorMessage = nil }
        }
    }

    // MARK: Settings shared with the web app

    var clock24: Bool { prefs["clock24"]?.boolValue ?? false }
    /// 0 = weeks start on Sunday, 1 = Monday.
    var weekStart: Int { prefs["weekStart"]?.intValue == 1 ? 1 : 0 }
    var focusGoalMinutes: Int { max(prefs["focusGoalMinutes"]?.intValue ?? 120, 1) }
    var celebrate: Bool { prefs["celebrate"]?.boolValue ?? true }

    // MARK: iPhone look and layout (kept apart from the web and Android)

    /// Look-and-layout settings that belong to the iPhone app only. They live under `prefs.ios`,
    /// which the web and Android apps don't read and keep unchanged when they save. The web's
    /// own top-level `accent`, `font`, `widgets` and so on are never read here, so an account
    /// used on the web or Android first still opens in the native iPhone design.
    static let iPhoneOnlyKeys: Set<String> = ["accent", "customAccent", "textSize", "font", "density", "backdrop", "widgets",
                                            "remindClasses", "remindExams", "remindTasks", "morningPlan"]

    /// The iPhone's own settings (`prefs.ios`); empty until the person changes something here.
    private var iPhonePrefs: Row { prefs["ios"]?.objectValue ?? [:] }

    var accentKey: String { iPhonePrefs["accent"]?.stringValue ?? "mono" }
    var customAccent: String {
        let hex = iPhonePrefs["customAccent"]?.stringValue ?? "#5b4bf5"
        return hex.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil ? hex : "#5b4bf5"
    }
    var palette: Palette { Palette.named(accentKey, custom: customAccent) }
    /// small, default, large, xlarge
    var textSize: String { iPhonePrefs["textSize"]?.stringValue ?? "default" }
    /// modern, friendly, classic, mono
    var font: String { iPhonePrefs["font"]?.stringValue ?? "modern" }
    var compact: Bool { iPhonePrefs["density"]?.stringValue == "compact" }
    /// plain, dots, grid, aurora, sunset, ocean, wallpaper
    var backdrop: String { iPhonePrefs["backdrop"]?.stringValue ?? "plain" }

    // MARK: Settings shared with the web and Android

    var reminders: Bool { prefs["reminders"]?.boolValue ?? false }
    /// Which kinds this iPhone reminds about. The main switch is shared with the web and Android; the kinds aren't.
    var reminderGroups: Set<ReminderPlan.Group> {
        guard reminders else { return [] }
        return Set(ReminderPlan.Group.allCases.filter { iPhonePrefs[Self.reminderKey($0)]?.boolValue ?? true })
    }
    var morningPlan: Bool { iPhonePrefs["morningPlan"]?.boolValue ?? false }

    func setReminderGroups(_ groups: Set<ReminderPlan.Group>) {
        var patch: Row = ["reminders": .bool(!groups.isEmpty)]
        // With none left the main switch goes off, and the kinds start fresh next time.
        for group in ReminderPlan.Group.allCases { patch[Self.reminderKey(group)] = .bool(groups.isEmpty || groups.contains(group)) }
        setPrefs(patch)
        Reminders.refreshSoon(self)
    }

    private static func reminderKey(_ group: ReminderPlan.Group) -> String {
        switch group {
        case .classes: "remindClasses"
        case .exams: "remindExams"
        case .tasks: "remindTasks"
        }
    }

    var reminderLead: Int { [5, 10, 15, 30].contains(prefs["reminderLead"]?.intValue ?? 0) ? prefs["reminderLead"]!.intValue! : 10 }
    var autoPlanStudy: Bool { prefs["autoPlanStudy"]?.boolValue ?? true }
    var confirmBeforeAdding: Bool { prefs["confirmBeforeAdding"]?.boolValue ?? true }

    var countdown: (title: String, date: String)? {
        guard let object = prefs["countdown"]?.objectValue,
              let title = object["title"]?.stringValue, let date = object["date"]?.stringValue else { return nil }
        return (title, date)
    }

    /// Today's cards on the iPhone, in order. Separate from the web dashboard's layout.
    var widgets: [WidgetSlot] { WidgetSlot.normalized(iPhonePrefs, defaults: WidgetSlot.iPhoneDefaults) }

    func setWidgets(_ slots: [WidgetSlot]) {
        setPrefs(["widgets": .array(slots.map { .object(["id": .string($0.id.rawValue), "visible": .bool($0.visible), "column": .string($0.column)]) })])
    }

    func setCountdown(title: String, date: Date?) {
        let trimmed = String(title.prefix(40))
        setPrefs(["countdown": .object(["title": .string(trimmed), "date": .string(date.map { DayKey.key($0) } ?? "")])])
    }

    /// Saves settings. Look-and-layout keys go under `prefs.ios` (iPhone only); everything else,
    /// such as the clock, week start, reminders and countdown, stays shared with the web and Android.
    func setPrefs(_ patch: Row) {
        var shared = patch.filter { !Self.iPhoneOnlyKeys.contains($0.key) }
        let iPhoneOnly = patch.filter { Self.iPhoneOnlyKeys.contains($0.key) }
        if !iPhoneOnly.isEmpty {
            var ios = iPhonePrefs
            ios.merge(iPhoneOnly) { _, new in new }
            shared["ios"] = .object(ios)
        }
        prefs.merge(shared) { _, new in new }
        if prefs["version"] == nil { prefs["version"] = .integer(2) }
        DayKey.use24h = clock24
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await saveSettings()
        }
    }

    /// Puts look-and-feel back to the defaults. Profile, data and dashboard countdown stay.
    func resetAppearance() {
        setPrefs(["accent": .string("mono"), "customAccent": .string("#5b4bf5"), "textSize": .string("default"), "font": .string("modern"),
                  "density": .string("comfortable"), "backdrop": .string("plain"), "widgets": .array(WidgetSlot.iPhoneDefaults.map {
                      .object(["id": .string($0.id.rawValue), "visible": .bool($0.visible), "column": .string($0.column)]) })])
    }

    func setProfile(_ patch: Row) {
        profile.merge(patch) { _, new in new }
        setPrefs([:])
    }

    func setWallpaper(_ image: UIImage?) {
        let url = Self.wallpaperURL
        if let image, let data = image.jpegData(compressionQuality: 0.75) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
            wallpaper = UIImage(data: data)
        } else {
            try? FileManager.default.removeItem(at: url)
            wallpaper = nil
        }
    }

    private static var wallpaperURL: URL {
        URL.applicationSupportDirectory.appending(path: "wallpaper.jpg")
    }

    private static func loadWallpaper() -> UIImage? {
        (try? Data(contentsOf: wallpaperURL)).flatMap(UIImage.init(data:))
    }

    private func saveSettings() async {
        guard settingsReadable else { return }
        guard let userID else {
            Self.saveGuestObject(prefs, key: "guest-prefs")
            Self.saveGuestObject(profile, key: "guest-profile")
            return
        }
        var row: Row = [
            "user_id": .string(userID.uuidString),
            "prefs": .object(prefs),
            "updated_at": .string(Date.now.ISO8601Format())
        ]
        if !profile.isEmpty { row["profile"] = .object(profile) }
        do { try await supabase.from("user_settings").upsert(row, onConflict: "user_id").execute() }
        catch { show(error: "Couldn't sync your layout. It's kept on this phone for now.") }
    }

    private static func guestObject(_ key: String) -> Row {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [:] }
        return (try? JSONDecoder().decode(Row.self, from: data)) ?? [:]
    }

    private static func saveGuestObject(_ row: Row, key: String) {
        if let data = try? JSONEncoder().encode(row) { UserDefaults.standard.set(data, forKey: key) }
    }

    // MARK: Profile

    func profileText(_ key: String) -> String { profile[key]?.stringValue ?? "" }
    var avatarKind: String {
        let kind = profile["avatarKind"]?.stringValue ?? "initials"
        if kind == "photo", !(profile["photo"]?.stringValue ?? "").hasPrefix("data:image/") { return "initials" }
        return ["initials", "emoji", "photo"].contains(kind) ? kind : "initials"
    }
    var avatarColor: String { Gradients.all[profile["avatarColor"]?.stringValue ?? ""] != nil ? profile["avatarColor"]!.stringValue! : "graphite" }
    var banner: String { Gradients.all[profile["banner"]?.stringValue ?? ""] != nil ? profile["banner"]!.stringValue! : "graphite" }
    var motto: String { profileText("motto") }
    var isBirthday: Bool {
        let birthday = profileText("birthday")
        return !birthday.isEmpty && DayKey.today.suffix(5) == birthday
    }

    var avatarEmoji: String? {
        avatarKind == "emoji" ? (profile["emoji"]?.stringValue ?? "🦊") : nil
    }

    var avatarPhoto: Data? {
        guard avatarKind == "photo",
              let url = profile["photo"]?.stringValue, url.hasPrefix("data:image/"),
              let comma = url.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(url[url.index(after: comma)...]))
    }
}

// MARK: - Home widgets

/// The same widgets, ids and default order as the web dashboard (lib/personalize.ts),
/// so a layout set on dayboard.dev shows up the same here and the other way round.
struct WidgetSlot: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case upNext, plan, brief, freeTime, habits, focus, comingUp, note, countdown, quote

        var label: String {
            switch self {
            case .upNext: "Up next"
            case .plan: "Your day"
            case .brief: "Daily brief"
            case .freeTime: "Free time"
            case .habits: "Habits"
            case .focus: "Focus progress"
            case .comingUp: "Coming up"
            case .note: "Pinned note"
            case .countdown: "Countdown"
            case .quote: "Daily motivation"
            }
        }

        var detail: String {
            switch self {
            case .upNext: "The next class or event, with a countdown"
            case .plan: "A timeline of today, with your free time"
            case .brief: "What matters right now, in a few sentences"
            case .freeTime: "Suggests work for your next open slot"
            case .habits: "Today's check-ins"
            case .focus: "Minutes focused against your daily goal"
            case .comingUp: "Deadlines and exams in the next two weeks"
            case .note: "Your pinned or latest note"
            case .countdown: "Days until a date you choose"
            case .quote: "A short line to start the day"
            }
        }

        var icon: String {
            switch self {
            case .upNext: "clock"
            case .plan: "list.bullet"
            case .brief: "text.alignleft"
            case .freeTime: "hourglass"
            case .habits: "flame"
            case .focus: "timer"
            case .comingUp: "calendar.badge.clock"
            case .note: "pin"
            case .countdown: "calendar.day.timeline.left"
            case .quote: "quote.opening"
            }
        }
    }

    var id: Kind
    var visible: Bool
    /// "main" or "side" on the web's two-column layout. Kept so it round-trips.
    var column: String

    static let defaults: [WidgetSlot] = [
        .init(id: .upNext, visible: true, column: "main"),
        .init(id: .plan, visible: true, column: "main"),
        .init(id: .brief, visible: true, column: "side"),
        .init(id: .freeTime, visible: true, column: "side"),
        .init(id: .habits, visible: true, column: "side"),
        .init(id: .focus, visible: true, column: "side"),
        .init(id: .countdown, visible: false, column: "side"),
        .init(id: .quote, visible: false, column: "side"),
        .init(id: .comingUp, visible: true, column: "side"),
        .init(id: .note, visible: true, column: "side")
    ]

    /// The iPhone's own starting layout for Today: the day as a timeline, habits and what's due.
    /// The other cards, "Up next" included, are there to turn on in Customize.
    static let iPhoneDefaults: [WidgetSlot] = [
        .init(id: .plan, visible: true, column: "main"),
        .init(id: .upNext, visible: false, column: "main"),
        .init(id: .habits, visible: true, column: "main"),
        .init(id: .comingUp, visible: true, column: "main"),
        .init(id: .focus, visible: false, column: "main"),
        .init(id: .brief, visible: false, column: "main"),
        .init(id: .freeTime, visible: false, column: "main"),
        .init(id: .note, visible: false, column: "main"),
        .init(id: .countdown, visible: false, column: "main"),
        .init(id: .quote, visible: false, column: "main")
    ]

    /// Same rules as the web's `normalizePrefs`: known saved slots first, missing ones added from the defaults,
    /// and the old show-habits/focus/notes switches honoured.
    static func normalized(_ prefs: Backend.Row, defaults: [WidgetSlot] = WidgetSlot.defaults) -> [WidgetSlot] {
        guard let saved = prefs["widgets"]?.arrayValue else {
            return defaults.map { slot in
                var slot = slot
                if slot.id == .habits, prefs["showHabits"]?.boolValue == false { slot.visible = false }
                if slot.id == .focus, prefs["showFocus"]?.boolValue == false { slot.visible = false }
                if slot.id == .note, prefs["showNotes"]?.boolValue == false { slot.visible = false }
                return slot
            }
        }
        var seen = Set<Kind>()
        var slots: [WidgetSlot] = []
        for value in saved {
            guard let object = value.objectValue, let raw = object["id"]?.stringValue, let kind = Kind(rawValue: raw), !seen.contains(kind) else { continue }
            seen.insert(kind)
            slots.append(.init(id: kind, visible: object["visible"]?.boolValue != false, column: object["column"]?.stringValue == "main" ? "main" : "side"))
        }
        return slots + defaults.filter { !seen.contains($0.id) }
    }
}

/// Short original lines for the "Daily motivation" widget, same list and same pick-of-the-day as the web.
enum Quotes {
    static let all = [
        "Small steps every day add up to big results.",
        "Start with the hardest thing while your mind is fresh.",
        "Done is better than perfect. Then make it better.",
        "One focused hour beats three distracted ones.",
        "You don't need more time, just the next step.",
        "Future you will thank you for starting today.",
        "Progress, not perfection.",
        "Make today count, then rest without guilt.",
        "Discipline is choosing what you want most over what you want now.",
        "A plan turns a wish into a schedule.",
        "Be proud of how far you've come, and keep going.",
        "Break it down until the first step feels easy.",
        "Consistency beats intensity.",
        "Every expert was once a beginner who kept going.",
        "Protect your focus like it's your most valuable thing. It is.",
        "Rest is part of the work.",
        "You've handled hard days before. You'll handle this one.",
        "Ten minutes of starting beats an hour of worrying.",
        "Learn something today that you didn't know yesterday.",
        "Your pace is still progress."
    ]

    static var today: String {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: .now) ?? 1
        return all[(day - 1) % all.count]  // the web counts Jan 1 as 0
    }
}

/// Gradients for avatars and the profile banner (web `GRADIENTS`).
enum Gradients {
    static let order = ["sunrise", "violet", "ocean", "forest", "candy", "ember", "night", "graphite"]
    static let all: [String: (label: String, from: String, to: String)] = [
        "sunrise": ("Sunrise", "#ffb86b", "#e0476b"), "violet": ("Violet", "#4b3be8", "#a268f5"),
        "ocean": ("Ocean", "#2470d8", "#2bc0c9"), "forest": ("Forest", "#1f7a4c", "#8bc34a"),
        "candy": ("Candy", "#f472b6", "#a78bfa"), "ember": ("Ember", "#f97316", "#b91c1c"),
        "night": ("Night", "#1e1b4b", "#0f172a"), "graphite": ("Graphite", "#4b5563", "#111827")
    ]

    static func gradient(_ key: String) -> LinearGradient {
        let value = all[key] ?? all["graphite"]!
        return LinearGradient(colors: [Color(UIColor(hex: value.from)), Color(UIColor(hex: value.to))], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static let emojis = ["🦊", "🐼", "🐨", "🦉", "🐸", "🐙", "🦄", "🐯", "🐧", "🐝", "🌵", "🌻", "🍀", "🌙", "⭐", "🔥", "⚡", "🎧", "🎨", "📚", "🧠", "🚀", "🏀", "⚽", "🎮", "☕", "🍩", "🌊"]
}
