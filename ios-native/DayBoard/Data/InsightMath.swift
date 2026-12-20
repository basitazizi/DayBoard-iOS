import Foundation

/// The numbers behind the Insights page, worked out on the phone from data the app already has.
/// Plain values in, plain values out, so it can be checked without a simulator (Tests/InsightTests.swift).
/// Nothing here guesses: each result is nil or empty when there isn't enough data to back it.
enum InsightMath {
    // MARK: Inputs

    /// A finished (or still open) piece of work.
    struct Work: Hashable {
        var createdDay: String?
        var finishedAt: Date?
        var dueDay: String?
        var estimated: Int?
        var actual: Int?
        var group: String
    }

    /// One focus session.
    struct Focus: Hashable {
        var start: Date
        var seconds: Int
        var group: String?
    }

    /// Open work still to do.
    struct Open: Hashable {
        var dueDay: String?
        var minutes: Int
        var group: String
    }

    // MARK: Days

    static var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    static func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(_ key: String) -> Date? {
        let parts = key.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func adding(_ days: Int, to key: String) -> String {
        guard let date = date(key), let moved = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return self.key(moved)
    }

    /// 0 = Sunday.
    static func weekday(_ key: String) -> Int { date(key).map { calendar.component(.weekday, from: $0) - 1 } ?? 0 }

    /// The last `length` days ending today, oldest first.
    static func days(_ length: Int, endingOn today: String) -> [String] {
        (0..<length).reversed().map { adding(-$0, to: today) }
    }

    /// The `length` days just before the current window.
    static func previousDays(_ length: Int, endingOn today: String) -> [String] {
        days(length, endingOn: adding(-length, to: today))
    }

    // MARK: Totals and changes

    static func focusMinutes(_ focus: [Focus], on days: [String]) -> Int {
        let set = Set(days)
        return focus.filter { set.contains(key($0.start)) }.reduce(0) { $0 + $1.seconds } / 60
    }

    static func finishedCount(_ work: [Work], on days: [String]) -> Int {
        let set = Set(days)
        return work.filter { $0.finishedAt.map { set.contains(key($0)) } ?? false }.count
    }

    /// Share of dated work finished on or before its due day, as a percent. Nil with fewer than 3.
    static func onTimeRate(_ work: [Work], on days: [String]) -> Int? {
        let set = Set(days)
        let dated = work.filter { item in item.dueDay != nil && item.finishedAt.map { set.contains(key($0)) } == true }
        guard dated.count >= 3 else { return nil }
        let onTime = dated.filter { key($0.finishedAt!) <= $0.dueDay! }.count
        return Int((Double(onTime) / Double(dated.count) * 100).rounded())
    }

    /// Per-day values for a small trend line.
    static func dailyFocus(_ focus: [Focus], days: [String]) -> [Int] {
        let byDay = Dictionary(grouping: focus, by: { key($0.start) }).mapValues { $0.reduce(0) { $0 + $1.seconds } / 60 }
        return days.map { byDay[$0] ?? 0 }
    }

    static func dailyFinished(_ work: [Work], days: [String]) -> [Int] {
        let byDay = Dictionary(grouping: work.compactMap(\.finishedAt), by: { key($0) }).mapValues(\.count)
        return days.map { byDay[$0] ?? 0 }
    }

    /// "▲ 3" style change, or nil when there's nothing to compare with.
    static func change(_ now: Int, _ before: Int) -> Int? {
        now == 0 && before == 0 ? nil : now - before
    }

    // MARK: Keeping up (added vs finished)

    struct FlowPoint: Hashable {
        var start: String
        var added: Int
        var finished: Int
    }

    /// Added and finished work per day (7-day range) or per week (longer ranges).
    static func flow(_ work: [Work], days: [String]) -> [FlowPoint] {
        let size = days.count <= 7 ? 1 : 7
        let buckets = stride(from: 0, to: days.count, by: size).map { Array(days[$0..<min($0 + size, days.count)]) }
        return buckets.map { bucket in
            let set = Set(bucket)
            return FlowPoint(start: bucket[0],
                             added: work.filter { $0.createdDay.map { set.contains(String($0.prefix(10))) } ?? false }.count,
                             finished: work.filter { $0.finishedAt.map { set.contains(key($0)) } ?? false }.count)
        }
    }

    /// Positive when more was added than finished (the list is growing). Nil with too little activity.
    static func backlogGrowth(_ points: [FlowPoint]) -> Int? {
        let added = points.reduce(0) { $0 + $1.added }, finished = points.reduce(0) { $0 + $1.finished }
        guard added + finished >= 6 else { return nil }
        return added - finished
    }

    // MARK: Golden hours

    enum Part: Int, CaseIterable, Hashable {
        case morning, afternoon, evening, night
        var label: String { ["Morning", "Afternoon", "Evening", "Night"][rawValue] }
        var short: String { ["Morn", "Aft", "Eve", "Night"][rawValue] }
        init(hour: Int) {
            switch hour {
            case 5..<12: self = .morning
            case 12..<17: self = .afternoon
            case 17..<22: self = .evening
            default: self = .night
            }
        }
    }

    struct Cell: Hashable {
        var weekday: Int
        var part: Part
        var score: Int
    }

    /// When work actually happens: focus minutes plus 15 minutes for each item finished, by weekday and
    /// part of day. Empty when there's almost nothing to go on.
    static func goldenHours(_ focus: [Focus], _ work: [Work], days: [String]) -> [Cell] {
        let set = Set(days)
        var grid = [Int: Int]()
        func add(_ date: Date, _ amount: Int) {
            guard set.contains(key(date)) else { return }
            let weekday = calendar.component(.weekday, from: date) - 1
            let part = Part(hour: calendar.component(.hour, from: date))
            grid[weekday * 10 + part.rawValue, default: 0] += amount
        }
        for session in focus { add(session.start, session.seconds / 60) }
        for item in work { if let done = item.finishedAt { add(done, 15) } }
        guard grid.values.reduce(0, +) >= 60 else { return [] }
        return (0..<7).flatMap { day in Part.allCases.map { Cell(weekday: day, part: $0, score: grid[day * 10 + $0.rawValue] ?? 0) } }
    }

    /// The single best slot, if it clearly stands out (at least a fifth of everything).
    static func bestSlot(_ cells: [Cell]) -> Cell? {
        let total = cells.reduce(0) { $0 + $1.score }
        guard total > 0, let best = cells.max(by: { $0.score < $1.score }), Double(best.score) / Double(total) >= 0.2 else { return nil }
        return best
    }

    /// The part of day that holds most of the work, when it holds at least 40%.
    static func bestPart(_ cells: [Cell]) -> (Part, Int)? {
        let total = cells.reduce(0) { $0 + $1.score }
        guard total > 0 else { return nil }
        let parts = Dictionary(grouping: cells, by: \.part).mapValues { $0.reduce(0) { $0 + $1.score } }
        guard let best = parts.max(by: { $0.value < $1.value }) else { return nil }
        let share = Int((Double(best.value) / Double(total) * 100).rounded())
        return share >= 40 ? (best.key, share) : nil
    }

    // MARK: Best weekday for finishing

    /// The weekday you finish the most on, when it's clearly ahead (≥ 1.5× the average day, ≥ 8 finishes).
    static func bestWeekday(_ work: [Work], days: [String]) -> (weekday: Int, count: Int)? {
        let set = Set(days)
        let finishes = work.compactMap(\.finishedAt).filter { set.contains(key($0)) }
        guard finishes.count >= 8 else { return nil }
        let counts = Dictionary(grouping: finishes, by: { calendar.component(.weekday, from: $0) - 1 }).mapValues(\.count)
        guard let best = counts.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }) else { return nil }
        let average = Double(finishes.count) / 7
        return Double(best.value) >= average * 1.5 ? (best.key, best.value) : nil
    }

    // MARK: Next 14 days

    struct LoadDay: Hashable {
        var day: String
        var group: String
        var minutes: Int
    }

    /// Open work by due day and group for the coming days. Items with no estimate count as 30 minutes.
    static func forecast(_ open: [Open], today: String, length: Int = 14) -> [LoadDay] {
        let window = (0..<length).map { adding($0, to: today) }
        let set = Set(window)
        var totals = [String: [String: Int]]()
        for item in open {
            guard let due = item.dueDay, set.contains(due) else { continue }
            totals[due, default: [:]][item.group, default: 0] += item.minutes > 0 ? item.minutes : 30
        }
        return window.flatMap { day in (totals[day] ?? [:]).sorted { $0.key < $1.key }.map { LoadDay(day: day, group: $0.key, minutes: $0.value) } }
    }

    /// Days with at least 4 hours due and well above the window's average busy day.
    static func heavyDays(_ load: [LoadDay]) -> [String] {
        let perDay = Dictionary(grouping: load, by: \.day).mapValues { $0.reduce(0) { $0 + $1.minutes } }
        guard !perDay.isEmpty else { return [] }
        let average = Double(perDay.values.reduce(0, +)) / Double(perDay.count)
        return perDay.filter { $0.value >= 240 && Double($0.value) >= average * 1.3 }.keys.sorted()
    }

    // MARK: Where the time went

    struct Slice: Hashable {
        var group: String
        var minutes: Int
    }

    /// Focus minutes by group: the top five, the rest as "Other".
    static func split(_ focus: [Focus], days: [String]) -> [Slice] {
        let set = Set(days)
        let totals = Dictionary(grouping: focus.filter { set.contains(key($0.start)) }, by: { $0.group ?? "Not linked" })
            .mapValues { $0.reduce(0) { $0 + $1.seconds } / 60 }
            .filter { $0.value > 0 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        guard !totals.isEmpty else { return [] }
        var slices = totals.prefix(5).map { Slice(group: $0.key, minutes: $0.value) }
        let rest = totals.dropFirst(5).reduce(0) { $0 + $1.value }
        if rest > 0 { slices.append(Slice(group: "Other", minutes: rest)) }
        return slices
    }

    // MARK: Estimates

    struct EstimatePoint: Hashable {
        var estimated: Int
        var actual: Int
    }

    static func estimatePoints(_ work: [Work]) -> [EstimatePoint] {
        work.compactMap { item in
            guard item.finishedAt != nil, let e = item.estimated, let a = item.actual, e > 0, a > 0 else { return nil }
            return EstimatePoint(estimated: e, actual: a)
        }
    }

    /// The typical actual ÷ estimate (the median, so one odd task doesn't swing it). Needs 3 or more.
    static func estimateRatio(_ points: [EstimatePoint]) -> Double? {
        guard points.count >= 3 else { return nil }
        let ratios = points.map { Double($0.actual) / Double($0.estimated) }.sorted()
        let mid = ratios.count / 2
        let median = ratios.count.isMultiple(of: 2) ? (ratios[mid - 1] + ratios[mid]) / 2 : ratios[mid]
        return (median * 10).rounded() / 10
    }

    // MARK: Last-minute finishing

    /// Share of dated work finished on the due day or later, as a percent. Needs 5 or more.
    static func lastMinuteShare(_ work: [Work], days: [String]) -> Int? {
        let set = Set(days)
        let dated = work.filter { item in item.dueDay != nil && item.finishedAt.map { set.contains(key($0)) } == true }
        guard dated.count >= 5 else { return nil }
        let late = dated.filter { key($0.finishedAt!) >= $0.dueDay! }.count
        return Int((Double(late) / Double(dated.count) * 100).rounded())
    }

    // MARK: One-line summary

    struct Summary: Hashable {
        var finished: Int
        var finishedBefore: Int
        var focus: Int
        var focusBefore: Int
        var habitRate: Int?
        var overdue: Int
        var weakest: String?
    }

    /// A short sentence built only from the numbers given.
    static func headline(_ s: Summary, rangeName: String) -> String {
        var parts: [String] = []
        if s.finished > 0 { parts.append("\(s.finished) item\(s.finished == 1 ? "" : "s") done") }
        if s.focus > 0 {
            if s.focusBefore >= 30, s.focus != s.focusBefore {
                let pct = Int((Double(s.focus - s.focusBefore) / Double(s.focusBefore) * 100).rounded())
                if abs(pct) >= 10 { parts.append("focus \(pct > 0 ? "up" : "down") \(abs(pct))%") }
                else { parts.append("\(durationText(s.focus)) of focus") }
            } else {
                parts.append("\(durationText(s.focus)) of focus")
            }
        }
        if let rate = s.habitRate { parts.append("habits at \(rate)%") }
        guard !parts.isEmpty else {
            return s.overdue > 0 ? "Quiet \(rangeName) so far, with \(s.overdue) overdue item\(s.overdue == 1 ? "" : "s") waiting." : "Quiet \(rangeName) so far. Finish something or start a focus session and it shows up here."
        }
        let mood: String
        // Only call it good or slower when there's enough going on for the difference to mean something.
        let better = (s.finished > s.finishedBefore && s.finished >= 3) || (s.focus > s.focusBefore && s.focus >= 30)
        let worse = s.finished < s.finishedBefore && s.focus < s.focusBefore && s.finishedBefore + s.focusBefore / 30 >= 3
        mood = better && !worse ? "Good \(rangeName)" : worse ? "Slower \(rangeName)" : "So far this \(rangeName)"
        var line = "\(mood): " + parts.joined(separator: ", ") + "."
        if let weakest = s.weakest { line += " \(weakest) needs attention." }
        else if s.overdue > 0 { line += " \(s.overdue) overdue." }
        return line
    }

    static func durationText(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }
}
