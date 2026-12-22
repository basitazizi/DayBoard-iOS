import Foundation

// Smart Scan's matching engine: compares what was read with what's already on the person's board,
// so nothing is added twice and a moved deadline shows up as a change to confirm.
// Plain Swift with no network and no UI: everything it compares comes from `BoardSnapshot`, which
// the app builds from data it already holds for the signed-in person (or the guest file).
// See docs/SMART_SCAN_MATCHING.md.

/// The person's own DayBoard data, flattened for matching.
nonisolated struct BoardSnapshot: Equatable {
    struct Course: Equatable {
        var id: String
        var code: String
        var name: String
        var weekdays: [Int] = []
        var start: Int?
        var end: Int?
        var room = ""
        var color: String?
    }

    struct Work: Equatable {
        enum Kind: String, Equatable { case assignment, exam, task, event }
        var id: String
        var kind: Kind
        var title: String
        var courseID: String?
        /// For events: the day this occurrence falls on (repeating events are listed once per scanned day).
        var date: String?
        var start: Int?
        var end: Int?
        var location = ""
        /// Imported from Canvas. Updates keep Canvas' own columns and mark the field as changed by the person.
        var canvas = false
        /// Hidden by the person. Still counts as added, so a scan can't bring it back.
        var hidden = false
    }

    var courses: [Course] = []
    var work: [Work] = []
    /// Course names the person confirmed before, normalised (`MatchText.normalize`) → course id.
    var aliases: [String: String] = [:]
}

// MARK: - Text

