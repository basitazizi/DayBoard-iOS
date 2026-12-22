import Foundation
import Supabase

/// Compares scanned items with what's already on the board, and saves only what the person confirmed.
/// Rows go through the same tables, row-level security and server limits as anything added by hand.
extension DataStore {
    struct ScanImport: Equatable {
        struct Updated: Equatable {
            var table: String
            var id: String
            /// The values before the update, for Undo import.
            var previous: Row
            static func == (a: Self, b: Self) -> Bool { a.table == b.table && a.id == b.id }
        }
        /// Saved row ids by table, for Undo import.
        var saved: [String: [String]] = [:]
        var updated: [Updated] = []
        /// Items that couldn't be saved or updated; they stay on the review screen to try again.
        var failed: [UUID] = []
        var errorMessage: String?

        var savedCount: Int { saved.values.reduce(0) { $0 + $1.count } }
        var count: Int { savedCount + updated.count }
    }

    // MARK: The board, for matching

    /// The person's own data, flattened for `ScanMatcher`. Read from what the app already holds:
    /// nothing is fetched, and nothing leaves the phone.
    func scanBoard(for items: [ScheduleItem]) -> BoardSnapshot {
        var board = BoardSnapshot()
        board.courses = courses.map {
            .init(id: $0.id, code: $0.code, name: $0.name, weekdays: $0.weekdays, start: DayKey.minutes($0.startTime),
                  end: DayKey.minutes($0.endTime), room: $0.room ?? "", color: $0.color)
        }
        let allAssignments: [AssignmentItem] = everything("assignments")
        board.work += allAssignments.map {
            .init(id: $0.id, kind: .assignment, title: $0.title, courseID: $0.courseId, date: $0.dueDate,
                  start: DayKey.minutes($0.dueTime), canvas: $0.source == "canvas", hidden: $0.hidden == true)
        }
        let allExams: [ExamItem] = everything("exams")
        board.work += allExams.map {
            .init(id: $0.id, kind: .exam, title: $0.title, courseID: $0.courseId, date: $0.examDate,
                  start: DayKey.minutes($0.examTime), canvas: $0.source == "canvas", hidden: $0.hidden == true)
        }
        board.work += tasks.filter { $0.dueDate != nil }.map {
            .init(id: $0.id, kind: .task, title: $0.title, courseID: $0.courseId, date: $0.dueDate, start: DayKey.minutes($0.dueTime))
        }
        // Events once per scanned day they fall on, repeating ones included.
        let days = Set(items.compactMap(\.date))
        let allEvents: [EventItem] = everything("events")
        for event in allEvents where event.autoPlanned != true {
            for day in days where event.occurs(on: day) {
                board.work.append(.init(id: event.id, kind: .event, title: event.title, date: day, start: DayKey.minutes(event.startTime),
                                        end: DayKey.minutes(event.endTime), location: event.location ?? "",
                                        canvas: event.source == "canvas", hidden: event.hidden == true))
            }
        }
        board.aliases = ScanAliases.table(userID)
        return board
    }

    /// "Overlaps Gym at 7 AM", when the time is already taken. Only a warning: nothing is moved or replaced.
    func scanConflict(with item: ScheduleItem, ignoring existingID: String?) -> String? {
        guard !item.isDeadline, let start = item.start, let end = item.end else { return nil }
        let endsAt = end > start ? end : 24 * 60
        func overlap(_ s: Int?, _ e: Int?) -> Bool {
            guard let s, let e else { return false }
            return s < endsAt && start < e
        }
        let days: [String]
        switch item.kind {
        case .classItem:
            days = (0..<7).map { DayKey.adding($0, to: DayKey.today) }
                .filter { key in DayKey.date(key).map { item.weekdays.contains(DayKey.weekday($0)) } ?? false }
        default: days = item.date.map { [$0] } ?? []
        }
        // The same thing from a calendar on this iPhone: worth knowing before adding it a second time.
        if item.kind == .event, let day = item.date {
            let known = [PhoneEvents.Known(title: item.title, start: item.start, due: nil)]
            if let same = PhoneCalendars.shared.pieces(on: day).first(where: { PhoneEvents.isDuplicate($0, of: known) }) {
                return "Already in your iPhone calendar (\(same.event.calendarName))"
            }
        }
        for day in days {
            if let entry = agenda(on: day).first(where: { entry in
                isBusy(entry) && overlap(entry.start, entry.end) && !(existingID.map { entry.id.contains($0) } ?? false) && entry.title.lowercased() != item.title.lowercased()
            }) {
                let time = entry.start.map { DayKey.timeLabel($0) } ?? ""
                return "Overlaps \(entry.title)\(time.isEmpty ? "" : " at \(time)")"
            }
        }
        return nil
    }

