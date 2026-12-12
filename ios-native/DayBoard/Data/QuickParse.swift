import Foundation

/// Reads a line typed in Add anything, like "Study for CS 210 midterm tomorrow 7pm for 2 hours",
/// and works out the day, the time, how long it takes and which class it's for.
/// The words for the day and time are taken out of the title; the class code stays in it.
struct QuickParse: Equatable {
    var title: String
    var date: Date?
    var hasTime = false
    var minutes: Int?
    var courseCode: String?
    var looksLikeEvent = false

    /// Something worth showing under the text field.
    var found: Bool { date != nil || minutes != nil || courseCode != nil }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    private static let eventWords = ["class", "lecture", "lab", "meeting", "appointment", "dentist", "doctor", "dinner", "lunch",
                                     "breakfast", "party", "game", "practice", "gym", "workout", "interview", "call", "session",
                                     "exam", "midterm", "final", "quiz", "concert", "movie", "shift", "study", "office hours"]
    private static let taskWords = ["due", "submit", "turn in", "finish", "hand in", "send", "email", "buy", "pay"]

    static func parse(_ text: String, courses: [CourseItem], now: Date = .now) -> QuickParse {
        var working = text
        var result = QuickParse(title: text)

        // "for 2 hours", "for 45 min", "for 1.5h"
        if let match = firstMatch(#"\bfor\s+(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m)\b"#, in: working) {
            let amount = Double(match.groups[0]) ?? 0
            let unit = match.groups[1].lowercased()
            let minutes = unit.hasPrefix("h") ? Int(amount * 60) : Int(amount)
            if minutes > 0, minutes <= 24 * 60 {
                result.minutes = minutes
                working = working.replacingCharacters(in: match.range, with: " ")
            }
        }

        // Dates and times: "tomorrow 7pm", "Friday at 3", "Dec 15", "next Monday 9:30am", "7-9pm"
        let range = NSRange(working.startIndex..., in: working)
        if let match = detector?.firstMatch(in: working, options: [], range: range), let date = match.date,
           let swiftRange = Range(match.range, in: working) {
            let phrase = String(working[swiftRange])
            let hasTime = phrase.range(of: #"\d\s*(am|pm|a\.m\.|p\.m\.)|\d:\d\d|\bnoon\b|\bmidnight\b|\bat\s+\d|\d\s*-\s*\d"#,
                                       options: [.regularExpression, .caseInsensitive]) != nil
            let calendar = Calendar.current
            if calendar.startOfDay(for: date) >= calendar.startOfDay(for: now) {
                result.date = hasTime ? date : calendar.startOfDay(for: date)
                result.hasTime = hasTime
                if result.minutes == nil, match.duration > 0 { result.minutes = Int(match.duration / 60) }
                working = working.replacingCharacters(in: swiftRange, with: " ")
            }
        }

        // A class code that's one of theirs: "cs210" finds "CS 210".
        let squashed = text.lowercased().filter { $0.isLetter || $0.isNumber }
        if let course = courses.first(where: { course in
            let code = course.code.lowercased().filter { $0.isLetter || $0.isNumber }
            return code.count >= 3 && squashed.contains(code)
        }) {
            result.courseCode = course.code
        }

        result.title = clean(working)
        let lower = text.lowercased()
        let saysTask = taskWords.contains { lower.contains($0) }
        let saysEvent = eventWords.contains { lower.range(of: "\\b\($0)\\b", options: .regularExpression) != nil }
        result.looksLikeEvent = result.hasTime && !saysTask && (saysEvent || result.minutes != nil)
        return result
    }

    /// Takes out the little words left hanging once the date is gone ("… at", "on …") and extra spaces.
    private static func clean(_ text: String) -> String {
        var value = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let dangling = #"(?i)\s+(at|on|by|from|this|next|due)$"#
        while let range = value.range(of: dangling, options: .regularExpression) {
            value.removeSubrange(range)
            value = value.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        return value
    }

    private static func firstMatch(_ pattern: String, in text: String) -> (range: Range<String.Index>, groups: [String])? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        let groups = (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        return (range, groups)
    }
}
