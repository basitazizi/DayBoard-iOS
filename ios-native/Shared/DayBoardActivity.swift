import ActivityKit
import AppIntents
import Foundation

// Compiled into both the app and the widget extension: what the Live Activity shows,
// and its two buttons.

nonisolated struct DayBoardActivity: ActivityAttributes {
    /// One thing on the Lock Screen: a focus round, a class, an event, or work that's due.
    struct Item: Codable, Hashable, Sendable {
        /// Says which item a button press is about.
        var id: String
        var title: String
        /// Class, room or place.
        var detail: String
        /// "Class", "Event", "Focus"…
        var label: String
        var icon: String
        /// "2 PM – 3:15 PM", already in the person's clock style.
        var time: String
        var start: Date
        /// When it finishes. Nil for deadlines and things with no end time.
        var end: Date?
        var isDeadline = false
        /// Set while a focus session is paused: the seconds left.
        var pausedSeconds: Int?
        /// The item's colour in light and dark mode, as hex.
        var tintLight: String
        var tintDark: String
    }

    struct ContentState: Codable, Hashable, Sendable {
        var item: Item
        /// True once the item has started.
        var started: Bool
        /// What comes after it, shown when it's over even if DayBoard isn't running.
        var next: Item?

        /// When the picture changes by itself: at the start, then at the end.
        var changesAt: Date? {
            if item.pausedSeconds != nil { return nil }
            return started ? item.end : item.start
        }

        /// What to show now. iOS redraws once when `changesAt` passes (`isStale`), so this moves one step on.
        func current(isStale: Bool) -> Shown {
            guard isStale else { return Shown(item: item, phase: started ? .running : .upcoming, next: next) }
            if !started, item.end != nil { return Shown(item: item, phase: .running, next: next) }
            if started, let next { return Shown(item: next, phase: .upcoming, next: nil) }
            return Shown(item: item, phase: .over, next: next)
        }
    }

    struct Shown {
        enum Phase { case upcoming, running, over }
        let item: Item
        let phase: Phase
        let next: Item?
    }
}

/// The app sets these when it launches. iOS runs the buttons in the app, not in the widget.
enum LiveActivityActions {
    static var perform: ((_ itemID: String, _ done: Bool) async -> Void)?
}

struct LiveActivityDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Done"
    static let isDiscoverable = false
    @Parameter(title: "Item") var itemID: String

    init() {}
    init(itemID: String) { self.itemID = itemID }

    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityActions.perform?(itemID, true)
        return .result()
    }
}

struct LiveActivitySkipIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip"
    static let isDiscoverable = false
    @Parameter(title: "Item") var itemID: String

    init() {}
    init(itemID: String) { self.itemID = itemID }

    @MainActor func perform() async throws -> some IntentResult {
        await LiveActivityActions.perform?(itemID, false)
        return .result()
    }
}
