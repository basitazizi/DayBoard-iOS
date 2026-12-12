import Observation

/// Moves between tabs and opens tools from anywhere (for example "Start focus" on Today).
@Observable
final class Router {
    /// `add` is the round + beside the tabs: it opens Add anything and never becomes the current tab.
    enum AppTab: Hashable { case today, calendar, tasks, more, add }
    enum Tool: String, Hashable, CaseIterable, Identifiable {
        case school = "School", focus = "Focus", habits = "Habits", insights = "Insights"
        case notes = "Notes", assistant = "Assistant", settings = "Settings", canvas = "Canvas"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .school: "graduationcap"
            case .focus: "timer"
            case .habits: "target"
            case .insights: "chart.bar.xaxis"
            case .notes: "doc.text"
            case .assistant: "sparkles"
            case .settings: "gearshape"
            case .canvas: "link"
            }
        }
    }

    var tab: AppTab = .today
    /// The Add anything sheet.
    var showAdd = false
    /// The tool stack inside More.
    var morePath: [Tool] = []
    /// A question to put to the assistant when it opens.
    var assistantQuestion: String?
    /// Send notes along with that question (Summarize / Quiz me).
    var assistantIncludesNotes = false
    /// A task to focus on when Focus opens.
    var focusTaskID: String?
    /// Which settings tab to open.
    var settingsTab: String?

    func open(_ tool: Tool) {
        tab = .more
        morePath = [tool]
    }

    func ask(_ question: String) {
        assistantQuestion = question
        open(.assistant)
    }
}