    // MARK: Rows

    static let scanDayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    /// The row to save, in the same shape the web app, Android and the app's own editors write.
    /// No `source` column: a scanned item is the person's own, not a Canvas import.
    func scanRow(_ item: ScheduleItem, courseID: String?, colorIndex: Int) -> (table: String, row: Row)? {
        guard item.isComplete else { return nil }
        let title = ScanText.clean(item.title, limit: ScanLimits.maxTitle)
        let location = ScanText.clean(item.location, limit: ScanLimits.maxLocation)
        let id = AnyJSON.string(item.id.uuidString.lowercased())
        let course: AnyJSON = courseID.flatMap { $0.isEmpty ? nil : AnyJSON.string($0) } ?? .null
        switch item.kind {
        case .event:
            guard let date = item.date, item.allDay || (item.start != nil && item.end != nil) else { return nil }
            let last = item.endDate.flatMap { DayKey.date($0) }?.formatted(.dateTime.month(.wide).day().year())
            return ("events", [
                "id": id,
                "title": .string(title),
                "event_date": .string(date),
                "start_time": item.allDay ? .null : item.start.map { .string(Self.timeKey($0)) } ?? .null,
                "end_time": item.allDay ? .null : item.end.map { .string(Self.timeKey($0)) } ?? .null,
                "all_day": .bool(item.allDay),
                "category": .string(EventEditor.categories.contains(item.category) ? item.category : "other"),
                "location": location.isEmpty ? .null : .string(location),
                "description": .string(last.map { "Runs through \($0)." } ?? ""),
                "repeat_type": .string(item.weekdays.isEmpty ? "never" : "custom"),
                "repeat_days": item.weekdays.isEmpty ? .null : .array(item.weekdays.map { .integer($0) }),
                "auto_planned": .bool(false),
                "priority": .string("medium"),
                "status": .string("upcoming")
            ])
        case .classItem:
            guard let start = item.start, let end = item.end else { return nil }
            let code = ScanText.clean(item.courseCode, limit: 50)
            return ("courses", [
                "id": id,
                "name": .string(String(title.prefix(200))),
                "code": .string(code),
                "days": .string(item.weekdays.sorted().map { Self.scanDayNames[$0] }.joined(separator: ", ")),
                "start_time": .string(Self.timeKey(start)),
                "end_time": .string(Self.timeKey(end)),
                "room": location.isEmpty ? .null : .string(location),
                "color": .string(Tone.courseTones[(courses.count + colorIndex) % Tone.courseTones.count].rawValue)
            ])
        case .assignment:
            guard let date = item.date else { return nil }
            let type = AssignmentEditor.types.contains(item.assignmentType) ? item.assignmentType : "homework"
            return ("assignments", [
                "id": id,
                "title": .string(title),
                "course_id": course,
                "assignment_type": .string(type),
                "due_date": .string(date),
                "due_time": item.start.map { .string(Self.timeKey($0)) } ?? .null,
                "status": .string("not_started"),
                "estimated_minutes": .integer(60)
            ])
        case .exam:
            guard let date = item.date else { return nil }
            return ("exams", [
                "id": id,
                "title": .string(title),
                "course_id": course,
                "exam_date": .string(date),
                "exam_time": item.start.map { .string(Self.timeKey($0)) } ?? .null,
                "plan_study": .bool(true),
                "notes": location.isEmpty ? .null : .string("Room: \(location)")
            ])
        }
    }