nonisolated enum MatchText {
    private static let stopWords: Set<String> = ["the", "a", "an", "of", "to", "for", "and", "in", "on", "at", "intro", "introduction"]
    private static let romans: [String: String] = ["i": "1", "ii": "2", "iii": "3", "iv": "4", "v": "5", "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10"]

    /// Lower case, no accents, "&" → "and", punctuation → spaces, single spaces.
    static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "&", with: " and ")
        let mapped = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(mapped).split(separator: " ").joined(separator: " ")
    }

    /// Words worth comparing. Numbers stay as their own words; "II" after a word becomes "2", and a
    /// number stuck to a word ("Quiz3") is split off.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        for word in normalize(text).split(separator: " ").map(String.init) {
            if let split = word.firstIndex(where: \.isNumber), split != word.startIndex, word[split...].allSatisfy(\.isNumber) {
                out.append(String(word[..<split]))
                out.append(String(Int(word[split...]) ?? 0))
                continue
            }
            if word.allSatisfy(\.isNumber) { out.append(String(Int(word) ?? 0)); continue }   // "03" = "3"
            if !out.isEmpty, let n = romans[word] { out.append(n); continue }
            if !stopWords.contains(word) { out.append(word) }
        }
        return out
    }

    static func numbers(_ text: String) -> [String] { tokens(text).filter { $0.allSatisfy(\.isNumber) } }

    private static let codeRegex = try! NSRegularExpression(pattern: #"(?<![A-Za-z])([A-Za-z]{2,5})[\s\-_.]?([0-9OoIlSB]{2,4}[A-Za-z]?)(?![A-Za-z0-9])"#)

    /// One spelling for a course code: `CS 250`, `cs-250`, `CS250` and a misread `CS 25O` are all `CS250`.
    /// Letter-for-digit fixes apply only to the number part, and only when the result is all digits.
    /// "BIO101" as people write it: "BIO 101".
    static func spacedCode(_ canonical: String) -> String {
        guard let firstDigit = canonical.firstIndex(where: \.isNumber), firstDigit > canonical.startIndex else { return canonical }
        return canonical[..<firstDigit] + " " + canonical[firstDigit...]
    }

    static func canonicalCode(_ text: String) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        for match in codeRegex.matches(in: text, range: range) {
            guard let lettersRange = Range(match.range(at: 1), in: text), let numberRange = Range(match.range(at: 2), in: text) else { continue }
            let letters = text[lettersRange].uppercased()
            var number = String(text[numberRange])
            var suffix = ""
            // "101A" keeps its section letter; a trailing O, I, l, S or B is a misread digit instead.
            if let last = number.last, last.isLetter, !"OoIlSB".contains(last), number.dropLast().contains(where: \.isNumber) {
                suffix = String(last).uppercased()
                number.removeLast()
            }
            let fixed = String(number.map { c -> Character in
                switch c { case "O", "o": "0"; case "I", "l": "1"; case "S": "5"; case "B": "8"; default: c }
            })
            guard fixed.allSatisfy(\.isNumber), fixed.contains(where: { _ in true }), number.contains(where: \.isNumber) else { continue }
            return letters + fixed + suffix
        }
        return nil
    }

    /// The text without its course code, for comparing names ("CS 250 Computer Organization" → "Computer Organization").
    static func withoutCode(_ text: String) -> String {
        var out = text
        // Only real codes (a number part with a digit): "Calc II" keeps its "II".
        for match in codeRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let numberRange = Range(match.range(at: 2), in: text), text[numberRange].contains(where: \.isNumber),
                  let whole = Range(match.range, in: out) else { continue }
            out.replaceSubrange(whole, with: " ")
        }
        return out
    }

    /// Jaro–Winkler similarity of two words, 0…1.
    static func jaroWinkler(_ a: String, _ b: String) -> Double {
        let s = Array(a), t = Array(b)
        if s.isEmpty || t.isEmpty { return s.isEmpty && t.isEmpty ? 1 : 0 }
        let window = max(0, max(s.count, t.count) / 2 - 1)
        var sMatched = [Bool](repeating: false, count: s.count), tMatched = [Bool](repeating: false, count: t.count)
        var matches = 0
        for i in s.indices {
            let lo = max(0, i - window), hi = min(t.count - 1, i + window)
            guard lo <= hi else { continue }
            for j in lo...hi where !tMatched[j] && s[i] == t[j] {
                sMatched[i] = true; tMatched[j] = true; matches += 1
                break
            }
        }
        guard matches > 0 else { return 0 }
        var transpositions = 0, k = 0
        for i in s.indices where sMatched[i] {
            while !tMatched[k] { k += 1 }
            if s[i] != t[k] { transpositions += 1 }
            k += 1
        }
        let m = Double(matches)
        let jaro = (m / Double(s.count) + m / Double(t.count) + (m - Double(transpositions) / 2) / m) / 3
        let prefix = Double(zip(s, t).prefix(4).prefix { $0 == $1 }.count)
        return jaro + prefix * 0.1 * (1 - jaro)
    }

    /// How alike two titles are, 0…1: shared words, allowing small misspellings in longer words.
    /// Numbers only ever match the same number, so "Quiz 3" and "Quiz 4" are never alike.
    static func similarity(_ a: String, _ b: String) -> Double {
        let x = tokens(a), y = tokens(b)
        if x.isEmpty || y.isEmpty { return x.isEmpty && y.isEmpty ? 1 : 0 }
        func word(_ p: String, _ q: String) -> Double {
            if p == q { return 1 }
            if p.allSatisfy(\.isNumber) || q.allSatisfy(\.isNumber) { return 0 }
            guard p.count >= 4, q.count >= 4 else { return 0 }
            let score = jaroWinkler(p, q)
            return score >= 0.9 ? score : 0
        }
        let left = x.reduce(0.0) { sum, p in sum + (y.map { word(p, $0) }.max() ?? 0) }
        let right = y.reduce(0.0) { sum, q in sum + (x.map { word(q, $0) }.max() ?? 0) }
        return (left + right) / Double(x.count + y.count)
    }

    static func sameNumbers(_ a: String, _ b: String) -> Bool { numbers(a).sorted() == numbers(b).sorted() }

    /// Each word of `short` starts a word of `long`, in order ("Comp Org" → "Computer Organization").
    static func isAbbreviation(_ short: String, of long: String) -> Bool {
        let s = tokens(short), l = tokens(long)
        guard !s.isEmpty, s.count <= l.count, s.joined() != l.joined() else { return false }
        if s.count == 1 { return s[0].count >= 4 && l.count >= 1 && l[0].hasPrefix(s[0]) && l[0] != s[0] }
        var i = 0
        for word in l where i < s.count {
            let number = s[i].allSatisfy(\.isNumber)
            if word == s[i] || (!number && s[i].count >= 2 && word.hasPrefix(s[i])) { i += 1 }
        }
        return i == s.count
    }

    /// Every word of `short` appears in `long`, a short name ("History" → "World History").
    static func isPartOf(_ short: String, _ long: String) -> Bool {
        let s = Set(tokens(short)), l = tokens(long)
        guard !s.isEmpty, l.count <= 4, s.count < Set(l).count else { return false }
        return s.isSubset(of: Set(l)) && s.contains { !$0.allSatisfy(\.isNumber) }
    }

    private static let genericWords: Set<String> = [
        "homework", "hw", "assignment", "assignments", "reading", "readings", "quiz", "lab", "exam", "test", "project",
        "essay", "paper", "worksheet", "problem", "set", "pset", "discussion", "post", "due", "class", "lecture",
        "response", "journal", "practice", "review", "shift", "work", "appointment", "meeting"
    ]

    /// "Homework" or "Reading response": a name used for many different items, so it can't identify one.
    static func isGeneric(_ title: String) -> Bool {
        let words = tokens(title)
        return words.allSatisfy { genericWords.contains($0) } && !words.contains { $0.allSatisfy(\.isNumber) }
    }
}

