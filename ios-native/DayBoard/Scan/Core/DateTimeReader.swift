import Foundation

/// Reads times, time ranges, weekdays and dates out of recognised text. It never fills a gap with a
/// guess silently: anything it had to assume comes back as a `ScheduleItem.Doubt`.
nonisolated struct DateTimeReader {
    /// Today, for picking a year when the image doesn't show one.
    var today: Date
    /// Read `03/04` as 3 April (true) or March 4 (false). Comes from the phone's region.
    var dayFirst: Bool
    /// The document writes times like `17:00`, so a bare `9-5` is 24-hour too.
    var prefers24h = false
    /// A month and year the page mentions ("Week of 14 December 2026"), used for headers like `Mon 14`.
    var contextMonth: Int?
    var contextYear: Int?
    /// The only year on the page ("Spring 2027"), when no month comes with it.
    var pageYear: Int?
    /// Any day of the week the page says it covers ("Week of December 14").
    var weekOf: String?

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    // MARK: Times

    struct TimeRange: Equatable {
        var start: Int
        var end: Int
        var ambiguous = false
    }

    private static let timePattern = #"(\d{1,2})(?:[:.h](\d{2}))?\s*(a\.?\s?m\.?|p\.?\s?m\.?|a|p)?"#
    private static let dash = #"\s*(?:-|–|—|~|to|until|till)\s*"#
    private static let rangeRegex = try! NSRegularExpression(pattern: #"(?<![\d:/])"# + timePattern + dash + timePattern + #"(?![\d/])"#, options: [.caseInsensitive])
    private static let singleRegex = try! NSRegularExpression(pattern: #"^\s*"# + timePattern + #"\s*$"#, options: [.caseInsensitive])
    private static let fourDigitRange = try! NSRegularExpression(pattern: #"\b([01]\d|2[0-3])([0-5]\d)\s*(?:-|–|—|~|to)\s*([01]\d|2[0-3])([0-5]\d)\b"#)

    private struct Clock { var hour: Int; var minute: Int; var meridiem: Character?; var padded: Bool }

    private static func clock(_ match: NSTextCheckingResult, in text: String, from group: Int) -> Clock? {
        func part(_ i: Int) -> String? {
            let r = match.range(at: i)
            guard r.location != NSNotFound, let range = Range(r, in: text) else { return nil }
            return String(text[range])
        }
        guard let hourText = part(group), let hour = Int(hourText) else { return nil }
        let minute = part(group + 1).flatMap(Int.init) ?? 0
        let meridiem = part(group + 2)?.lowercased().first { $0 == "a" || $0 == "p" }
        guard minute < 60, hour <= 24, meridiem == nil || (1...12).contains(hour) else { return nil }
        return Clock(hour: hour, minute: minute, meridiem: meridiem, padded: hourText.count == 2 && hourText.hasPrefix("0"))
    }

    private static func minutes(_ c: Clock, meridiem: Character?) -> Int {
        var hour = c.hour % 24
        if let m = meridiem { hour = c.hour % 12 + (m == "p" ? 12 : 0) }
        return hour * 60 + c.minute
    }

    /// A single time such as `8:00 AM` or `14:30`, when that is the whole text.
    func time(_ text: String) -> (minutes: Int, ambiguous: Bool)? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let ns = NSRange(text.startIndex..., in: text)
        guard let match = Self.singleRegex.firstMatch(in: text, range: ns),
              let c = Self.clock(match, in: text, from: 1) else { return nil }
        // A lone number is only a time when it looks like one ("8:00", "8am", "14:00"), not "12" or "204".
        guard c.meridiem != nil || text.contains(":") || text.contains(".") else { return nil }
        if c.meridiem != nil || c.hour > 12 || c.hour == 0 || c.padded || prefers24h { return (Self.minutes(c, meridiem: c.meridiem), false) }
        return (Self.likely(c), true)
    }

    private static let inlineRegex = try! NSRegularExpression(pattern: #"(?<![\d:/.])"# + timePattern + #"(?![\d/])"#, options: [.caseInsensitive])
    private static let noonRegex = try! NSRegularExpression(pattern: #"\b(noon|midday|midnight)\b"#, options: [.caseInsensitive])

    /// The first single time inside a line ("Due Mar 6 at 11:59 PM", "midterm 2pm"). Only clear times
    /// count: with a colon or am/pm, so "Room 204" or "Chapter 12" are never read as times.
    func singleTime(in text: String) -> (minutes: Int, ambiguous: Bool, matched: Range<String.Index>)? {
        let ns = NSRange(text.startIndex..., in: text)
        if let m = Self.noonRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text) {
            return (text[r].lowercased() == "midnight" ? 23 * 60 + 59 : 12 * 60, false, r)
        }
        for match in Self.inlineRegex.matches(in: text, range: ns) {
            guard let r = Range(match.range, in: text), let c = Self.clock(match, in: text, from: 1) else { continue }
            let piece = text[r]
            guard c.meridiem != nil || piece.contains(":") else { continue }
            // "at 9a" is a time, but a lone "a" after a number in a sentence ("12 a week") is not.
            if c.meridiem != nil, !piece.contains(":"), !piece.lowercased().contains("m") { continue }
            if c.meridiem != nil || c.hour > 12 || c.hour == 0 || c.padded || prefers24h { return (Self.minutes(c, meridiem: c.meridiem), false, r) }
            return (Self.likely(c), true, r)
        }
        if let m = Self.atHourRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text),
           let hour = Int(text[Range(m.range(at: 1), in: text)!]), (1...12).contains(hour) {
            return (Self.likely(Clock(hour: hour, minute: 0, meridiem: nil, padded: false)), true, r)
        }
        return nil
    }

    /// "at 3" or "at 3 o'clock" at the end of a phrase. Not "at 12 Main Street".
    private static let atHourRegex = try! NSRegularExpression(pattern: #"(?:\bat|@)\s+(\d{1,2})(?:\s*o'?clock)?(?=\s*(?:$|[,.;!)]|(?:in|on|with|for|sharp)\b))"#, options: [.caseInsensitive])

    /// With no AM or PM, 1 to 6 is almost always the afternoon. Always flagged for the person to check.
    private static func likely(_ c: Clock) -> Int {
        minutes(c, meridiem: nil) + ((1...6).contains(c.hour) ? 12 * 60 : 0)
    }

    /// The first time range in the text, like `9:00-17:00`, `10a–2p` or `22:00 to 06:00`.
    func timeRange(in text: String) -> (range: TimeRange, matched: Range<String.Index>)? {
        let ns = NSRange(text.startIndex..., in: text)
        if let m = Self.fourDigitRange.firstMatch(in: text, range: ns), let r = Range(m.range, in: text) {
            let n = (1...4).map { Int(text[Range(m.range(at: $0), in: text)!])! }
            return (TimeRange(start: n[0] * 60 + n[1], end: n[2] * 60 + n[3]), r)
        }
        guard let match = Self.rangeRegex.firstMatch(in: text, range: ns), let r = Range(match.range, in: text),
              let a = Self.clock(match, in: text, from: 1), let b = Self.clock(match, in: text, from: 4) else { return nil }
        // "9-5" with no colon and no am/pm is too likely to be something else (a score, a page range).
        let matchedText = text[r]
        guard a.meridiem != nil || b.meridiem != nil || matchedText.contains(":") || matchedText.contains(".") || matchedText.lowercased().contains("h") else { return nil }

        var am = a.meridiem, bm = b.meridiem
        var ambiguous = false
        if am == nil, let bm {
            // "10-2pm" is 10 AM to 2 PM; "1-3pm" is 1 PM to 3 PM.
            let same = Self.minutes(a, meridiem: bm), end = Self.minutes(b, meridiem: bm)
            am = same < end ? bm : (bm == "p" ? "a" : "p")
        } else if bm == nil, let am {
            let start = Self.minutes(a, meridiem: am), same = Self.minutes(b, meridiem: am)
            bm = same > start ? am : (am == "a" ? "p" : "a")
        }
        let twentyFour = am == nil && (a.hour > 12 || b.hour > 12 || a.hour == 0 || b.hour == 0 || a.padded || b.padded || prefers24h)
        var start = Self.minutes(a, meridiem: twentyFour ? nil : am)
        var end = Self.minutes(b, meridiem: twentyFour ? nil : bm)
        if am == nil && !twentyFour {
            // "9:00-5:00": almost always 9 AM to 5 PM, but flagged so the person checks it.
            ambiguous = true
            if end <= start { end += 12 * 60 }
            if start < 7 * 60 { start += 12 * 60; end = (end + 12 * 60) % (24 * 60) }
        }
        return (TimeRange(start: start, end: end % (24 * 60), ambiguous: ambiguous), r)
    }

    // MARK: Weekdays

    private static let weekdayNames: [(String, Int)] = [
        ("sunday", 0), ("monday", 1), ("tuesday", 2), ("wednesday", 3), ("thursday", 4), ("friday", 5), ("saturday", 6),
        ("tues", 2), ("weds", 3), ("thurs", 4), ("thur", 4),
        ("sun", 0), ("mon", 1), ("tue", 2), ("wed", 3), ("thu", 4), ("fri", 5), ("sat", 6)
    ]

    /// The weekday a word names, like `Mon`, `Tuesday` or `Thurs.`.
    static func weekday(word: String) -> Int? {
        let w = word.lowercased().trimmingCharacters(in: CharacterSet.letters.inverted)
        return weekdayNames.first { $0.0 == w }?.1
    }

    /// The weekday at the start of a header like `Mon 14`, `Monday` or `Tue, Dec 15`.
    static func leadingWeekday(_ text: String) -> Int? {
        let first = text.split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? ""
        return weekday(word: first)
    }

    // MARK: Dates

    struct FoundDate: Equatable {
        var key: String
        var doubts: Set<ScheduleItem.Doubt> = []
        var matched: Range<String.Index>
    }

    private static let months: [(String, Int)] = [
        ("january", 1), ("february", 2), ("march", 3), ("april", 4), ("june", 6), ("july", 7), ("august", 8),
        ("september", 9), ("october", 10), ("november", 11), ("december", 12),
        ("sept", 9), ("jan", 1), ("feb", 2), ("mar", 3), ("apr", 4), ("may", 5), ("jun", 6), ("jul", 7),
        ("aug", 8), ("sep", 9), ("oct", 10), ("nov", 11), ("dec", 12)
    ]
    private static let monthAlternation = months.map(\.0).joined(separator: "|")
    private static let isoRegex = try! NSRegularExpression(pattern: #"\b(20\d{2})-(\d{1,2})-(\d{1,2})\b"#)
    private static let numericRegex = try! NSRegularExpression(pattern: #"(?<![\d:/.$€£])(\d{1,2})([/.])(\d{1,2})(?:[/.](\d{4}|\d{2}))?(?![\d:/%]|\s*[ap]\.?m)"#, options: [.caseInsensitive])
    private static let monthDayRegex = try! NSRegularExpression(
        pattern: #"\b("# + monthAlternation + #")\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(20\d{2}))?"#, options: [.caseInsensitive])
    private static let dayMonthRegex = try! NSRegularExpression(
        pattern: #"\b(\d{1,2})(?:st|nd|rd|th)?\s+("# + monthAlternation + #")\.?\b(?:,?\s+(20\d{2}))?"#, options: [.caseInsensitive])
    private static let weekdayDayRegex = try! NSRegularExpression(
        pattern: #"\b(sun|mon|tue|tues|wed|weds|thu|thur|thurs|fri|sat)[a-z]*\.?,?\s+(\d{1,2})(?:st|nd|rd|th)?\b(?!\s*(?:[:/.]\d|[ap]\.?\s?m\b|(?:-|–|—|~|to)\s*\d))"#, options: [.caseInsensitive])
    private static let monthYearRegex = try! NSRegularExpression(pattern: #"\b("# + monthAlternation + #")\.?\s+(20\d{2})\b"#, options: [.caseInsensitive])

    private static func month(named word: String) -> Int? {
        let w = word.lowercased()
        return months.first { $0.0 == w }?.1
    }

    /// The month and year a page mentions, such as "December 2026" or "14 December 2026".
    static func monthAndYear(in text: String) -> (month: Int, year: Int)? {
        let ns = NSRange(text.startIndex..., in: text)
        for regex in [monthYearRegex, dayMonthRegex, monthDayRegex] {
            guard let m = regex.firstMatch(in: text, range: ns) else { continue }
            let groups = (1..<m.numberOfRanges).map { i -> String? in
                Range(m.range(at: i), in: text).map { String(text[$0]) }
            }
            let monthWord = groups.compactMap { $0 }.first { Self.month(named: $0) != nil }
            let year = groups.compactMap { $0 }.compactMap(Int.init).first { $0 >= 2000 }
            if let monthWord, let month = Self.month(named: monthWord), let year { return (month, year) }
        }
        return nil
    }

    /// The first date in the text.
    func date(in text: String) -> FoundDate? {
        let ns = NSRange(text.startIndex..., in: text)
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            let r = m.range(at: i)
            guard r.location != NSNotFound, let range = Range(r, in: text) else { return nil }
            return String(text[range])
        }
        func weekday(before range: Range<String.Index>) -> Int? {
            Self.weekday(endingAt: range.lowerBound, in: text) ?? Self.leadingWeekday(text)
        }

        if let m = Self.isoRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text),
           let y = Int(group(m, 1)!), let mo = Int(group(m, 2)!), let d = Int(group(m, 3)!) {
            return finish(year: y, month: mo, day: d, weekday: weekday(before: r), doubts: [], matched: r)
        }
        if let m = Self.monthDayRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text),
           let mo = Self.month(named: group(m, 1)!), let d = Int(group(m, 2)!) {
            return resolve(month: mo, day: d, year: group(m, 3).flatMap(Int.init), weekday: weekday(before: r), matched: r)
        }
        if let m = Self.dayMonthRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text),
           let d = Int(group(m, 1)!), let mo = Self.month(named: group(m, 2)!) {
            return resolve(month: mo, day: d, year: group(m, 3).flatMap(Int.init), weekday: weekday(before: r), matched: r)
        }
        if let m = Self.numericRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text),
           let a = Int(group(m, 1)!), let b = Int(group(m, 3)!), !(a == 24 && b == 7), group(m, 2) == "/" || dayFirst || group(m, 4) != nil {
            var year = group(m, 4).flatMap(Int.init)
            if let y = year, y < 100 { year = 2000 + y }
            var doubts: Set<ScheduleItem.Doubt> = []
            let (day, month): (Int, Int)
            if a > 12 && b <= 12 { (day, month) = (a, b) }
            else if b > 12 && a <= 12 { (day, month) = (b, a) }
            else if a <= 12 && b <= 12 {
                (day, month) = dayFirst ? (a, b) : (b, a)
                if a != b { doubts.insert(.ambiguousDate) }
            } else { return nil }
            guard var found = resolve(month: month, day: day, year: year, weekday: weekday(before: r), matched: r) else { return nil }
            found.doubts.formUnion(doubts)
            return found
        }
        if let m = Self.weekdayDayRegex.firstMatch(in: text, range: ns), let r = Range(m.range, in: text),
           let wd = Self.weekday(word: group(m, 1)!), let d = Int(group(m, 2)!), (1...31).contains(d) {
            if let month = contextMonth, let year = contextYear {
                return finish(year: year, month: month, day: d, weekday: wd, doubts: [], matched: r)
            }
            return guessMonth(day: d, weekday: wd, matched: r)
        }
        return nil
    }

    /// The weekday written right before a date ("due Friday, March 6").
    private static func weekday(endingAt index: String.Index, in text: String) -> Int? {
        let before = text[..<index].suffix(14)
        guard let word = before.split(whereSeparator: { !$0.isLetter }).last, before.distance(from: word.endIndex, to: before.endIndex) <= 3 else { return nil }
        return weekday(word: String(word))
    }

    /// A date with a month and day but maybe no year. The page's own year wins, then a weekday that
    /// fits. Otherwise it's this year, unless another year puts it much nearer today (a January date
    /// scanned in December). A year that isn't on the page is always marked.
    private func resolve(month: Int, day: Int, year: Int?, weekday: Int?, matched: Range<String.Index>) -> FoundDate? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        if let year { return finish(year: year, month: month, day: day, weekday: weekday, doubts: [], matched: matched) }
        if var y = contextYear ?? pageYear {
            // A December page can run into January, and the other way round.
            if let contextMonth {
                if contextMonth >= 11, month <= 2 { y += 1 } else if contextMonth <= 2, month >= 11 { y -= 1 }
            }
            return finish(year: y, month: month, day: day, weekday: weekday, doubts: [], matched: matched)
        }
        let thisYear = Self.calendar.component(.year, from: Self.startOfDay(today))
        var best: (Int, Int, Bool)?
        for y in [thisYear, thisYear + 1, thisYear - 1] {
            guard let key = Self.key(y, month, day), let d = Self.dayDate(key) else { continue }
            let distance = abs(Int(d.timeIntervalSince(Self.startOfDay(today)) / 86_400))
            if best == nil || distance < best!.1 { best = (y, distance, Self.calendar.component(.weekday, from: d) - 1 == weekday) }
        }
        guard let (y, _, fits) = best else { return nil }
        return finish(year: y, month: month, day: day, weekday: weekday,
                      doubts: fits ? [] : [y == thisYear ? .assumedYear : .guessedYear], matched: matched)
    }

    /// `Mon 14` with no month anywhere: the nearest month where the 14th is a Monday, flagged.
    private func guessMonth(day: Int, weekday: Int, matched: Range<String.Index>) -> FoundDate? {
        let start = Self.startOfDay(today)
        var best: (String, Int)?
        for offset in -3...9 {
            guard let m = Self.calendar.date(byAdding: .month, value: offset, to: start) else { continue }
            let c = Self.calendar.dateComponents([.year, .month], from: m)
            guard let key = Self.key(c.year!, c.month!, day), let d = Self.dayDate(key),
                  Self.calendar.component(.weekday, from: d) - 1 == weekday else { continue }
            let distance = abs(Int(d.timeIntervalSince(start) / 86_400))
            if best == nil || distance < best!.1 { best = (key, distance) }
        }
        guard let best else { return nil }
        return FoundDate(key: best.0, doubts: [.guessedMonth], matched: matched)
    }

    private func finish(year: Int, month: Int, day: Int, weekday: Int?, doubts: Set<ScheduleItem.Doubt>, matched: Range<String.Index>) -> FoundDate? {
        guard let key = Self.key(year, month, day), let d = Self.dayDate(key) else { return nil }
        var doubts = doubts
        if let weekday, Self.calendar.component(.weekday, from: d) - 1 != weekday { doubts.insert(.weekdayMismatch) }
        return FoundDate(key: key, doubts: doubts, matched: matched)
    }

    static func key(_ y: Int, _ m: Int, _ d: Int) -> String? {
        let key = String(format: "%04d-%02d-%02d", y, m, d)
        return ScanText.isRealDate(key) ? key : nil
    }

    static func dayDate(_ key: String) -> Date? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    static func adding(_ days: Int, to key: String) -> String {
        guard let date = dayDate(key), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        let c = calendar.dateComponents([.year, .month, .day], from: moved)
        return self.key(c.year!, c.month!, c.day!) ?? key
    }

    /// 0 = Sunday … 6 = Saturday.
    static func weekday(of key: String) -> Int { dayDate(key).map { calendar.component(.weekday, from: $0) - 1 } ?? 0 }

    var todayKey: String {
        let c = Self.calendar.dateComponents([.year, .month, .day], from: Self.startOfDay(today))
        return Self.key(c.year!, c.month!, c.day!) ?? ""
    }

    private static func startOfDay(_ date: Date) -> Date {
        // `today` is a local moment; take its local calendar day, then place it in the UTC calendar used here.
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return calendar.date(from: c) ?? date
    }
}
