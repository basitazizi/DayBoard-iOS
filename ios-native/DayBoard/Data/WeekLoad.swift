import Foundation

// How full each day of the week is, and when one day is much busier than the rest, a task that
// could move to a lighter day. Plain values only (no DataStore), so it can be tested on its own.

nonisolated enum WeekLoad {
    /// A task that could move to another day without missing anything.
    struct Movable: Hashable, Sendable {
        var id: String
        var title: String
        var minutes: Int
    }

    struct Day: Hashable, Sendable {
        /// "yyyy-MM-dd".
        var key: String
        /// Time taken by classes and events plus the work still to do.
        var minutes: Int
        var count: Int
        var hasExam: Bool
        var movable: [Movable] = []
    }

    struct Suggestion: Hashable, Sendable {
        var task: Movable
        var from: String
        var to: String

        /// Remembered when you tap Keep it, so the same tip doesn't come back.
        var key: String { "\(task.id)|\(from)" }
    }

    /// A day needs this much before it counts as packed.
    static let packed = 4 * 60

    /// The busiest day from today on, if one stands out.
    static func busiest(_ days: [Day], today: String) -> Day? {
        let ahead = days.filter { $0.key >= today }
        guard let top = ahead.max(by: { ($0.minutes, $1.key) < ($1.minutes, $0.key) }), top.minutes > 0 else { return nil }
        return top
    }

    /// Suggests moving one task off a packed day to the lightest day left this week, but only when
    /// the move makes the week more even and the packed day stays the busier of the two.
    static func suggestion(_ days: [Day], today: String, skipping skipped: Set<String> = []) -> Suggestion? {
        let ahead = days.filter { $0.key >= today }
        guard ahead.count >= 2, let top = busiest(days, today: today), top.minutes >= packed else { return nil }
        let others = ahead.filter { $0.key != top.key }
        let average = Double(ahead.reduce(0) { $0 + $1.minutes }) / Double(ahead.count)
        guard Double(top.minutes) >= average * 1.4 else { return nil }
        // Lightest first; on a tie, the sooner day.
        guard let light = others.min(by: { ($0.minutes, $0.key) < ($1.minutes, $1.key) }) else { return nil }

        // The biggest task that still leaves the light day lighter than the packed one.
        let fits = top.movable
            .filter { $0.minutes > 0 && !skipped.contains("\($0.id)|\(top.key)") }
            .filter { light.minutes + $0.minutes <= top.minutes - $0.minutes }
            .sorted { ($0.minutes, $1.title) > ($1.minutes, $0.title) }
        guard let task = fits.first else { return nil }
        return Suggestion(task: task, from: top.key, to: light.key)
    }

    /// Bar heights from 0 to 1, against the busiest day of the week (or a 4-hour day if all are light).
    static func heights(_ days: [Day]) -> [Double] {
        let top = max(days.map(\.minutes).max() ?? 0, packed)
        return days.map { min(1, Double($0.minutes) / Double(top)) }
    }
}
