import Foundation

// The quick answers on the review screen, and text the person typed or corrected. Plain values, so
// Tests/FreeTextTests.swift can check them.

nonisolated extension ScanDocument {
    /// What was read, as text a person can correct.
    var plainText: String {
        var out = lines.map(\.text)
        if out.isEmpty { out = tables.flatMap { $0.map { $0.map(\.text).filter { !$0.isEmpty }.joined(separator: " ") } } }
        if let title, !title.isEmpty, !out.contains(title) { out.insert(title, at: 0) }
        return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Text the person typed or corrected, read the same way as a picture's.
    init(typed text: String) {
        self.init(lines: text.prefix(ScanLimits.maxCharacters).split(whereSeparator: \.isNewline)
            .map { Line(text: ScanText.clean(String($0), limit: .max)) }.filter { !$0.text.isEmpty })
    }
}

nonisolated extension ScheduleItem {
    /// The day and time aren't in question. Select all leaves everything else for a closer look.
    var isSureOfTime: Bool { doubts.isSubset(of: [.assumedYear, .guessedTitle, .overnight, .severalDays]) }

    /// One thing settled. Any other doubt stays until it's answered too.
    func settled(_ doubt: Doubt) -> ScheduleItem {
        var item = self
        item.doubts.remove(doubt)
        return item
    }

    func lasting(minutes: Int) -> ScheduleItem {
        guard let start else { return self }
        var item = self
        item.end = (start + minutes) % (24 * 60)
        return item
    }

    /// The same weekday in the week that starts on `monday`.
    func moved(toWeekOf monday: String) -> ScheduleItem {
        guard let date else { return self }
        var item = self
        item.date = DateTimeReader.adding((DateTimeReader.weekday(of: date) + 6) % 7, to: monday)
        item.doubts.remove(.guessedWeek)
        return item
    }

    /// The Monday of the week a day falls in (weeks here run Monday to Sunday, like most rotas).
    static func monday(of day: String) -> String {
        DateTimeReader.adding(-((DateTimeReader.weekday(of: day) + 6) % 7), to: day)
    }
}
