import Foundation

/// Turns what the recognizer read into schedule items. It understands:
/// - weekly grids with days across the top and either people (a rota) or times (a timetable) down the side,
/// - month calendars (weekdays across the top, a day number in each box),
/// - tables with column headings ("Assignment | Due | Course"),
/// - lists where each entry has a date: shifts, appointments, flyers, assignment and exam lists,
///   with course headings ("CS 250 — Computer Organization") applying to the items under them.
/// It only ever uses text from the image: a missing date or time stays missing and is shown as a problem.
nonisolated struct ScheduleParser {
    enum Layout: String, Equatable { case rota, timetable, calendar, list, none }

    struct Result: Equatable {
        var layout: Layout
        var items: [ScheduleItem]
        /// The people a rota covers, in order, so the person can pick whose shifts to add.
        var groups: [String]
    }

    var today: Date = .now
    var dayFirst: Bool = ScheduleParser.regionUsesDayFirst

    static var regionUsesDayFirst: Bool {
        let format = DateFormatter.dateFormat(fromTemplate: "dMy", options: 0, locale: .current) ?? "M/d/y"
        let d = format.firstIndex(of: "d"), m = format.firstIndex(of: "M")
        return d != nil && m != nil && d! < m!
    }

    func parse(_ doc: ScanDocument) -> Result {
        guard doc.characterCount <= ScanLimits.maxCharacters else { return Result(layout: .none, items: [], groups: []) }
        var reader = DateTimeReader(today: today, dayFirst: dayFirst)
        let pageText = ([doc.title ?? ""] + doc.lines.map(\.text)).joined(separator: "\n")
        if let context = DateTimeReader.monthAndYear(in: pageText) {
            reader.contextMonth = context.month
            reader.contextYear = context.year
        }
        let allText = pageText + "\n" + doc.tables.flatMap { $0.flatMap { $0.map(\.text) } }.joined(separator: "\n")
        reader.prefers24h = Self.uses24h(allText)

        for table in doc.tables {
            if let grid = parseGrid(table, title: doc.title, reader: reader), !grid.items.isEmpty {
                return grid
            }
        }
        var items: [ScheduleItem] = []
        var leftoverLines: [ScanDocument.Line] = []
        // The reader also returns a table's text as plain lines: read it once, as the table.
        let cellLines = Set(doc.tables.flatMap { $0.flatMap { $0.flatMap { $0.text.split(whereSeparator: \.isNewline).map { MatchText.normalize(String($0)) } } } })
        let pageLines = doc.lines.filter { !cellLines.contains(MatchText.normalize($0.text)) }
        for table in doc.tables {
            let found = parseHeaderTable(table, reader: reader)
            if found.isEmpty {
                // Not a table DayBoard understands: read its rows as lines.
                leftoverLines += table.map { row in
                    ScanDocument.Line(text: row.map(\.text).filter { !$0.isEmpty }.joined(separator: " "), confidence: row.map(\.confidence).min() ?? 1)
                }
            } else {
                items += found
            }
        }
        items += parseList(pageLines + leftoverLines, title: doc.title, reader: reader)
        return Result(layout: items.isEmpty ? .none : .list, items: Array(items.prefix(ScanLimits.maxItemsPerImport * 2)), groups: [])
    }

    /// Times like `17:00` or `06:30` anywhere mean the page uses a 24-hour clock.
    static func uses24h(_ text: String) -> Bool {
        let regex = try! NSRegularExpression(pattern: #"(?<!\d)(1[3-9]|2[0-3]|0\d):[0-5]\d(?!\s*[ap]\.?m)"#, options: [.caseInsensitive])
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // MARK: Grids

    private struct Column {
        var weekday: Int?
        var date: DateTimeReader.FoundDate?
    }

    private func parseGrid(_ rawTable: [[ScanDocument.Cell]], title: String?, reader: DateTimeReader) -> Result? {
        var table = rawTable
        guard let header = headerRow(table, reader: reader) ?? {
            // Days down the side instead of across the top: turn the table on its side.
            let turned = transpose(table)
            guard let h = headerRow(turned, reader: reader) else { return nil }
            table = turned
            return h
        }() else { return nil }

        let columns: [Column] = table[header].map { cell in
            let text = cell.text
            return Column(weekday: DateTimeReader.leadingWeekday(text), date: reader.date(in: text))
        }
        let body = Array(table.dropFirst(header + 1)).filter { row in row.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
        guard !body.isEmpty else { return nil }

        // Time labels down the first column make it a timetable; names make it a rota.
        let labelTimes = body.map { row -> (Int, Int?)? in
            let label = row.first?.text ?? ""
            if let r = reader.timeRange(in: label) { return (r.range.start, r.range.end) }
            if let t = reader.time(label) { return (t.minutes, nil) }
            return nil
        }
        let timeRows = labelTimes.compactMap { $0 }.count
        if columns.first?.weekday != nil, columns.filter({ $0.weekday != nil }).count >= 5,
           let month = calendar(body, columns: columns, reader: reader) {
            return month
        }
        if timeRows * 2 >= body.count {
            return timetable(body, columns: columns, labelTimes: labelTimes, reader: reader)
        }
        return rota(body, columns: columns, title: title, reader: reader)
    }

    /// The first row (of the first three) with at least two weekday or date headers.
    private func headerRow(_ table: [[ScanDocument.Cell]], reader: DateTimeReader) -> Int? {
        for (index, row) in table.prefix(3).enumerated() {
            let days = row.filter { cell in
                let t = cell.text
                return reader.timeRange(in: t) == nil && (DateTimeReader.leadingWeekday(t) != nil || reader.date(in: t) != nil)
            }.count
            if days >= 2 { return index }
        }
        return nil
    }

    private func transpose(_ table: [[ScanDocument.Cell]]) -> [[ScanDocument.Cell]] {
        let width = table.map(\.count).max() ?? 0
        return (0..<width).map { c in table.map { c < $0.count ? $0[c] : ScanDocument.Cell(text: "") } }
    }

    private static let offWords: Set<String> = ["off", "day off", "rest", "x", "-", "–", "—", "n/a", "na", "holiday", "leave", "vacation", "pto", "closed"]

    private func rota(_ body: [[ScanDocument.Cell]], columns: [Column], title: String?, reader: DateTimeReader) -> Result {
        var items: [ScheduleItem] = []
        var groups: [String] = []
        let shiftTitle = Self.shiftTitle(from: title)
        for row in body {
            let person = ScanText.clean(row.first?.text ?? "", limit: 60)
            var personItems = 0
            for (c, cell) in row.enumerated() where c > 0 && c < columns.count {
                let text = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !Self.offWords.contains(text.lowercased()),
                      let found = reader.timeRange(in: text) else { continue }
                let column = columns[c]
                var item = ScheduleItem(kind: .event, title: shiftTitle.title, start: found.range.start, end: found.range.end,
                                        category: "work", group: person.isEmpty ? nil : person)
                if shiftTitle.guessed { item.doubts.insert(.guessedTitle) }
                if let date = column.date {
                    item.date = date.key
                    item.doubts.formUnion(date.doubts)
                }
                // A note in the cell besides the time ("Bar", "Till 2") becomes the place.
                var rest = text
                rest.removeSubrange(found.matched)
                let note = ScanText.clean(rest, limit: ScanLimits.maxLocation).trimmingCharacters(in: CharacterSet(charactersIn: "·•-–, "))
                if !note.isEmpty { item.location = note }
                if found.range.ambiguous { item.doubts.insert(.ambiguousTime) }
                if item.overnight { item.doubts.insert(.overnight) }
                if cell.confidence < ScanLimits.lowConfidence { item.doubts.insert(.lowConfidence) }
                items.append(item)
                personItems += 1
            }
            if personItems > 0, !person.isEmpty, !groups.contains(person) { groups.append(person) }
        }
        // A rota for one person needs no "whose shifts?" choice.
        if groups.count <= 1 { for i in items.indices { items[i].group = nil } ; groups = [] }
        return Result(layout: .rota, items: items, groups: groups)
    }

    private func timetable(_ body: [[ScanDocument.Cell]], columns: [Column], labelTimes: [(Int, Int?)?], reader: DateTimeReader) -> Result {
        var items: [ScheduleItem] = []
        let datedColumns = columns.contains { $0.date != nil && $0.date!.doubts.isEmpty }
        for (r, row) in body.enumerated() {
            guard let label = labelTimes[r] else { continue }
            for (c, cell) in row.enumerated() where c > 0 && c < columns.count {
                let text = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, !Self.offWords.contains(text.lowercased()) else { continue }
                var start = label.0, end = label.1
                var doubts: Set<ScheduleItem.Doubt> = []
                var body = text
                // A time written in the cell itself wins over the row label.
                if let own = reader.timeRange(in: text) {
                    start = own.range.start; end = own.range.end
                    body.removeSubrange(own.matched)
                    if own.range.ambiguous { doubts.insert(.ambiguousTime) }
                } else if end == nil, let next = labelTimes[(r + 1)...].compactMap({ $0 }).first {
                    end = next.0
                    doubts.insert(.endFromNextRow)
                }
                let parts = Self.classParts(body)
                guard !parts.title.isEmpty else { continue }
                let column = columns[c]
                var item: ScheduleItem
                if datedColumns, let date = column.date {
                    item = ScheduleItem(kind: .event, title: parts.code.isEmpty || parts.title == parts.code ? parts.title : "\(parts.code) \(parts.title)",
                                        date: date.key, start: start, end: end, location: parts.room, courseCode: parts.code,
                                        category: Self.category(for: text, fallback: "school"))
                    doubts.formUnion(date.doubts)
                } else if let weekday = column.weekday {
                    item = ScheduleItem(kind: .classItem, title: parts.title, weekdays: [weekday], start: start, end: end,
                                        location: parts.room, courseCode: parts.code, category: "school")
                } else { continue }
                item.doubts = doubts
                if cell.confidence < ScanLimits.lowConfidence { item.doubts.insert(.lowConfidence) }
                if item.overnight { item.doubts.insert(.overnight) }
                items.append(item)
            }
        }
        return Result(layout: .timetable, items: Self.mergeClasses(items), groups: [])
    }

    /// The same class at the same time in the same room on several days becomes one class with those days.
    static func mergeClasses(_ items: [ScheduleItem]) -> [ScheduleItem] {
        var merged: [ScheduleItem] = []
        for item in items {
            if item.kind == .classItem, let i = merged.firstIndex(where: {
                $0.kind == .classItem && $0.title.lowercased() == item.title.lowercased() && $0.courseCode == item.courseCode
                    && $0.start == item.start && $0.end == item.end && $0.location.lowercased() == item.location.lowercased()
            }) {
                merged[i].weekdays = Array(Set(merged[i].weekdays + item.weekdays)).sorted()
                merged[i].doubts.formUnion(item.doubts)
            } else {
                merged.append(item)
            }
        }
        return merged
    }

    private static let codeRegex = try! NSRegularExpression(pattern: #"\b([A-Z]{2,5})\s?-?(\d{2,4}[A-Z]?)\b"#)
    /// A room at the end of a line: a room word and a number, like "Rm 12" or "Sci 120".
    private static let trailingRoomRegex = try! NSRegularExpression(
        pattern: #"\b(rm|room|hall|lab|sci|bldg|building)\s?-?\d{1,4}[A-Z]?$"#, options: [.caseInsensitive])
    private static let roomRegex = try! NSRegularExpression(
        pattern: #"^(rm|room|hall|lab|sci|bldg|building|online|zoom|lecture hall|auditorium|gym|lib|library)\b|^[A-Z]{1,4}\s?-?\d{1,4}[A-Z]?$"#,
        options: [.caseInsensitive])

    /// Splits a timetable cell like "CS 210 / Data Structures / Hall B" into code, name and room.
    static func classParts(_ text: String) -> (code: String, title: String, room: String) {
        var lines = text.split(whereSeparator: \.isNewline).map { ScanText.clean(String($0), limit: 120) }.filter { !$0.isEmpty }
        var code = ""
        var leftover = ""
        if let index = lines.firstIndex(where: { codeRegex.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }) {
            let line = lines[index]
            let m = codeRegex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))!
            let r = Range(m.range, in: line)!
            code = "\(line[Range(m.range(at: 1), in: line)!]) \(line[Range(m.range(at: 2), in: line)!])"
            var rest = line
            rest.removeSubrange(r)
            leftover = ScanText.clean(rest, limit: 120)
            lines.remove(at: index)
        }
        var room = ""
        if lines.count > 0, let last = lines.last, roomRegex.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)) != nil {
            room = last
            lines.removeLast()
        } else if let last = lines.last,
                  let m = trailingRoomRegex.firstMatch(in: last, range: NSRange(last.startIndex..., in: last)),
                  let r = Range(m.range, in: last), r.lowerBound > last.startIndex {
            // "Lecture Sci 120" read as one line: the room is the end of it.
            room = ScanText.clean(String(last[r]), limit: 120)
            lines[lines.count - 1] = ScanText.clean(String(last[..<r.lowerBound]), limit: 120)
        }
        var title = ([leftover] + lines).filter { !$0.isEmpty }.joined(separator: " ")
        if title.isEmpty { title = code }
        return (code, String(title.prefix(ScanLimits.maxTitle)), String(room.prefix(ScanLimits.maxLocation)))
    }

    // MARK: Lists

    private static let skipWords = ["day off", "off", "no shift", "rest day", "holiday"]
    private static let locationPrefix = try! NSRegularExpression(pattern: #"^\s*(location|where|place|address|venue|lieu|room)\s*[:\-]\s*"#, options: [.caseInsensitive])

    private func parseList(_ lines: [ScanDocument.Line], title: String?, reader: DateTimeReader) -> [ScheduleItem] {
        struct Draft {
            var date: DateTimeReader.FoundDate
            var range: DateTimeReader.TimeRange?
            var single: (minutes: Int, ambiguous: Bool)?
            var titles: [String] = []
            var location = ""
            var skip = false
            var closed = false
            var lowConfidence = false
            var heading: Heading?
        }
        var drafts: [Draft] = []
        var heading: Heading?
        let fallbackTitle = Self.documentTitle(title)

        for line in lines {
            var text = line.text
            let found = reader.date(in: text)
            if found == nil, let h = Self.heading(text, reader: reader) {
                // A course heading: the items under it belong to that course.
                heading = h
                if !drafts.isEmpty { drafts[drafts.count - 1].closed = true }
                continue
            }
            if let found {
                text.removeSubrange(found.matched)
                text = Self.dropWeekdays(text)
                drafts.append(Draft(date: found, heading: heading))
            }
            guard !drafts.isEmpty, !drafts[drafts.count - 1].closed else { continue }
            if line.confidence < ScanLimits.lowConfidence { drafts[drafts.count - 1].lowConfidence = true }
            if let range = reader.timeRange(in: text), drafts[drafts.count - 1].range == nil {
                drafts[drafts.count - 1].range = range.range
                text.removeSubrange(range.matched)
            } else if drafts[drafts.count - 1].range == nil, drafts[drafts.count - 1].single == nil, let one = reader.singleTime(in: text) {
                drafts[drafts.count - 1].single = (one.minutes, one.ambiguous)
                text.removeSubrange(one.matched)
            }
            let rest = ScanText.clean(text, limit: 300).trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-–à@ "))
            guard !rest.isEmpty else { continue }
            if Self.skipWords.contains(rest.lowercased()) { drafts[drafts.count - 1].skip = true; continue }
            let ns = NSRange(rest.startIndex..., in: rest)
            if let m = Self.locationPrefix.firstMatch(in: rest, range: ns), let r = Range(m.range, in: rest) {
                drafts[drafts.count - 1].location = String(rest[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            } else {
                drafts[drafts.count - 1].titles.append(rest)
            }
        }

        var items: [ScheduleItem] = []
        for draft in drafts where !draft.skip {
            let first = draft.titles.first.map { Self.stripLabel($0) } ?? ""
            let all = draft.titles.joined(separator: " ")
            var item: ScheduleItem
            switch Self.kind(for: all, timed: draft.range != nil) {
            case .event:
                // A date with no time at all isn't an event DayBoard can place (and isn't invented).
                guard draft.range != nil || draft.single != nil else { continue }
                let titleText = first.isEmpty ? (fallbackTitle ?? "") : first
                let context = ([title ?? ""] + draft.titles).joined(separator: " ")
                item = ScheduleItem(kind: .event, title: String(titleText.prefix(ScanLimits.maxTitle)), date: draft.date.key,
                                    start: draft.range?.start ?? draft.single?.minutes, end: draft.range?.end,
                                    location: String(draft.location.prefix(ScanLimits.maxLocation)),
                                    category: Self.category(for: context, fallback: "other"))
                if first.isEmpty && !titleText.isEmpty { item.doubts.insert(.guessedTitle) }
                if let code = Self.code(in: all) { item.courseCode = code }
            case let kind:
                item = Self.deadline(kind, text: first.isEmpty ? all : first, date: draft.date.key,
                                     time: draft.single?.minutes ?? draft.range?.start, heading: draft.heading)
                item.location = String(draft.location.prefix(ScanLimits.maxLocation))
            }
            item.doubts.formUnion(draft.date.doubts)
            if draft.range?.ambiguous == true || draft.single?.ambiguous == true { item.doubts.insert(.ambiguousTime) }
            if item.overnight { item.doubts.insert(.overnight) }
            if draft.lowConfidence { item.doubts.insert(.lowConfidence) }
            // The same entry written twice (two languages, a summary line) is one item.
            if items.contains(where: { $0.kind == item.kind && $0.date == item.date && $0.start == item.start && $0.end == item.end
                && (item.kind == .event || MatchText.normalize($0.title) == MatchText.normalize(item.title)) }) { continue }
            items.append(item)
        }
        return items
    }

    // MARK: Assignments, exams and course headings

    struct Heading: Equatable {
        var code: String
        var label: String
    }

    private static let headingPrefix = try! NSRegularExpression(pattern: #"^\s*(course|class|subject|module)\s*[:\-]\s*"#, options: [.caseInsensitive])
    private static let dueWords = try! NSRegularExpression(
        pattern: #"\b(due|deadline|submit(ted)?\s*by|submission|turn\s*in|hand\s*in|assignment|homework|hw|problem\s*set|pset|worksheet|essay|paper|project|lab\s*report|reading|quiz(zes)?)\b"#,
        options: [.caseInsensitive])
    private static let dueLabel = try! NSRegularExpression(
        pattern: #"\s*[-–—:,(]?\s*\b(due(\s*(date|by|on|at))?|deadline|submit\s*by|turn\s*in\s*by|hand\s*in\s*by)\b\s*[:)]?\s*"#, options: [.caseInsensitive])
    /// "at", "on", "by" left over once the date and time are taken out ("Final exam at").
    private static let trailingLink = try! NSRegularExpression(pattern: #"(\s+(at|on|by|from|@))+\s*$"#, options: [.caseInsensitive])
    private static let examWords = try! NSRegularExpression(pattern: #"\b(exam|midterm|mid-term|test)\b"#, options: [.caseInsensitive])
    private static let finalWork = try! NSRegularExpression(pattern: #"\b(project|paper|essay|report|presentation|draft|portfolio|reflection)\b"#, options: [.caseInsensitive])

    private static func has(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Same rules as the Canvas import (lib/canvas/classify.ts), so a scanned exam is the same kind of item.
    static func isExam(_ title: String) -> Bool {
        if title.range(of: #"\bpractice\b"#, options: [.regularExpression, .caseInsensitive]) != nil,
           title.range(of: #"\bquiz\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
        return has(examWords, title) || (title.range(of: #"\bfinal\b"#, options: [.regularExpression, .caseInsensitive]) != nil && !has(finalWork, title))
    }

    static func assignmentType(for title: String) -> String {
        func word(_ pattern: String) -> Bool { title.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if word(#"\bquiz(zes)?\b"#) { return "quiz" }
        if word(#"\blab\b"#) { return "lab" }
        if word(#"\b(essay|paper)\b"#) { return "paper" }
        if word(#"\bproject\b"#) { return "project" }
        return "homework"
    }

    /// Exam, assignment or plain event. A due word wins over a time range ("Lab 3 due 9:00-9:15" is still due).
    static func kind(for text: String, timed: Bool) -> ScheduleItem.Kind {
        if isExam(text) { return .exam }
        let due = text.range(of: #"\b(due|deadline|submit|submission|turn\s*in|hand\s*in)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        if due { return .assignment }
        if !timed, has(dueWords, text) { return .assignment }
        return .event
    }

    static func code(in text: String) -> String? {
        guard let m = codeRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let a = Range(m.range(at: 1), in: text), let b = Range(m.range(at: 2), in: text) else { return nil }
        return "\(text[a]) \(text[b])"
    }

    /// "CS 250 — Computer Organization" or "Course: Computer Organization" on its own line, with no date or time.
    static func heading(_ text: String, reader: DateTimeReader) -> Heading? {
        let clean = ScanText.clean(text, limit: 120)
        guard !clean.isEmpty, reader.timeRange(in: clean) == nil, reader.singleTime(in: clean) == nil else { return nil }
        let ns = NSRange(clean.startIndex..., in: clean)
        if let m = headingPrefix.firstMatch(in: clean, range: ns), let r = Range(m.range, in: clean) {
            let label = String(clean[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            return label.isEmpty ? nil : Heading(code: code(in: label) ?? "", label: label)
        }
        guard let code = code(in: clean), clean.split(separator: " ").count <= 8,
              !isExam(clean), !has(dueWords, clean), locationPrefix.firstMatch(in: clean, range: ns) == nil else { return nil }
        return Heading(code: code, label: clean.trimmingCharacters(in: CharacterSet(charactersIn: ":-–— ")))
    }

    /// An assignment or exam from the words around its date. The course comes from the line itself or
    /// the heading above it; nothing is filled in that the page doesn't show.
    static func deadline(_ kind: ScheduleItem.Kind, text: String, date: String?, time: Int?, heading: Heading?) -> ScheduleItem {
        var title = dueLabel.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        title = ScanText.clean(title, limit: 300).trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-–—() "))
        title = trailingLink.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
        var item = ScheduleItem(kind: kind, title: "", date: date, start: time, category: "school")
        if let found = code(in: title) {
            item.courseCode = found
            item.courseLabel = found
            let without = ScanText.clean(MatchText.withoutCode(title), limit: 300).trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-–—() "))
            if !without.isEmpty { title = without }
        } else if let heading {
            item.courseCode = heading.code
            item.courseLabel = heading.label
        }
        item.title = String(title.prefix(ScanLimits.maxTitle))
        item.assignmentType = kind == .exam ? "other" : assignmentType(for: title)
        return item
    }

    // MARK: Tables with column headings

    private enum Role { case title, date, time, course, room, type }

    private static func role(of header: String) -> Role? {
        let h = MatchText.normalize(header)
        let rules: [(Role, [String])] = [
            (.date, ["due date", "date", "due", "deadline", "day", "when"]),
            (.time, ["time", "due time", "start", "start time"]),
            (.course, ["course", "class", "subject", "module", "code", "course code"]),
            (.room, ["room", "location", "where", "venue", "place"]),
            (.type, ["type", "kind", "category"]),
            (.title, ["assignment", "assignments", "task", "item", "title", "name", "activity", "description", "event", "exam", "assessment", "what", "topic", "work"]),
        ]
        for (role, words) in rules where words.contains(h) { return role }
        return nil
    }

    /// A table like "Assignment | Course | Due" or "Exam | Date | Time | Room": one item per row.
    private func parseHeaderTable(_ table: [[ScanDocument.Cell]], reader: DateTimeReader) -> [ScheduleItem] {
        guard let (headerIndex, roles) = table.prefix(2).enumerated().lazy.compactMap({ index, row -> (Int, [Role?])? in
            let roles = row.map { Self.role(of: $0.text) }
            return roles.contains(.title) && roles.contains(.date) ? (index, roles) : nil
        }).first else { return [] }
        let headerText = table[headerIndex].map(\.text).joined(separator: " ")
        let dueTable = headerText.range(of: #"\b(due|deadline)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        var items: [ScheduleItem] = []
        for row in table.dropFirst(headerIndex + 1) {
            func cell(_ role: Role) -> String {
                guard let i = roles.firstIndex(of: role), i < row.count else { return "" }
                return ScanText.clean(row[i].text, limit: 300)
            }
            let titleText = cell(.title), dateText = cell(.date)
            guard !titleText.isEmpty, let found = reader.date(in: dateText) else { continue }
            var afterDate = dateText
            afterDate.removeSubrange(found.matched)
            let timeText = cell(.time).isEmpty ? afterDate : cell(.time)
            let range = reader.timeRange(in: timeText)
            let single = range == nil ? reader.singleTime(in: timeText) : nil
            let words = [titleText, cell(.type)].joined(separator: " ")
            var kind = Self.kind(for: words, timed: range != nil)
            if kind == .event, dueTable { kind = .assignment }
            var item: ScheduleItem
            if kind == .event {
                guard range != nil || single != nil else { continue }
                item = ScheduleItem(kind: .event, title: String(titleText.prefix(ScanLimits.maxTitle)), date: found.key,
                                    start: range?.range.start ?? single?.minutes, end: range?.range.end,
                                    location: String(cell(.room).prefix(ScanLimits.maxLocation)),
                                    category: Self.category(for: words, fallback: "other"))
            } else {
                let courseText = cell(.course)
                let heading = courseText.isEmpty ? nil : Heading(code: Self.code(in: courseText) ?? "", label: courseText)
                item = Self.deadline(kind, text: titleText, date: found.key, time: single?.minutes ?? range?.range.start, heading: heading)
                if item.courseLabel.isEmpty, let heading { item.courseCode = heading.code; item.courseLabel = heading.label }
                item.location = String(cell(.room).prefix(ScanLimits.maxLocation))
            }
            item.doubts.formUnion(found.doubts)
            if range?.range.ambiguous == true || single?.ambiguous == true { item.doubts.insert(.ambiguousTime) }
            if row.contains(where: { $0.confidence < ScanLimits.lowConfidence }) { item.doubts.insert(.lowConfidence) }
            items.append(item)
        }
        return items
    }

    // MARK: Month calendars

    private static let leadingDay = try! NSRegularExpression(pattern: #"^\s*(\d{1,2})(?!\d|:|\s*[ap]\.?m)\b"#, options: [.caseInsensitive])

    /// A month grid: a day number in each box, and anything written under it is an item on that day.
    /// Days in the page's month moved by `offset` (31 when the page doesn't say which month).
    static func daysIn(offset: Int, reader: DateTimeReader) -> Int {
        guard let month = reader.contextMonth, let year = reader.contextYear else { return 31 }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let first = calendar.date(from: DateComponents(year: year, month: month + offset, day: 1)),
              let range = calendar.range(of: .day, in: .month, for: first) else { return 31 }
        return range.count
    }

    private func calendar(_ body: [[ScanDocument.Cell]], columns: [Column], reader: DateTimeReader) -> Result? {
        let cells = body.flatMap { $0 }.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let numbered = cells.filter { Self.leadingDay.firstMatch(in: $0.text, range: NSRange($0.text.startIndex..., in: $0.text)) != nil }
        guard cells.count >= 7, numbered.count * 3 >= cells.count * 2 else { return nil }
        var items: [ScheduleItem] = []
        // Boxes before the 1st belong to the month before; when the numbers start again at 1, the next month.
        var monthOffset: Int?
        var previousDay = 0
        for row in body {
            for cell in row {
                let text = cell.text
                let ns = NSRange(text.startIndex..., in: text)
                var day: Int
                var writing = Substring(text)
                var fromPosition = false
                if let m = Self.leadingDay.firstMatch(in: text, range: ns), let dayRange = Range(m.range(at: 1), in: text),
                   let number = Int(text[dayRange]), (1...31).contains(number), let whole = Range(m.range, in: text) {
                    day = number
                    writing = text[whole.upperBound...]
                } else {
                    // The reader sometimes drops the number from a box with writing in it: the box after
                    // the 5th is the 6th. Flagged so the person checks it.
                    guard previousDay > 0 else { continue }
                    day = previousDay + 1
                    fromPosition = true
                    // Past the last day of that month: this box is the 1st of the next one.
                    if day > Self.daysIn(offset: monthOffset ?? 0, reader: reader) {
                        day = 1
                        monthOffset = (monthOffset ?? 0) + 1
                        previousDay = 0
                    }
                }
                if monthOffset == nil { monthOffset = day > 7 ? -1 : 0 }
                else if day < previousDay { monthOffset! += 1 }
                previousDay = day
                var date: String?
                if let month = reader.contextMonth, let year = reader.contextYear {
                    var mo = month + (monthOffset ?? 0), y = year
                    if mo == 0 { mo = 12; y -= 1 }
                    if mo == 13 { mo = 1; y += 1 }
                    date = DateTimeReader.key(y, mo, day)
                }
                // A line that is only a time ("2:00 PM - 3:00 PM", "due 11:59 PM") belongs to the entry above it.
                var entries: [String] = []
                for line in writing.split(whereSeparator: \.isNewline).map({ ScanText.clean(String($0), limit: 300) }) where !line.isEmpty {
                    var bare = line
                    if let r = reader.timeRange(in: bare) { bare.removeSubrange(r.matched) }
                    else if let t = reader.singleTime(in: bare) { bare.removeSubrange(t.matched) }
                    bare = Self.dueLabel.stringByReplacingMatches(in: bare, range: NSRange(bare.startIndex..., in: bare), withTemplate: " ")
                    if ScanText.clean(bare, limit: 300).trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-–@ ")).isEmpty, !entries.isEmpty {
                        entries[entries.count - 1] += " " + line
                    } else {
                        entries.append(line)
                    }
                }
                for entry in entries where !Self.offWords.contains(entry.lowercased()) {
                    var rest = entry
                    let range = reader.timeRange(in: rest)
                    if let range { rest.removeSubrange(range.matched) }
                    let single = range == nil ? reader.singleTime(in: rest) : nil
                    if let single { rest.removeSubrange(single.matched) }
                    rest = ScanText.clean(rest, limit: 300).trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-–@ "))
                    guard !rest.isEmpty else { continue }
                    let kind = Self.kind(for: rest, timed: range != nil)
                    var item: ScheduleItem
                    if kind == .event {
                        item = ScheduleItem(kind: .event, title: String(rest.prefix(ScanLimits.maxTitle)), date: date,
                                            start: range?.range.start ?? single?.minutes, end: range?.range.end,
                                            category: Self.category(for: rest, fallback: "other"))
                        if let code = Self.code(in: rest) { item.courseCode = code }
                    } else {
                        item = Self.deadline(kind, text: rest, date: date, time: single?.minutes ?? range?.range.start, heading: nil)
                    }
                    if reader.contextMonth == nil { item.doubts.insert(.guessedMonth) }
                    if fromPosition { item.doubts.insert(.dateFromPosition) }
                    if range?.range.ambiguous == true || single?.ambiguous == true { item.doubts.insert(.ambiguousTime) }
                    if cell.confidence < ScanLimits.lowConfidence { item.doubts.insert(.lowConfidence) }
                    if item.overnight { item.doubts.insert(.overnight) }
                    items.append(item)
                }
            }
        }
        return items.isEmpty ? nil : Result(layout: .calendar, items: items, groups: [])
    }

    private static let weekdayWord = try! NSRegularExpression(
        pattern: #"\b(sunday|monday|tuesday|wednesday|thursday|friday|saturday|sun|mon|tues?|wed|thu|thurs?|fri|sat)\b\.?,?"#, options: [.caseInsensitive])

    /// Takes the weekday names out of a line once its date has been read ("Mon, " left over from "Mon, Dec 21").
    private static func dropWeekdays(_ text: String) -> String {
        weekdayWord.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
    }

    /// "Appointment:" → "Appointment"; "Exam reminder: CHEM 110 Final" → "CHEM 110 Final".
    private static func stripLabel(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-– "))
        if let colon = trimmed.firstIndex(of: ":") {
            let after = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !after.isEmpty { return after }
            return String(trimmed[..<colon])
        }
        return trimmed
    }

    // MARK: Titles and categories

    private static let titleNoise = try! NSRegularExpression(
        pattern: #"\s*[-–—|:]?\s*\b(staff\s+)?(rota|roster|schedule|timetable|shifts?|confirmation|my\s+shifts|work\s+schedule|weekly)\b\s*"#, options: [.caseInsensitive])

    /// "Riverside Cafe - Staff Rota" → "Riverside Cafe". Nil when nothing useful is left.
    static func documentTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let clean = ScanText.clean(title, limit: 120)
        let stripped = titleNoise.stringByReplacingMatches(in: clean, range: NSRange(clean.startIndex..., in: clean), withTemplate: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—|:"))
        let words = stripped.split(separator: " ").joined(separator: " ")
        return words.isEmpty || words.lowercased() == "my" ? nil : words
    }

    private static func shiftTitle(from title: String?) -> (title: String, guessed: Bool) {
        // A plain label the person can rename, not a fact read from the image, so it isn't a doubt.
        if let place = documentTitle(title) { return ("Shift · \(place)", false) }
        return ("Work shift", false)
    }

    static func category(for text: String, fallback: String) -> String {
        let t = text.lowercased()
        let rules: [(String, [String])] = [
            ("work", ["shift", "rota", "roster", "store #", "front desk", "stockroom"]),
            ("appointment", ["appointment", "dentist", "dentaire", "doctor", "clinic", "clinique", "dental", "rendez-vous", "therapy"]),
            ("school", ["exam", "midterm", "final", "quiz", "lecture", "class", "seminar", "tutorial"]),
            ("gym", ["gym", "workout", "training"]),
        ]
        for (category, words) in rules where words.contains(where: t.contains) { return category }
        return fallback
    }
}
