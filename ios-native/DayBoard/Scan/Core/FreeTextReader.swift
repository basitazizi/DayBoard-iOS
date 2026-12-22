import Foundation

/// Finds schedule items in ordinary writing: emails, messages, flyers, notices and plain lists. It
/// looks for each date or weekday, then reads the words around it for the title, time and place.
/// Nothing is made up: a missing time stays missing, and anything worked out is marked as a doubt.
nonisolated extension ScheduleParser {
    // MARK: Cleaning up what the reader saw

    /// Fixes letters read in place of digits, only where a digit is the only thing that makes sense:
    /// "1O:30 AM", "l2 PM", "Room 2O4".
    static func repair(_ text: String) -> String {
        var out = text
        // Cyrillic letters that look the same ("10 АМ") come back when several languages are on.
        for (pattern, with) in [(#"(?<=\d)(\s?)[АA][МM]\b"#, "$1AM"), (#"(?<=\d)(\s?)[РP][МM]\b"#, "$1PM"),
                                (#"(?<=\d)[Oo](?=\d|:|\s?[AaPp]\.?[Mm]\b)"#, "0"), (#"(?<=:\d)[Oo]\b"#, "0"), (#"(?<=:)[Oo](?=\d\b)"#, "0"),
                                (#"(?<![\p{L}\d])[lI|]{2}(?=:\d\d)"#, "11"), (#"(?<![\p{L}\d])[lI|](?=\d?:\d\d)"#, "1"), (#"(?<![\p{L}\d])[lI|](?=\d\s?[AaPp]\.?[Mm]\b)"#, "1"), (#"(?<=\s[IV])[/|](?=\s|$)"#, "")] {
            out = out.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return out
    }

    static func repaired(_ doc: ScanDocument) -> ScanDocument {
        var doc = doc
        doc.title = doc.title.map(repair)
        for i in doc.lines.indices { doc.lines[i].text = repair(doc.lines[i].text) }
        for t in doc.tables.indices { for r in doc.tables[t].indices { for c in doc.tables[t][r].indices {
            doc.tables[t][r][c].text = repair(doc.tables[t][r][c].text)
        } } }
        return doc
    }

    /// The year on the page when there is exactly one, near today ("Spring 2027"). A copyright line doesn't count.
    static func onlyYear(in text: String, near today: String) -> Int? {
        let pattern = try! NSRegularExpression(pattern: #"(?<![\d/#.-])(?<!©\s)(?<!copyright\s)(20\d{2})(?![\d])"#, options: [.caseInsensitive])
        let years = Set(pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Int(text[Range($0.range(at: 1), in: text)!]) })
        guard years.count == 1, let year = years.first, let now = Int(today.prefix(4)), abs(year - now) <= 1 else { return nil }
        return year
    }

    private static let weekPrefix = try! NSRegularExpression(pattern: #"\bweek\s*(?:of|commencing|beginning|starting|:)"#, options: [.caseInsensitive])

    /// "Week of December 14" gives a day in that week.
    static func weekHeading(_ text: String, reader: DateTimeReader) -> String? {
        has(weekPrefix, text) ? reader.date(in: text)?.key : nil
    }

    // MARK: Weekdays

    private static let dayName = #"(?:sun|mon|tues?|wed(?:nes)?|thu(?:rs?)?|fri|sat(?:ur)?)(?:day)?"#
    private static let dayGroup = try! NSRegularExpression(
        pattern: #"\b(?:(every\s+other|every|each|next|this|coming)\s+)?("# + dayName + #"(?:s)?\.?(?:\s*(?:,|&|/|\+|-|–|—|\band\b|\bto\b|\bthrough\b|\bthru\b|,\s*and\b)\s*"# + dayName + #"s?\.?)*)(?![\p{L}'’])"#,
        options: [.caseInsensitive])
    private static let dayCode = try! NSRegularExpression(pattern: #"(?<![\p{L}\d])(M-F|(?=[MTWRFSu]{2,})(?:M)?(?:Tu|T(?!h))?(?:W)?(?:Th|TH|R)?(?:F)?)(?![\p{L}\d])"#)
    private static let everyDay = try! NSRegularExpression(pattern: #"\b(every\s*day|daily|(?:every\s+)?weekdays?)\b"#, options: [.caseInsensitive])

    /// The weekdays a short text names: "Mon, Wed", "Tuesday & Thursday", "Mon–Fri", "MWF", "TTh".
    static func weekdays(in text: String) -> [Int] {
        let ns = NSRange(text.startIndex..., in: text)
        if let m = everyDay.firstMatch(in: text, range: ns), let r = Range(m.range, in: text) {
            return text[r].lowercased().contains("weekday") ? [1, 2, 3, 4, 5] : Array(0...6)
        }
        if let m = dayGroup.firstMatch(in: text, range: ns), let r = Range(m.range(at: 2), in: text) { return days(inGroup: String(text[r])) }
        if let m = dayCode.firstMatch(in: text, range: ns), let r = Range(m.range, in: text) { return days(inCode: String(text[r])) }
        return []
    }

    private static func days(inGroup text: String) -> [Int] {
        var out: [Int] = []
        var spans = false
        for word in text.lowercased().replacingOccurrences(of: #"\s*[-–—]\s*"#, with: " to ", options: .regularExpression).split(whereSeparator: { !$0.isLetter }).map(String.init) {
            if ["to", "through", "thru"].contains(word) { spans = true; continue }
            guard let day = DateTimeReader.weekday(word: word) ?? DateTimeReader.weekday(word: String(word.dropLast(word.hasSuffix("s") ? 1 : 0))) else { continue }
            if spans, var next = out.last {
                while next != day { next = (next + 1) % 7; out.append(next) }
            } else { out.append(day) }
            spans = false
        }
        return Array(Set(out)).sorted()
    }

    private static func days(inCode code: String) -> [Int] {
        if code == "M-F" { return [1, 2, 3, 4, 5] }
        var out: [Int] = []
        var rest = Substring(code)
        for (letters, day) in [("M", 1), ("Tu", 2), ("T", 2), ("W", 3), ("Th", 4), ("TH", 4), ("R", 4), ("F", 5)] where rest.hasPrefix(letters) {
            if letters == "T", rest.hasPrefix("Th") || rest.hasPrefix("TH") { continue }
            out.append(day)
            rest = rest.dropFirst(letters.count)
        }
        return rest.isEmpty ? out : []
    }

    // MARK: When something happens

    struct Anchor {
        enum Kind {
            case date(DateTimeReader.FoundDate)
            case weekdays([Int], repeats: Bool, unsure: Bool)
        }
        var range: Range<String.Index>
        var kind: Kind
        /// The last day of "December 23–January 5".
        var through: String?
        var isDate: Bool { if case .date = kind { true } else { false } }
    }

    private static let relativeDay = try! NSRegularExpression(pattern: #"\b(today|tonight|tomorrow|tmrw)\b"#, options: [.caseInsensitive])
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    private static let rangeDash = #"^\s*(?:-|–|—|~|to|through|thru|until)\s*"#
    private static let endDay = try! NSRegularExpression(pattern: rangeDash + #"(\d{1,2})(?:st|nd|rd|th)?(?=\s*(?:$|[,.;)]|20\d\d))(?!\s*[:.]\d)(?:,?\s*(20\d\d))?"#, options: [.caseInsensitive])
    private static let spaceDash = try! NSRegularExpression(pattern: rangeDash + #"(?:\#(dayName)\.?,?\s*)?$"#, options: [.caseInsensitive])
    private static let unsureRepeat = try! NSRegularExpression(pattern: #"\b(biweekly|bi-weekly|fortnightly|monthly|every\s+other|first|second|third|last)\b"#, options: [.caseInsensitive])
    private static let weekly = try! NSRegularExpression(pattern: #"\b(weekly|every\s+week)\b"#, options: [.caseInsensitive])

    private static func hasTime(_ text: String, _ reader: DateTimeReader) -> Bool {
        reader.timeRange(in: text) != nil || reader.singleTime(in: text) != nil
    }

    /// Every date and weekday in a line, in order.
    static func anchors(in text: String, reader: DateTimeReader) -> [Anchor] {
        // Found dates are blanked out character by character so positions stay the same.
        var masked = Array(text)
        func at(_ r: Range<String.Index>, in s: String) -> Range<Int> { s.distance(from: s.startIndex, to: r.lowerBound)..<s.distance(from: s.startIndex, to: r.upperBound) }
        func back(_ r: Range<Int>) -> Range<String.Index> { text.index(text.startIndex, offsetBy: r.lowerBound)..<text.index(text.startIndex, offsetBy: r.upperBound) }
        func blank(_ r: Range<Int>) { for i in r where i < masked.count { masked[i] = "\u{1}" } }

        var dates: [(Range<Int>, DateTimeReader.FoundDate, String?)] = []
        while dates.count < 40, let found = reader.date(in: String(masked)) {
            let r = at(found.matched, in: String(masked))
            dates.append((r, found, nil))
            blank(r)
        }
        dates.sort { $0.0.lowerBound < $1.0.lowerBound }
        // "December 23–January 5" and "March 3-7" are one thing over several days.
        var i = 0
        while i < dates.count {
            let end = dates[i].0.upperBound
            if i + 1 < dates.count {
                let gap = String(Array(text)[end..<max(end, dates[i + 1].0.lowerBound)])
                if has(spaceDash, gap), !gap.trimmingCharacters(in: .whitespaces).isEmpty {
                    var last = dates[i + 1].1.key
                    // "Dec 23 – Jan 5": the end can't come before the start.
                    if last < dates[i].1.key, let year = Int(last.prefix(4)) { last = "\(year + 1)" + last.dropFirst(4) }
                    let doubts = dates[i].1.doubts.union(dates[i + 1].1.doubts)
                    dates[i].1.doubts = doubts
                    dates[i].0 = dates[i].0.lowerBound..<dates[i + 1].0.upperBound
                    dates[i].2 = last
                    dates.remove(at: i + 1)
                }
            }
            if dates[i].2 == nil, end <= text.count {
                let rest = String(Array(text)[end...])
                if let m = endDay.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), let r = Range(m.range, in: rest),
                   let day = Int(rest[Range(m.range(at: 1), in: rest)!]), let first = Int(dates[i].1.key.suffix(2)), day > first,
                   let last = DateTimeReader.key(Int(dates[i].1.key.prefix(4))!, Int(dates[i].1.key.dropFirst(5).prefix(2))!, day) {
                    dates[i].0 = dates[i].0.lowerBound..<(end + rest.distance(from: rest.startIndex, to: r.upperBound))
                    dates[i].2 = last
                    blank(dates[i].0)
                }
            }
            i += 1
        }
        var out = dates.map { Anchor(range: back($0.0), kind: .date($0.1), through: $0.2) }

        let left = String(masked)
        let ns = NSRange(left.startIndex..., in: left)
        let timed = hasTime(left, reader)
        let short = left.split(separator: " ").count <= 4
        let due = has(dueWords, text)

        if out.isEmpty, timed || short || due, let m = relativeDay.firstMatch(in: left, range: ns), let r = Range(m.range, in: left) {
            let key = DateTimeReader.adding(["tomorrow", "tmrw"].contains(left[r].lowercased()) ? 1 : 0, to: reader.todayKey)
            out.append(Anchor(range: back(at(r, in: left)), kind: .date(.init(key: key, doubts: [.relativeDate], matched: r))))
            return out
        }

        for m in dayGroup.matches(in: left, range: ns) {
            guard let r = Range(m.range, in: left), let g = Range(m.range(at: 2), in: left) else { continue }
            let where_ = at(r, in: left)
            // The weekday that belongs to a date next to it ("Mon, Dec 21", "Dec 21 (Monday)") isn't a second one.
            if dates.contains(where: { ($0.0.lowerBound - where_.upperBound) >= 0 && ($0.0.lowerBound - where_.upperBound) <= 6
                || (where_.lowerBound - $0.0.upperBound) >= 0 && (where_.lowerBound - $0.0.upperBound) <= 3 }) { continue }
            let days = days(inGroup: String(left[g]))
            guard !days.isEmpty else { continue }
            let word = Range(m.range(at: 1), in: left).map { left[$0].lowercased() } ?? ""
            let plural = left[g].lowercased().range(of: #"days\b"#, options: .regularExpression) != nil
            let repeats = word.hasPrefix("every") || word == "each" || plural || has(weekly, text)
            let alone = left.filter(\.isLetter).count == left[r].filter(\.isLetter).count
            // "Sunday brunch menu" names a day without saying when.
            guard timed || repeats || !word.isEmpty || alone || due else { continue }
            if ["next", "this", "coming"].contains(word), days.count == 1 {
                let today = reader.todayKey
                var ahead = (days[0] - DateTimeReader.weekday(of: today) + 7) % 7
                // "Next Friday" is the Friday of next week, "this Friday" the one coming up.
                if word == "next" { ahead = (days[0] + 6) % 7 + 7 - (DateTimeReader.weekday(of: today) + 6) % 7 }
                out.append(Anchor(range: back(where_), kind: .date(.init(key: DateTimeReader.adding(ahead, to: today), doubts: [.relativeDate], matched: r))))
            } else {
                out.append(Anchor(range: back(where_), kind: .weekdays(days, repeats: repeats, unsure: word.contains("other") || repeats && has(unsureRepeat, text))))
            }
        }
        if out.isEmpty, let m = everyDay.firstMatch(in: left, range: ns), timed, let r = Range(m.range, in: left) {
            out.append(Anchor(range: back(at(r, in: left)), kind: .weekdays(weekdays(in: String(left[r])), repeats: true, unsure: false)))
        }
        if out.isEmpty, timed, let m = dayCode.firstMatch(in: left, range: ns), let r = Range(m.range, in: left) {
            let days = days(inCode: String(left[r]))
            if !days.isEmpty { out.append(Anchor(range: back(at(r, in: left)), kind: .weekdays(days, repeats: true, unsure: false))) }
        }
        // Dates written in a way the rules above don't know (other languages): Apple's own detector. Always checked by the person.
        if out.isEmpty, let detector {
            for m in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let r = Range(m.range, in: text), let date = m.date else { continue }
                var words = String(text[r])
                if let t = reader.timeRange(in: words) { words.removeSubrange(t.matched) } else if let t = reader.singleTime(in: words) { words.removeSubrange(t.matched) }
                // A month name and a day, not just a time or a lone word.
                guard words.contains(where: \.isNumber), words.filter(\.isLetter).count >= 3,
                      let day = words.range(of: #"\d{1,2}(?:\D*\p{L}{3,}|(?=\D*$))"#, options: .regularExpression) else { continue }
                let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
                guard let key = DateTimeReader.key(c.year!, c.month!, c.day!), let number = Int(words[day].prefix(while: \.isNumber)), number == c.day else { continue }
                var end = r.upperBound
                if let t = reader.timeRange(in: String(text[r]))?.matched ?? reader.singleTime(in: String(text[r]))?.matched {
                    end = text.index(r.lowerBound, offsetBy: String(text[r]).distance(from: String(text[r]).startIndex, to: t.lowerBound))
                }
                guard end > r.lowerBound else { continue }
                out.append(Anchor(range: r.lowerBound..<end, kind: .date(.init(key: key, doubts: [.ambiguousDate], matched: r))))
                break
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    // MARK: Lines into phrases

    private static let endsOpen = try! NSRegularExpression(pattern: #"(?:\b(?:on|at|in|by|from|the|of|for|and|to|with|is|a|your)|,)\s*$"#, options: [.caseInsensitive])
    private static let abbreviations: Set<String> = ["dr", "mr", "mrs", "ms", "prof", "st", "ave", "rd", "blvd", "rm", "bldg", "no", "vs", "dept", "jan", "feb", "mar", "apr", "jun",
                                                     "jul", "aug", "sep", "sept", "oct", "nov", "dec", "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat", "sun", "approx", "ext"]

    /// Puts back together a sentence that wrapped onto the next line.
    static func joinWrapped(_ lines: [ScanDocument.Line]) -> [ScanDocument.Line] {
        var out: [ScanDocument.Line] = []
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            if let last = out.last, let first = text.first, last.text.split(separator: " ").count >= 4,
               !".!?:;".contains(last.text.trimmingCharacters(in: .whitespaces).last ?? "."), first.isLetter || first.isNumber, first.isLowercase || has(endsOpen, last.text) {
                out[out.count - 1].text += " " + text
                out[out.count - 1].confidence = min(last.confidence, line.confidence)
            } else { out.append(line) }
        }
        return out
    }

    private static func sentences(_ text: String) -> [String] {
        let stop = try! NSRegularExpression(pattern: #"[.!?;]\s+(?=[\p{Lu}\d•])"#)
        var out: [String] = []
        var from = text.startIndex
        for m in stop.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let r = Range(m.range, in: text) else { continue }
            let word = text[from..<r.lowerBound].split(whereSeparator: { !$0.isLetter && !$0.isNumber }).last.map { $0.lowercased() } ?? ""
            if text[r].hasPrefix("."), abbreviations.contains(word) || (word.count <= 1 && !word.contains(where: \.isNumber)) { continue }
            out.append(String(text[from..<text.index(after: r.lowerBound)]))
            from = r.upperBound
        }
        out.append(String(text[from...]))
        return out.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private static let separator = try! NSRegularExpression(pattern: #"[,;|•·]|\band\b"#, options: [.caseInsensitive])

    /// One phrase for each thing: "Proposal due January 20. Final talk February 15" is two.
    static func phrases(_ text: String, reader: DateTimeReader) -> [String] {
        sentences(text).flatMap { sentence -> [String] in
            let found = anchors(in: sentence, reader: reader)
            guard found.count > 1 else { return [sentence] }
            var lead = String(sentence[..<found[0].range.lowerBound])
            if let t = reader.timeRange(in: lead) { lead.removeSubrange(t.matched) }
            let titleFirst = tidy(lead, first: true).filter(\.isLetter).count >= 3
            guard titleFirst else {
                let cuts = found.dropFirst().map(\.range.lowerBound)
                return zip([sentence.startIndex] + cuts, cuts + [sentence.endIndex]).map { String(sentence[$0..<$1]) }
            }
            var out: [String] = []
            var from = sentence.startIndex
            var carried = ""
            for (a, b) in zip(found, found.dropFirst()) {
                let gap = String(sentence[a.range.upperBound..<b.range.lowerBound])
                var skip = gap.startIndex
                if let t = reader.timeRange(in: gap)?.matched ?? reader.singleTime(in: gap)?.matched { skip = t.upperBound }
                let words = tidy(separator.stringByReplacingMatches(in: String(gap[skip...]), range: NSRange(gap[skip...].startIndex..., in: String(gap[skip...])), withTemplate: " "), first: false)
                let tail = String(gap[skip...])
                var cut = sentence.index(a.range.upperBound, offsetBy: gap.distance(from: gap.startIndex, to: skip))
                if let m = separator.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)), let r = Range(m.range, in: tail) {
                    cut = sentence.index(cut, offsetBy: tail.distance(from: tail.startIndex, to: r.upperBound))
                }
                out.append(carried + sentence[from..<cut])
                // "Quiz on Jan 12, Jan 19": the second date has the same title.
                if words.filter(\.isLetter).count < 2 { if carried.isEmpty { carried = lead + " " } } else { carried = "" }
                from = cut
            }
            out.append(carried + sentence[from...])
            return out
        }
    }

    // MARK: Titles and places

    private static let opening = try! NSRegularExpression(
        pattern: #"^\s*(?:(?:hi|hello|hey|dear)\b[^,!]{0,30}[,!]\s*|(?:and|also|then|yes|ok(?:ay)?|sure)\b[!,.]?\s+|(?:this\s+is\s+)?(?:a\s+)?(?:friendly\s+)?(?:quick\s+)?reminder\b\s*(?:that|about|of|for|to)?\s*[:,-]?\s*|(?:please\s+)?(?:note|remember)\s+(?:that\s+)?|don['’]?t\s+forget\s*(?:that|about|to)?\s*|(?:please\s+)?join\s+us\s+(?:for|at)\s+(?:our\s+|the\s+|an?\s+)?|you(?:['’]re|\s+are)\s+(?:invited\s+to|scheduled\s+for)\s+(?:our\s+|the\s+|an?\s+)?|you\s+have\s+an?\s+|we\s+have\s+an?\s+|there\s+(?:is|will\s+be)\s+an?\s+|(?:your|our)\s+(?:next\s+|upcoming\s+)?|when\s*:|date\s*:|time\s*:|what\s*:|event\s*:)"#,
        options: [.caseInsensitive])
    private static let closing = try! NSRegularExpression(
        pattern: #"(?:\s+(?:at|on|by|from|in|for|the|is|are|was|has\s+been|and|of|to|will\s+be|will\s+take\s+place|takes?\s+place|held|scheduled|confirmed|booked|starts?|starting|begins?|every|each|this|next|between|meets|(?:is\s+)?again)|\s*[:,;.·•|@(–—-]+)\s*$"#,
        options: [.caseInsensitive])
    private static let linkStart = try! NSRegularExpression(pattern: #"^(?:\s*(?:at|on|by|from|for|and|of|to|until|is|are)\b|[\s:,;.·•|)–—-]+)"#, options: [.caseInsensitive])

    /// Takes the joining words off the ends: "Your appointment with Dr. Lee is confirmed for" → "Appointment with Dr. Lee".
    static func tidy(_ text: String, first: Bool) -> String {
        var out = ScanText.clean(text, limit: 300).trimmingCharacters(in: CharacterSet(charactersIn: " :,;.·•|–—-)("))
        for _ in 0..<8 {
            let before = out
            for regex in first ? [opening, closing] : [linkStart, closing] {
                out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
            }
            out = out.trimmingCharacters(in: CharacterSet(charactersIn: " :,;·•|–—-"))
            if out == before { break }
        }
        if ["the", "a", "an", "on", "at", "in", "by", "is", "and", "from", "to", "for", "am", "pm"].contains(out.lowercased()) { return "" }
        // Only words that were cut off the front leave a small first letter behind.
        if first, let c = out.first, c.isLowercase { out = c.uppercased() + out.dropFirst() }
        return out
    }

    private static let venue = try! NSRegularExpression(
        pattern: #"\b(room|rm\.?|hall|building|bldg|library|union|cent(?:er|re)|auditorium|gym(?:nasium)?|theat(?:er|re)|stadium|arena|church|park|café|cafe|coffee|office|clinic|hospital|suite|campus|lounge|plaza|field|studio|online|zoom|microsoft\s+teams|google\s+meet|hotel|museum|school|house|floor|restaurant)\b"#,
        options: [.caseInsensitive])
    private static let street = try! NSRegularExpression(
        pattern: #"^\s*\d{1,5}\s+(?:\p{L}[\p{L}.'’-]*\s+){1,4}(?:st|street|ave|avenue|rd|road|blvd|boulevard|dr|drive|ln|lane|way|ct|court|pl|place|pkwy|hwy)\b"#, options: [.caseInsensitive])
    private static let roomCode = try! NSRegularExpression(pattern: #"^\s*[A-Z]{1,5}\.?\s?-?\d{1,4}[A-Z]?\s*$"#)
    private static let placePhrase = try! NSRegularExpression(pattern: #"(?:^|\s)(in|at|@)\s+((?:the\s+)?[^@]{2,80})$"#, options: [.caseInsensitive])

    static func isPlace(_ text: String) -> Bool {
        let words = text.split(separator: " ").count
        guard words <= 9, !isExam(text), !has(dueWords, text) else { return false }
        return has(venue, text) || has(street, text)
    }

    /// Splits "Chess club at the Student Union" into the title and the place.
    private static func splitPlace(_ text: String) -> (title: String, place: String) {
        let ns = NSRange(text.startIndex..., in: text)
        if let m = placePhrase.firstMatch(in: text, range: ns), let whole = Range(m.range, in: text), let word = Range(m.range(at: 1), in: text), let r = Range(m.range(at: 2), in: text) {
            let place = tidy(String(text[r]), first: false)
            if text[word] == "@" || isPlace(place) || has(roomCode, place) {
                return (String(text[..<whole.lowerBound]), place.replacingOccurrences(of: #"^the\s+"#, with: "", options: [.regularExpression, .caseInsensitive]))
            }
        }
        if let comma = text.lastIndex(of: ","), isPlace(String(text[text.index(after: comma)...])) {
            return (String(text[..<comma]), tidy(String(text[text.index(after: comma)...]), first: false))
        }
        return (text, "")
    }

    // MARK: Reading the page

    private static let stamp = try! NSRegularExpression(
        pattern: #"^\s*(?:posted|updated|last\s+(?:updated|modified)|printed|issued|published|revised|sent|received|order(?:ed)?|order\s+date|invoice|expires|dob|date\s+of\s+birth|copyright|©|from|on\b.*\bwrote)\b"#, options: [.caseInsensitive])
    /// "Date: Mon, Dec 21, 2026 at 9:04 AM" at the top of an email is when it was sent.
    private static let mailHeader = try! NSRegularExpression(pattern: #"^\s*(?:from|to|cc|subject|sent)\s*:"#, options: [.caseInsensitive])
    private static let classWord = try! NSRegularExpression(pattern: #"\b(lecture|class|seminar|recitation|tutorial|discussion|section|lab)\b"#, options: [.caseInsensitive])

    fileprivate struct Draft {
        var kind: Anchor.Kind
        var through: String?
        var range: DateTimeReader.TimeRange?
        var single: (minutes: Int, ambiguous: Bool)?
        /// The words in the same phrase as the date, and the lines under it.
        var own: [String] = []
        var under: [String] = []
        var place = ""
        var raw = ""
        var skip = false, closed = false, lowConfidence = false
        var heading: Heading?
        var above: [ScanDocument.Line] = []
        var hasTime: Bool { range != nil || single != nil }
    }

    func parseText(_ input: [ScanDocument.Line], title: String?, reader: DateTimeReader) -> [ScheduleItem] {
        let isMail = input.filter { Self.has(Self.mailHeader, $0.text) }.count >= 2
        var drafts: [Draft] = []
        var heading: Heading?
        /// Lines since the last date, for pages that put the title above the date.
        var above: [ScanDocument.Line] = []
        let titleKey = MatchText.normalize(title ?? "")

        for line in Self.joinWrapped(input) {
            if Self.weekHeading(line.text, reader: reader) != nil || Self.isMonthHeading(line.text) { continue }
            if isMail, Self.has(Self.mailHeader, line.text) || line.text.range(of: #"^\s*date\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            for phrase in Self.phrases(line.text, reader: reader) {
                let anchor = Self.anchors(in: phrase, reader: reader).first
                if anchor == nil, let h = Self.heading(phrase, reader: reader) {
                    // A course heading: the items under it belong to that course.
                    heading = h
                    if !drafts.isEmpty { drafts[drafts.count - 1].closed = true }
                    above = []
                    continue
                }
                if anchor != nil, Self.has(Self.stamp, phrase), !Self.has(Self.dueWords, phrase) { continue }
                var text = phrase
                if let anchor {
                    text.replaceSubrange(anchor.range, with: "\u{1}")
                    text = Self.weekdayWord.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
                    // "Monday" on one line and "December 21" on the next are the same day.
                    if anchor.isDate, let last = drafts.last, !last.isDated, !last.hasTime, last.own.isEmpty, last.under.isEmpty {
                        drafts[drafts.count - 1].kind = anchor.kind
                        drafts[drafts.count - 1].through = anchor.through
                    } else {
                        drafts.append(Draft(kind: anchor.kind, through: anchor.through, heading: heading, above: above))
                        above = []
                    }
                }
                guard !drafts.isEmpty, !drafts[drafts.count - 1].closed else { above.append(.init(text: phrase, confidence: line.confidence, height: line.height)); continue }
                let time = reader.timeRange(in: text)
                // A second time range under the same day is another thing on that day.
                if anchor == nil, time != nil, let last = drafts.last, last.range != nil {
                    drafts.append(Draft(kind: last.kind, through: last.through, heading: last.heading))
                }
                let i = drafts.count - 1
                drafts[i].raw += " " + phrase
                if line.confidence < ScanLimits.lowConfidence { drafts[i].lowConfidence = true }
                if let time, drafts[i].range == nil {
                    drafts[i].range = time.range
                    drafts[i].single = nil
                    text.replaceSubrange(time.matched, with: "\u{1}")
                } else if !drafts[i].hasTime, let one = reader.singleTime(in: text) {
                    drafts[i].single = Self.settle((one.minutes, one.ambiguous), by: phrase)
                    text.replaceSubrange(one.matched, with: "\u{1}")
                }
                let bare = ScanText.clean(text.replacingOccurrences(of: "\u{1}", with: " "), limit: 300)
                    .trimmingCharacters(in: CharacterSet(charactersIn: ":,·•-–à@ "))
                if Self.skipWords.contains(bare.lowercased()) { drafts[i].skip = true; continue }
                if let m = Self.locationPrefix.firstMatch(in: bare, range: NSRange(bare.startIndex..., in: bare)), let r = Range(m.range, in: bare) {
                    drafts[i].place = String(bare[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                    continue
                }
                for (n, piece) in text.split(separator: "\u{1}").enumerated() {
                    var (words, place) = Self.splitPlace(String(piece).trimmingCharacters(in: CharacterSet(charactersIn: " .")))
                    let lead = n == 0 && !text.hasPrefix("\u{1}")
                    words = Self.tidy(words, first: lead || anchor == nil)
                    if !place.isEmpty, drafts[i].place.isEmpty { drafts[i].place = place } else if !place.isEmpty { words += " " + place }
                    // One or two stray characters aren't a title.
                    guard words.filter({ $0.isLetter || $0.isNumber }).count >= 2, words.contains(where: \.isLetter) else { place = ""; continue }
                    if anchor != nil || time != nil { drafts[i].own.append(words) } else { drafts[i].under.append(words) }
                    if anchor == nil { above.append(.init(text: words, confidence: line.confidence, height: line.height)) }
                }
            }
        }

        placeTitlesAbove(&drafts, titleKey: titleKey)
        return finish(drafts, title: title, reader: reader)
    }

    /// "9 tonight" is the evening and "8 in the morning" isn't, whatever the page leaves out.
    private static func settle(_ time: (minutes: Int, ambiguous: Bool), by text: String) -> (minutes: Int, ambiguous: Bool) {
        guard time.ambiguous else { return time }
        func says(_ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }
        if says(#"\b(tonight|evening|afternoon)\b"#) { return (time.minutes < 12 * 60 ? time.minutes + 12 * 60 : time.minutes, false) }
        if says(#"\bmorning\b"#) { return (time.minutes % (12 * 60), false) }
        return time
    }

    static func isMonthHeading(_ text: String) -> Bool {
        text.range(of: #"^\s*(?:january|february|march|april|may|june|july|august|september|october|november|december)\s+20\d\d\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Flyers and some lists put the title above the date. When the dates have no words of their own and
    /// there is writing above the first, each date takes the lines above it.
    private func placeTitlesAbove(_ drafts: inout [Draft], titleKey: String) {
        guard let first = drafts.first else { return }
        let untitled = drafts.filter { $0.own.isEmpty }.count
        let onlyOne = drafts.count == 1
        let above = first.above.filter { onlyOne || MatchText.normalize($0.text) != titleKey }
        guard untitled * 2 > drafts.count, !above.isEmpty, onlyOne || drafts.last!.under.allSatisfy(Self.isPlace) else { return }
        for i in drafts.indices where drafts[i].own.isEmpty {
            let lines = i == 0 ? above : drafts[i].above
            let usable = lines.filter { Self.documentTitle($0.text) != nil && !Self.isPlace($0.text) }
            guard !usable.isEmpty else { continue }
            let tallest = usable.map(\.height).max() ?? 0
            if tallest > 0 {
                // The biggest writing, over two lines when both are that size.
                let start = usable.firstIndex { $0.height >= tallest * 0.7 }!
                drafts[i].own = [Self.tidy(usable[start...].prefix { $0.height >= tallest * 0.7 }.prefix(3).map(\.text).joined(separator: " "), first: true)]
            } else {
                drafts[i].own = [Self.tidy((onlyOne ? usable.first! : usable.last!).text, first: true)]
            }
            if drafts[i].place.isEmpty, let place = lines.first(where: { Self.isPlace($0.text) }) { drafts[i].place = place.text }
            // On a page of several, the lines after a date belong to the next one. Only its place stays.
            if !onlyOne { drafts[i].under = drafts[i].under.first.map { Self.isPlace($0) ? [$0] : [] } ?? [] }
        }
    }

    // MARK: Drafts into items

    private func finish(_ drafts: [Draft], title: String?, reader: DateTimeReader) -> [ScheduleItem] {
        var items: [ScheduleItem] = []
        var undated: [UUID: Int] = [:]
        // A heading that is itself about a day or time is one of the items, not the page's name.
        let pageTitle = title.map { Self.anchors(in: $0, reader: reader).isEmpty && !Self.hasTime($0, reader) } == true ? Self.documentTitle(title) : nil
        // Several long untitled blocks on named days are shifts.
        let shifts = drafts.filter { d in d.own.isEmpty && d.under.isEmpty && d.range.map { ($0.end - $0.start + 1440) % 1440 >= 180 } == true }.count >= 2

        func add(_ item: ScheduleItem, _ draft: Draft, weekday: Int? = nil) {
            var item = item
            if draft.range?.ambiguous == true || draft.single?.ambiguous == true { item.doubts.insert(.ambiguousTime) }
            if item.overnight { item.doubts.insert(.overnight) }
            if draft.lowConfidence { item.doubts.insert(.lowConfidence) }
            if let last = draft.through, item.kind == .event { item.endDate = last; item.doubts.insert(.severalDays); if !draft.hasTime { item.allDay = true } }
            // The same entry written twice (two languages, a summary line) is one item.
            if items.contains(where: { $0.kind == item.kind && $0.date == item.date && $0.weekdays == item.weekdays && $0.start == item.start && $0.end == item.end && undated[$0.id] == weekday
                && (item.kind == .event && item.start != nil || MatchText.normalize($0.title) == MatchText.normalize(item.title)) }) { return }
            if let weekday { undated[item.id] = weekday }
            items.append(item)
        }

        for draft in drafts where !draft.skip {
            var under = draft.under
            var place = draft.place
            var own = draft.own
            // "February 12 · 9 AM · Student Union": a place among the words is the place, if a title is left.
            // Under a course heading, "Mon/Wed 10:00 / Hall B" needs no title of its own.
            let named = draft.heading != nil && !draft.isDated
            if place.isEmpty, own.count + under.count > 1 || named {
                if let i = own.lastIndex(where: Self.isPlace), i > 0 || !under.isEmpty || named { place = own.remove(at: i) }
                else if let i = under.firstIndex(where: Self.isPlace), i > 0 || !own.isEmpty || named { place = under.remove(at: i) }
            }
            var name = own.first.map { Self.stripLabel($0) } ?? under.first.map { Self.stripLabel($0) } ?? ""
            let fromPage = name.isEmpty
            if name.isEmpty { name = pageTitle ?? "" }
            place = String(place.prefix(ScanLimits.maxLocation))
            // What kind of thing it is comes from its own words, not from the rest of the page.
            let words = own.isEmpty ? (fromPage ? "" : name) : own.joined(separator: " ") + " " + (Self.has(Self.dueLabel, draft.raw) ? "due" : "")
            let start = draft.range?.start ?? draft.single?.minutes
            let code = Self.code(in: name) ?? (name.isEmpty || fromPage ? draft.heading?.code.nonBlank : nil)

            switch draft.kind {
            case let .weekdays(days, repeats, unsure):
                let isClass = code != nil && !Self.isExam(words) && !Self.has(Self.dueLabel, draft.raw) || repeats && Self.has(Self.classWord, name)
                if isClass, draft.hasTime {
                    var parts = Self.classParts(fromPage ? draft.heading?.label ?? name : name)
                    if parts.title == parts.code, let label = draft.heading?.label, draft.heading?.code == parts.code { parts = Self.classParts(label) }
                    add(ScheduleItem(kind: .classItem, title: parts.title.trimmingCharacters(in: CharacterSet(charactersIn: ":-–— ")), weekdays: days, start: start, end: draft.range?.end,
                                     location: place.isEmpty ? parts.room : place, courseCode: parts.code, category: "school"), draft)
                    continue
                }
                let kind = Self.kind(for: words, timed: draft.range != nil)
                if kind != .event {
                    for day in days {
                        var item = Self.deadline(kind, text: name, date: nil, time: start, heading: draft.heading)
                        item.location = place
                        add(item, draft, weekday: day)
                    }
                    continue
                }
                guard draft.hasTime else { continue }
                var item = ScheduleItem(kind: .event, title: String(name.prefix(ScanLimits.maxTitle)), start: start, end: draft.range?.end, location: place,
                                        category: Self.category(for: [title ?? "", name].joined(separator: " "), fallback: "other"))
                if fromPage, !name.isEmpty { item.doubts.insert(.guessedTitle) }
                if name.isEmpty || fromPage && shifts, shifts { item.title = name.isEmpty ? "Work shift" : name; item.category = "work"; item.doubts.insert(.guessedTitle) }
                if repeats {
                    item.weekdays = days
                    item.doubts.insert(.recurrence)
                    item.date = (0..<7).map { DateTimeReader.adding($0, to: reader.weekOf ?? reader.todayKey) }.first { days.contains(DateTimeReader.weekday(of: $0)) }
                    if unsure { item.weekdays = [] }
                    add(item, draft)
                } else {
                    for day in days { var one = item; one.id = UUID(); add(one, draft, weekday: day) }
                }

            case let .date(found):
                var item: ScheduleItem
                switch Self.kind(for: words, timed: draft.range != nil) {
                case .event:
                    // A date alone isn't something to add. One with its own words is, once it has a time.
                    guard draft.hasTime || draft.through != nil && !name.isEmpty || !own.isEmpty && name.filter(\.isLetter).count >= 4 else { continue }
                    item = ScheduleItem(kind: .event, title: String(name.prefix(ScanLimits.maxTitle)), date: found.key, start: start, end: draft.range?.end, location: place,
                                        category: Self.category(for: ([title ?? ""] + own + under).joined(separator: " "), fallback: "other"))
                    if fromPage, !name.isEmpty { item.doubts.insert(.guessedTitle) }
                    if let code { item.courseCode = code }
                case let kind:
                    item = Self.deadline(kind, text: name, date: found.key, time: start, heading: draft.heading)
                    item.location = place
                }
                item.doubts.formUnion(found.doubts)
                add(item, draft)
            }
        }
        Self.fillWeeks(&items, weekdays: undated, reader: reader)
        return items
    }

    /// Gives weekday-only items a date. The page's own week is used when it names one. Otherwise it's this
    /// week, or next week once every day has passed, and the person is asked to check.
    static func fillWeeks(_ items: inout [ScheduleItem], weekdays: [UUID: Int], reader: DateTimeReader) {
        guard !weekdays.isEmpty else { return }
        let anchor = reader.weekOf ?? reader.todayKey
        var monday = DateTimeReader.adding(-((DateTimeReader.weekday(of: anchor) + 6) % 7), to: anchor)
        // A week named by its Sunday starts there ("Week of December 13").
        if reader.weekOf != nil, DateTimeReader.weekday(of: anchor) == 0 { monday = DateTimeReader.adding(1, to: anchor) }
        func date(_ day: Int) -> String {
            let sundayFirst = reader.weekOf != nil && DateTimeReader.weekday(of: anchor) == 0
            return DateTimeReader.adding(day == 0 ? (sundayFirst ? -1 : 6) : day - 1, to: monday)
        }
        if reader.weekOf == nil, weekdays.values.allSatisfy({ date($0) < reader.todayKey }) { monday = DateTimeReader.adding(7, to: monday) }
        for i in items.indices {
            guard let day = weekdays[items[i].id] else { continue }
            items[i].date = date(day)
            if reader.weekOf == nil { items[i].doubts.insert(.guessedWeek) }
        }
    }
}

private nonisolated extension ScheduleParser.Draft {
    var isDated: Bool { if case .date = kind { true } else { false } }
}

private nonisolated extension String {
    var nonBlank: String? { isEmpty ? nil : self }
}
