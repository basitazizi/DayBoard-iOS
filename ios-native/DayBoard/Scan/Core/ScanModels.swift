import Foundation

// Smart Scan's plain data. Nothing here knows about Vision, SwiftUI or Supabase, so the parser can be
// checked with the command-line tests (Tests/run.sh). Recognised text is untrusted: it is only ever
// shown as plain text and saved as ordinary schedule fields after the person approves it.

/// What the recognizer read from one image.
nonisolated struct ScanDocument: Equatable {
    struct Cell: Equatable {
        var text: String
        var confidence: Float = 1
    }
    /// Text lines in reading order, from the parts of the page that aren't tables (and as a fallback, all of it).
    struct Line: Equatable {
        var text: String
        var confidence: Float = 1
        /// How tall the text is, as a share of the picture. The biggest line on a flyer is its title. 0 = unknown.
        var height: Double = 0
    }

    var title: String?
    /// Each table is a grid of rows. A cell that spans several columns appears once, in its first column.
    var tables: [[[Cell]]] = []
    var lines: [Line] = []

    /// All recognised characters, for the size limit.
    var characterCount: Int {
        (title?.count ?? 0) + lines.reduce(0) { $0 + $1.text.count }
            + tables.reduce(0) { $0 + $1.reduce(0) { $0 + $1.reduce(0) { $0 + $1.text.count } } }
    }
}

/// One thing Smart Scan found, as the person reviews and edits it.
nonisolated struct ScheduleItem: Identifiable, Equatable, Hashable, Codable {
    enum Kind: String, Hashable, Codable { case event, classItem, assignment, exam }

    /// Things the parser wasn't sure about. Any of these keeps the item unselected until the person checks it.
    enum Doubt: String, Hashable, CaseIterable, Codable {
        case guessedYear, guessedMonth, ambiguousDate, weekdayMismatch, ambiguousTime
        case endFromNextRow, overnight, lowConfidence, guessedTitle, dateFromPosition
        /// Read from words like "tomorrow" or "next Friday", counted from today.
        case relativeDate
        /// Only a weekday is shown ("Monday 9–5"), so the week is a guess.
        case guessedWeek
        /// Repeats: how often or from when needs checking.
        case recurrence
        /// Runs over several days (`endDate`).
        case severalDays
        /// No year shown and this year fits. Shown to the person, but it doesn't hold the item back.
        case assumedYear

        var needsCheck: Bool { self != .assumedYear }
    }

    /// The id the saved row gets. Made once, so a retry can never save the same item twice.
    var id = UUID()
    var kind: Kind
    var title: String
    /// `yyyy-MM-dd`, for one-off events.
    var date: String?
    /// 0 = Sunday … 6 = Saturday, for classes.
    /// On an event, the weekdays it repeats on every week.
    var weekdays: [Int] = []
    /// `yyyy-MM-dd`, the last day of something that runs over several days.
    var endDate: String?
    /// Takes the whole day, so it needs no times.
    var allDay = false
    /// Minutes after midnight.
    var start: Int?
    var end: Int?
    var location = ""
    var courseCode = ""
    /// The course as the page names it ("Computer Organization", or a heading the item sits under).
    var courseLabel = ""
    /// The existing DayBoard course this item belongs to, once matched or picked.
    var courseID: String?
    /// For assignments: homework, quiz, lab, project, paper, midterm, final or other (the app's own list).
    var assignmentType = "homework"
    var category: String
    /// The person a rota row belongs to ("Alex P."), so only your own shifts get picked.
    var group: String?
    var doubts: Set<Doubt> = []

    /// Assignments and exams have one time (when it's due or starts), not a range.
    var isDeadline: Bool { kind == .assignment || kind == .exam }

    var overnight: Bool {
        guard !isDeadline, let start, let end else { return false }
        return end <= start
    }

    /// How long it lasts, with overnight items ending the next day.
    var minutes: Int? {
        guard let start, let end else { return nil }
        return end > start ? end - start : end + 24 * 60 - start
    }
}

/// Something that has to be fixed before an item can be added.
nonisolated enum ScanProblem: Hashable {
    case missingTitle, titleTooLong, missingDate, missingDays, missingStart, missingEnd, badDuration, badDate

    var message: String {
        switch self {
        case .missingTitle: "Add a title"
        case .titleTooLong: "The title is too long"
        case .missingDate: "Date not found"
        case .missingDays: "Days not found"
        case .missingStart: "Start time not found"
        case .missingEnd: "End time not found"
        case .badDuration: "Check the times: this would last over 24 hours or under 5 minutes"
        case .badDate: "This date doesn't exist"
        }
    }
}

nonisolated enum ScanLimits {
    static let maxFileBytes = 10 * 1024 * 1024
    static let maxPixels = 20_000_000
    static let maxSide = 2560
    static let maxCharacters = 10_000
    static let maxItemsPerImport = 50
    static let maxTitle = 200
    static let maxLocation = 200
    /// Vision's document reader scores even crisp text 0.3–0.8, so only scores below this mean "hard to read".
    static let lowConfidence: Float = 0.3
}

nonisolated extension ScheduleItem {
    /// What still has to be fixed. Empty means the item can be added.
    var problems: [ScanProblem] {
        var found: [ScanProblem] = []
        let cleanTitle = ScanText.clean(title, limit: .max)
        if cleanTitle.isEmpty { found.append(.missingTitle) }
        if cleanTitle.count > ScanLimits.maxTitle { found.append(.titleTooLong) }
        switch kind {
        case .event, .assignment, .exam:
            if let date { if !ScanText.isRealDate(date) { found.append(.badDate) } } else { found.append(.missingDate) }
        case .classItem:
            if weekdays.isEmpty { found.append(.missingDays) }
        }
        // An assignment or exam can be date-only; events and classes need both times.
        guard !isDeadline, !allDay else { return found }
        if start == nil { found.append(.missingStart) }
        if end == nil { found.append(.missingEnd) }
        if let minutes, minutes < 5 || minutes > 24 * 60 { found.append(.badDuration) }
        return found
    }

    var isComplete: Bool { problems.isEmpty }
    /// Ticked when the review opens: complete and nothing the parser was unsure about.
    var selectedByDefault: Bool { isComplete && !doubts.contains(where: \.needsCheck) && group == nil }
}

/// Cleaning recognised text before it's shown or saved.
nonisolated enum ScanText {
    /// Trims, folds runs of spaces, removes control and invisible characters, and caps the length.
    static func clean(_ text: String, limit: Int) -> String {
        let allowed = text.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .privateUse, .surrogate, .unassigned: return scalar == "\n"
            default: return true
            }
        }
        let flat = String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return limit == .max ? flat : String(flat.prefix(limit))
    }

    static func isRealDate(_ key: String) -> Bool {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return false }
        var components = DateComponents()
        components.year = parts[0]; components.month = parts[1]; components.day = parts[2]
        let calendar = Calendar(identifier: .gregorian)
        guard (2000...2100).contains(parts[0]), let date = calendar.date(from: components) else { return false }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == parts[0] && back.month == parts[1] && back.day == parts[2]
    }
}
