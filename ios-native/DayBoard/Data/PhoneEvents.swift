import Foundation

// Events from the calendars on this iPhone (iCloud, Google, Outlook…), as plain values. DayBoard only
// looks at them: they are never changed, saved to the account, uploaded or logged. The rules here
// have no EventKit in them, so they are checked in Tests/CalendarTests.swift.

nonisolated struct PhoneCalendarInfo: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// Where it comes from, such as "iCloud" or "Gmail".
    let account: String
    let color: String
    /// Birthdays and subscribed calendars (holidays) start unticked.
    let suggested: Bool
}

nonisolated struct PhoneEvent: Hashable, Sendable {
    /// Made from Apple's id, with nothing in it that can clash with DayBoard's own ids.
    let id: String
    let title: String
    let start: Date
    let end: Date
    let allDay: Bool
    let calendarID: String
    let calendarName: String
    let color: String
    var location = ""
    var notes = ""
    /// False for events marked "Free" in the calendar, which don't take up time.
    var busy = true
}

/// The part of an event that falls on one day.
nonisolated struct PhonePiece: Hashable, Sendable {
    let event: PhoneEvent
    let day: String
    /// Minutes after midnight. Nil when it takes the whole day.
    let start: Int?
    let end: Int?
    var allDay: Bool { start == nil }
}

nonisolated enum PhoneEvents {
    static let dayMinutes = 24 * 60

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Splits an event into days in the phone's own time zone: a night shift shows on both days, and a
    /// week away on all of them.
    static func pieces(of event: PhoneEvent, calendar: Calendar = .current) -> [PhonePiece] {
        func minute(_ date: Date) -> Int {
            let c = calendar.dateComponents([.hour, .minute], from: date)
            return (c.hour ?? 0) * 60 + (c.minute ?? 0)
        }
        let first = calendar.startOfDay(for: event.start)
        // Ending exactly at midnight belongs to the day before.
        let last = calendar.startOfDay(for: event.end > event.start ? event.end.addingTimeInterval(-1) : event.start)
        var out: [PhonePiece] = []
        var day = first
        while day <= last, out.count < 400 {
            let key = key(day, calendar)
            if event.allDay {
                out.append(PhonePiece(event: event, day: key, start: nil, end: nil))
            } else {
                let from = day == first ? minute(event.start) : 0
                let endsHere = day == last && event.end > event.start && calendar.startOfDay(for: event.end) == day
                // When the clocks go back, an event can end at an "earlier" time than it starts.
                let to = event.end <= event.start ? from : max(from, endsHere ? minute(event.end) : dayMinutes)
                out.append(from == 0 && to == dayMinutes ? PhonePiece(event: event, day: key, start: nil, end: nil)
                                                         : PhonePiece(event: event, day: key, start: from, end: to > from ? to : nil))
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return out
    }

    // MARK: The same thing twice

    /// "Lab 3 report [CS 210]" → "lab 3 report". Canvas calendar feeds add the course in brackets.
    static func plain(_ title: String) -> String {
        title.replacingOccurrences(of: #"\s*[\[(][^\])]*[\])]\s*$"#, with: "", options: .regularExpression)
            .lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    struct Known: Hashable {
        var title: String
        var start: Int?
        var due: Int?
    }

    /// True only when DayBoard already shows this very thing on that day: the same name, and the same
    /// time (or neither has one). A different time or a longer name is shown as its own event.
    static func isDuplicate(_ piece: PhonePiece, of known: [Known]) -> Bool {
        let name = plain(piece.event.title)
        guard !name.isEmpty else { return false }
        return known.contains { item in
            guard plain(item.title) == name else { return false }
            guard let start = piece.start else { return item.start == nil }
            return start == item.start || start == item.due
        }
    }

    // MARK: Clashes

    struct Slot: Hashable {
        var id: String
        var title: String
        var start: Int
        var end: Int
        var phone: Bool
    }

    /// For each thing that overlaps an earlier one, what it runs into and for how long. Only pairs with
    /// at least one iPhone calendar event in them.
    static func clashes(_ slots: [Slot]) -> [String: (title: String, minutes: Int)] {
        let sorted = slots.filter { $0.end > $0.start }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
        var out: [String: (title: String, minutes: Int)] = [:]
        for (i, slot) in sorted.enumerated() {
            let worst = sorted[..<i].filter { $0.phone || slot.phone }
                .map { ($0.title, min($0.end, slot.end) - slot.start) }
                .filter { $0.1 > 0 }.max { $0.1 < $1.1 }
            if let worst { out[slot.id] = (worst.0, worst.1) }
        }
        return out
    }
}