    /// The change to an existing row, from the differences the person chose to apply. Titles are never changed.
    static func scanPatch(_ review: ScanReview) -> (table: String, patch: Row)? {
        guard let existing = review.existing, !review.changes.isEmpty else { return nil }
        var patch: Row = [:]
        func time(_ text: String) -> AnyJSON { Int(text).map { .string(timeKey($0)) } ?? .null }
        for change in review.changes {
            switch (existing.table, change.field) {
            case (.events, .date): patch["event_date"] = .string(change.new)
            case (.events, .start): patch["start_time"] = time(change.new)
            case (.events, .end): patch["end_time"] = time(change.new)
            case (.events, .location): patch["location"] = .string(ScanText.clean(change.new, limit: ScanLimits.maxLocation))
            case (.courses, .days):
                let days = change.new.split(separator: ",").compactMap { Int($0) }.filter { (0...6).contains($0) }
                patch["days"] = .string(days.map { scanDayNames[$0] }.joined(separator: ", "))
            case (.courses, .start): patch["start_time"] = time(change.new)
            case (.courses, .end): patch["end_time"] = time(change.new)
            case (.courses, .location): patch["room"] = .string(ScanText.clean(change.new, limit: ScanLimits.maxLocation))
            case (.assignments, .date), (.tasks, .date): patch["due_date"] = .string(change.new)
            case (.assignments, .start), (.tasks, .start): patch["due_time"] = time(change.new)
            case (.exams, .date): patch["exam_date"] = .string(change.new)
            case (.exams, .start): patch["exam_time"] = time(change.new)
            default: continue
            }
        }
        return patch.isEmpty ? nil : (existing.table.rawValue, patch)
    }

    static func timeKey(_ minutes: Int) -> String {
        String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }

    // MARK: Saving

    /// Saves the items to add (one request per table) and applies the confirmed updates. With `retry`,
    /// rows that already made it on an earlier try are skipped, so Try again never makes copies.
    func importScan(adds: [(ScheduleItem, String?)], updates: [(ScheduleItem, ScanReview)], retry: Bool) async -> ScanImport {
        var result = ScanImport()
        var byTable: [String: [(UUID, Row)]] = [:]
        for (index, (item, courseID)) in adds.prefix(ScanLimits.maxItemsPerImport).enumerated() {
            guard let made = scanRow(item, courseID: courseID, colorIndex: index) else { result.failed.append(item.id); continue }
            byTable[made.table, default: []].append((item.id, made.row))
        }
        var needsReload = false
        // Courses first, so a later step could link to them; then the rest.
        for (table, entries) in byTable.sorted(by: { ($0.key == "courses" ? "0" : $0.key) < ($1.key == "courses" ? "0" : $1.key) }) {
            let ids = entries.map { $0.0.uuidString.lowercased() }
            do {
                let already = retry ? try await Backend.existingIDs(table, ids: ids, userID: userID) : []
                if !already.isEmpty { needsReload = true }
                let toSend = entries.filter { !already.contains($0.0.uuidString.lowercased()) }.map(\.1)
                try await insertMany(table, toSend)
                result.saved[table] = ids
            } catch {
                // The request may have reached the server before the connection dropped: ask what was saved.
                let landed = (try? await Backend.existingIDs(table, ids: ids, userID: userID)) ?? []
                if !landed.isEmpty { needsReload = true; result.saved[table] = ids.filter(landed.contains) }
                result.failed += entries.map(\.0).filter { !landed.contains($0.uuidString.lowercased()) }
                result.errorMessage = Self.scanSaveMessage(error)
            }
        }
        for (item, review) in updates.prefix(ScanLimits.maxItemsPerImport) {
            guard let (table, patch) = Self.scanPatch(review), let id = review.existing?.id else { result.failed.append(item.id); continue }
            do {
                let previous = try await updateNow(table, id: id, patch)
                result.updated.append(.init(table: table, id: id, previous: previous))
            } catch {
                result.failed.append(item.id)
                result.errorMessage = Self.scanSaveMessage(error)
            }
        }
        if needsReload { await load(userID: userID) }
        if result.count > 0 { await Reminders.reschedule(self) }
        return result
    }

    /// Takes back exactly what one import did: removes the rows it added and puts back the old values it changed.
    func undoScanImport(_ done: ScanImport) async -> Bool {
        var ok = true
        for (table, ids) in done.saved where !ids.isEmpty {
            do { try await deleteMany(table, ids: ids) } catch { ok = false }
        }
        for change in done.updated.reversed() {
            do { try await updateNow(change.table, id: change.id, change.previous) } catch { ok = false }
        }
        await Reminders.reschedule(self)
        return ok
    }

    /// A message for a failed save that says what happened without repeating any of the scanned text.
    private static func scanSaveMessage(_ error: Error) -> String {
        let text = String(describing: error).lowercased()
        if text.contains("limit reached") { return "You've reached DayBoard's limit for this kind of item, so some items weren't added." }
        if text.contains("offline") || text.contains("network") || text.contains("internet") || text.contains("timed out") {
            return "You're offline, so these items weren't added yet. They're still here to try again."
        }
        return "Some items couldn't be added. They're still here to try again."
    }
}