// MARK: - Results

nonisolated struct CourseMatch: Equatable {
    enum Strength: Int, Comparable {
        case none, medium, strong, certain
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    /// The course to link, when one is clearly best.
    var courseID: String?
    var strength: Strength = .none
    /// Two or more courses fit about equally well: the person picks.
    var candidates: [String] = []
    /// The page named a course (so "no match" is worth telling the person about).
    var named = false

    var isAmbiguous: Bool { courseID == nil && candidates.count > 1 }
    var isConfident: Bool { courseID != nil && strength >= .strong }
}

nonisolated struct ScanReview: Equatable {
    enum Group: Int, CaseIterable, Comparable {
        case newItem, possibleUpdate, needsReview, alreadyAdded
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    /// A separate rating for each step, shown as plain words, never as a percentage.
    enum Level: Int, Comparable {
        case low, medium, high
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    struct Existing: Equatable {
        enum Table: String, Equatable { case events, courses, assignments, exams, tasks }
        var table: Table
        var id: String
        var title: String
        var canvas = false
        var hidden = false
    }

    /// One detail that differs between the scan and the existing item.
    struct Change: Equatable, Hashable {
        enum Field: String, Equatable, Hashable { case date, start, end, location, days }
        var field: Field
        var old: String
        var new: String
    }

    var group: Group = .newItem
    var course = CourseMatch()
    var existing: Existing?
    var changes: [Change] = []
    var notes: [String] = []
    var reading: Level = .high
    var parsing: Level = .high
    var courseLevel: Level = .high
    var duplicate: Level = .high

    /// Something the person must settle before the item can be added.
    var needsCourseChoice: Bool { course.isAmbiguous }
}

// MARK: - Matcher

nonisolated struct ScanMatcher {
    var board: BoardSnapshot

    // MARK: Courses

    /// Finds the course a page means by `label` (a name or heading) and `code`.
    func matchCourse(label: String, code: String) -> CourseMatch {
        let name = MatchText.withoutCode(label)
        let canonical = MatchText.canonicalCode(code) ?? MatchText.canonicalCode(label)
        let named = !MatchText.tokens(name).isEmpty || canonical != nil
        guard named else { return CourseMatch() }

        // 1. A name the person confirmed before.
        for key in [label, name, code, "\(code) \(name)"].map(MatchText.normalize) where !key.isEmpty {
            if let id = board.aliases[key], board.courses.contains(where: { $0.id == id }) {
                return CourseMatch(courseID: id, strength: .certain, named: true)
            }
        }
        // A code the person settled before, when the page gives only the code.
        if MatchText.tokens(name).isEmpty, let canonical {
            for key in [MatchText.spacedCode(canonical), canonical].map(MatchText.normalize) {
                if let id = board.aliases[key], board.courses.contains(where: { $0.id == id }) {
                    return CourseMatch(courseID: id, strength: .certain, named: true)
                }
            }
        }

        var scores: [String: CourseMatch.Strength] = [:]
        var byCode: [String] = [], byName: [String] = []
        for course in board.courses {
            var best = CourseMatch.Strength.none
            if let canonical, let theirs = MatchText.canonicalCode(course.code) ?? MatchText.canonicalCode(course.name), canonical == theirs {
                best = .strong
                byCode.append(course.id)
            }
            let courseName = MatchText.withoutCode(course.name)
            if !MatchText.tokens(name).isEmpty {
                if MatchText.tokens(name) == MatchText.tokens(courseName) {
                    best = max(best, .strong)
                    byName.append(course.id)
                } else if MatchText.isAbbreviation(name, of: courseName) || MatchText.isPartOf(name, courseName)
                            || (MatchText.similarity(name, courseName) >= 0.88 && MatchText.sameNumbers(name, courseName)) {
                    best = max(best, .medium)
                }
            }
            if best > .none { scores[course.id] = best }
        }

        // The code points to one course and the name to another: ask.
        if !byCode.isEmpty, !byName.isEmpty, Set(byCode).isDisjoint(with: byName) {
            return CourseMatch(candidates: byCode + byName, named: true)
        }
        // The code and the name agree: that course, even if another shares the name.
        if let agreed = byCode.first(where: byName.contains) {
            return CourseMatch(courseID: agreed, strength: .strong, named: true)
        }
        guard let top = scores.values.max() else { return CourseMatch(named: true) }
        let leaders = scores.filter { $0.value == top }.map(\.key).sorted()
        if leaders.count > 1 { return CourseMatch(candidates: leaders, named: true) }
        return CourseMatch(courseID: leaders[0], strength: top, named: true)
    }

    // MARK: Items

    /// Sorts every item into New, Possible update, Needs review or Already added.
    func review(_ items: [ScheduleItem]) -> [UUID: ScanReview] {
        var out: [UUID: ScanReview] = [:]
        var seen: [String: UUID] = [:]
        let repeatedTitles = Dictionary(grouping: items, by: { "\($0.kind)|\(MatchText.tokens($0.title).joined(separator: " "))" })
            .filter { $0.value.count > 1 }.keys
        for item in items {
            var review = check(item, repeatedOnPage: repeatedTitles.contains("\(item.kind)|\(MatchText.tokens(item.title).joined(separator: " "))"))
            // The same item read twice on one page is offered once.
            let key = [item.kind.rawValue, MatchText.tokens(item.title).joined(separator: " "), item.date ?? "", item.start.map(String.init) ?? "",
                       item.weekdays.map(String.init).joined(separator: ","), item.group ?? ""].joined(separator: "|")
            if seen[key] != nil {
                review.group = .alreadyAdded
                review.duplicate = .high
                review.existing = nil
                review.notes = ["Listed twice on this page"]
            } else {
                seen[key] = item.id
            }
            out[item.id] = review
        }
        return out
    }

    func check(_ item: ScheduleItem, repeatedOnPage: Bool = false) -> ScanReview {
        var review = ScanReview()
        review.reading = item.doubts.contains(.lowConfidence) ? .low : .high
        review.parsing = !item.isComplete ? .low : item.doubts.subtracting([.lowConfidence, .assumedYear]).isEmpty ? .high : .medium

        // Which course this belongs to.
        switch item.kind {
        case .classItem:
            review.course = classCourse(item)
        case .assignment, .exam:
            if let picked = item.courseID {
                // "" is the person's choice of no course.
                review.course = picked.isEmpty ? CourseMatch() : CourseMatch(courseID: picked, strength: .certain, named: true)
            } else {
                review.course = matchCourse(label: item.courseLabel, code: item.courseCode)
            }
        case .event:
            review.course = CourseMatch()
        }
        review.courseLevel = courseLevel(review.course, kind: item.kind)
        if review.course.isAmbiguous { review.notes.append("More than one of your courses could match. Choose one.") }
        else if item.kind != .classItem, item.kind != .event, review.course.named, review.course.courseID == nil {
            review.notes.append("No matching course found. Choose one, or add it without a course.")
        } else if review.course.strength == .medium {
            review.notes.append("Course matched by a similar name. Check it.")
        }

        // Already on the board, or a change to something that is?
        let linked = review.course.courseID
        switch item.kind {
        case .event: findEvent(item, into: &review)
        case .classItem: findClass(item, courseID: linked, into: &review)
        case .assignment: findWork(item, courseID: linked, kinds: [.assignment, .task], table: .assignments, repeatedOnPage: repeatedOnPage, into: &review)
        case .exam: findWork(item, courseID: linked, kinds: [.exam], table: .exams, repeatedOnPage: repeatedOnPage, into: &review)
        }

        if review.group == .newItem, [review.reading, review.parsing, review.courseLevel, review.duplicate].contains(where: { $0 < .high }) {
            review.group = .needsReview
        }
        return review
    }

    private func courseLevel(_ match: CourseMatch, kind: ScheduleItem.Kind) -> ScanReview.Level {
        if match.isAmbiguous { return .low }
        if match.courseID != nil { return match.strength >= .strong ? .high : .medium }
        // Nothing named, or a timetable class that is simply new: nothing to be unsure about.
        if !match.named || kind == .classItem || kind == .event { return .high }
        return .low
    }

    /// A timetable class is an existing course only when the name fits too: "CS 210 Lab" isn't
    /// "CS 210 Data Structures" just because they share a code.
    private func classCourse(_ item: ScheduleItem) -> CourseMatch {
        if let picked = item.courseID {
            return picked.isEmpty ? CourseMatch(named: true) : CourseMatch(courseID: picked, strength: .certain, named: true)
        }
        var match = matchCourse(label: item.title, code: item.courseCode)
        if let id = match.courseID, match.strength < .certain, let course = board.courses.first(where: { $0.id == id }) {
            let theirs = MatchText.withoutCode(course.name), ours = MatchText.withoutCode(item.title)
            let nameFits = MatchText.tokens(ours).isEmpty || MatchText.similarity(ours, theirs) >= 0.6
                || MatchText.isAbbreviation(ours, of: theirs) || MatchText.isAbbreviation(theirs, of: ours)
            if !nameFits { match = CourseMatch(named: true) }
        }
        match.candidates = match.candidates.filter { id in
            guard let course = board.courses.first(where: { $0.id == id }) else { return false }
            return MatchText.similarity(MatchText.withoutCode(item.title), MatchText.withoutCode(course.name)) >= 0.6
                || MatchText.canonicalCode(course.code) == MatchText.canonicalCode(item.courseCode)
        }
        if match.candidates.count == 1 { match = CourseMatch(courseID: match.candidates[0], strength: .medium, named: true) }
        return match
    }

    // MARK: Finding existing items

    private func findEvent(_ item: ScheduleItem, into review: inout ScanReview) {
        guard let date = item.date else { return }
        let sameDay = board.work.filter { $0.kind == .event && $0.date == date }
        for existing in sameDay {
            guard let start = item.start, let theirs = existing.start, abs(start - theirs) <= 10 else { continue }
            let similar = MatchText.similarity(item.title, existing.title) >= 0.6 && MatchText.sameNumbers(item.title, existing.title)
            guard similar || (item.end != nil && item.end == existing.end) else { continue }
            review.existing = .init(table: .events, id: existing.id, title: existing.title, canvas: existing.canvas, hidden: existing.hidden)
            var changes: [ScanReview.Change] = []
            if similar, let end = item.end, let old = existing.end, end != old {
                changes.append(.init(field: .end, old: String(old), new: String(end)))
            }
            if similar, !item.location.isEmpty, !existing.location.isEmpty,
               MatchText.normalize(item.location) != MatchText.normalize(existing.location) {
                changes.append(.init(field: .location, old: existing.location, new: item.location))
            }
            settle(&review, changes: changes, hidden: existing.hidden, canvas: existing.canvas)
            return
        }
        // Same named, specific event on the same day at another time: it may have moved.
        guard !MatchText.isGeneric(item.title) else { return }
        let moved = sameDay.filter { MatchText.similarity(item.title, $0.title) >= 0.9 && MatchText.sameNumbers(item.title, $0.title) }
        if moved.count == 1, let existing = moved.first {
            review.existing = .init(table: .events, id: existing.id, title: existing.title, canvas: existing.canvas, hidden: existing.hidden)
            var changes: [ScanReview.Change] = []
            if item.start != existing.start { changes.append(.init(field: .start, old: existing.start.map(String.init) ?? "", new: item.start.map(String.init) ?? "")) }
            if item.end != existing.end { changes.append(.init(field: .end, old: existing.end.map(String.init) ?? "", new: item.end.map(String.init) ?? "")) }
            settle(&review, changes: changes, hidden: existing.hidden, canvas: existing.canvas)
        }
    }

    private func findClass(_ item: ScheduleItem, courseID: String?, into review: inout ScanReview) {
        guard let courseID, let course = board.courses.first(where: { $0.id == courseID }) else {
            if let shared = board.courses.first(where: { MatchText.canonicalCode($0.code) != nil && MatchText.canonicalCode($0.code) == MatchText.canonicalCode(item.courseCode) }),
               !review.course.isAmbiguous {
                review.notes.append("Will be added as a new class. It shares the code \(item.courseCode) with \(shared.name).")
            }
            return
        }
        review.existing = .init(table: .courses, id: course.id, title: course.name.isEmpty ? course.code : course.name)
        var changes: [ScanReview.Change] = []
        if Set(item.weekdays) != Set(course.weekdays), !item.weekdays.isEmpty {
            changes.append(.init(field: .days, old: course.weekdays.sorted().map(String.init).joined(separator: ","),
                                 new: item.weekdays.sorted().map(String.init).joined(separator: ",")))
        }
        if let start = item.start, start != course.start { changes.append(.init(field: .start, old: course.start.map(String.init) ?? "", new: String(start))) }
        if let end = item.end, end != course.end { changes.append(.init(field: .end, old: course.end.map(String.init) ?? "", new: String(end))) }
        if !item.location.isEmpty, MatchText.normalize(item.location) != MatchText.normalize(course.room) {
            changes.append(.init(field: .location, old: course.room, new: item.location))
        }
        settle(&review, changes: changes, hidden: false, canvas: false)
    }

    private func findWork(_ item: ScheduleItem, courseID: String?, kinds: [BoardSnapshot.Work.Kind], table: ScanReview.Existing.Table,
                          repeatedOnPage: Bool, into review: inout ScanReview) {
        func courseFits(_ existing: BoardSnapshot.Work) -> Bool {
            courseID == nil || existing.courseID == nil || courseID == existing.courseID
        }
        let pool = board.work.filter { kinds.contains($0.kind) && courseFits($0) }
        let examType = Self.examType(item.title)
        func sameThing(_ existing: BoardSnapshot.Work, strict: Bool) -> Bool {
            guard MatchText.sameNumbers(item.title, existing.title) else { return false }
            if item.kind == .exam, let examType, examType == Self.examType(existing.title), courseID != nil, courseID == existing.courseID { return true }
            return MatchText.similarity(item.title, existing.title) >= (strict ? 0.9 : 0.85)
        }

        // Same item on the same day: already added (or a changed time).
        if let date = item.date, let existing = pool.first(where: { $0.date == date && sameThing($0, strict: false) }) {
            review.existing = .init(table: Self.table(existing.kind, fallback: table), id: existing.id, title: existing.title, canvas: existing.canvas, hidden: existing.hidden)
            var changes: [ScanReview.Change] = []
            if let start = item.start, let old = existing.start, start != old {
                changes.append(.init(field: .start, old: String(old), new: String(start)))
            }
            settle(&review, changes: changes, hidden: existing.hidden, canvas: existing.canvas)
            return
        }
        // The same specific item with another date: the deadline may have moved. Never for names
        // like "Homework" or "Reading response" that stand for many items.
        guard !repeatedOnPage, !MatchText.isGeneric(item.title), let date = item.date else { return }
        let lookAlikes = pool.filter { $0.date != nil && $0.date != date && sameThing($0, strict: true) }
        // A moved deadline is the same course's item (or neither has a course), within about six weeks.
        let named = review.course.named
        let sameCourse: (BoardSnapshot.Work) -> Bool = { existing in
            courseID != nil ? existing.courseID == courseID : (!named && existing.courseID == nil)
        }
        let moved = lookAlikes.filter { sameCourse($0) && (Self.daysBetween($0.date!, date).map { abs($0) <= 45 } ?? false) }
        guard !moved.isEmpty else {
            if let other = lookAlikes.first, !other.hidden {
                review.notes.append("An item with this name is on \(Self.shortDate(other.date!)). Check it's a different one.")
                review.duplicate = .medium
            }
            return
        }
        if moved.count > 1 {
            review.notes.append("Looks like one of several items with this name. Check it isn't already added.")
            review.duplicate = .medium
            return
        }
        let existing = moved[0]
        review.existing = .init(table: Self.table(existing.kind, fallback: table), id: existing.id, title: existing.title, canvas: existing.canvas, hidden: existing.hidden)
        var changes = [ScanReview.Change(field: .date, old: existing.date ?? "", new: date)]
        if let start = item.start, start != existing.start { changes.append(.init(field: .start, old: existing.start.map(String.init) ?? "", new: String(start))) }
        settle(&review, changes: changes, hidden: existing.hidden, canvas: existing.canvas)
    }

    /// Already added when nothing differs; a possible update when something does (never for hidden items).
    private func settle(_ review: inout ScanReview, changes: [ScanReview.Change], hidden: Bool, canvas: Bool) {
        if changes.isEmpty || hidden {
            review.group = .alreadyAdded
            review.changes = []
            if hidden { review.notes.append(canvas ? "You hid this Canvas item. It won't be added again." : "You hid this item. It won't be added again.") }
        } else {
            review.group = .possibleUpdate
            review.changes = changes
            if canvas { review.notes.append("From Canvas. If you update it, the next Canvas sync keeps your change.") }
        }
    }

    private static func table(_ kind: BoardSnapshot.Work.Kind, fallback: ScanReview.Existing.Table) -> ScanReview.Existing.Table {
        switch kind {
        case .assignment: .assignments
        case .exam: .exams
        case .task: .tasks
        case .event: .events
        }
    }

    static func daysBetween(_ a: String, _ b: String) -> Int? {
        guard let x = DateTimeReader.dayDate(a), let y = DateTimeReader.dayDate(b) else { return nil }
        return Int((y.timeIntervalSince(x) / 86_400).rounded())
    }

    static func shortDate(_ key: String) -> String {
        guard let date = DateTimeReader.dayDate(key) else { return key }
        let f = DateFormatter()
        f.locale = .current
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f.string(from: date)
    }

    /// "Midterm 2", "Final", "Quiz 3": the kind of exam and its number, used to match exams by course.
    static func examType(_ title: String) -> String? {
        let words = MatchText.tokens(title)
        for (i, word) in words.enumerated() where ["midterm", "final", "quiz", "exam", "test"].contains(word) {
            let number = i + 1 < words.count && words[i + 1].allSatisfy(\.isNumber) ? " " + words[i + 1] : ""
            return word + number
        }
        return nil
    }
}
