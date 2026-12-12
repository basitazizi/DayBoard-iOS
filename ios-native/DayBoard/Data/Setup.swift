import Foundation

extension DataStore {
    /// Saves the answers from first-run setup to the board, once the person is signed in or chose
    /// guest mode: their name, the Today cards, the look, and any classes and habits they added.
    /// Classes and habits that already exist (same code or name) are not added twice.
    func applyPendingSetup(auth: AuthStore) async {
        guard phase == .ready, let setup = SetupAnswers.load() else { return }
        SetupAnswers.clear()

        let name = setup.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, auth.name == nil { try? await auth.saveDisplayName(name) }

        var slots = widgets
        for index in slots.indices {
            if let visible = setup.sections[slots[index].id.rawValue] { slots[index].visible = visible }
        }
        setWidgets(slots)
        setPrefs(["accent": .string(setup.accent), "backdrop": .string(setup.backdrop), "font": .string(setup.font)])

        let knownCodes = Set(courses.map { $0.code.lowercased() })
        for course in setup.courses where !knownCodes.contains(course.code.trimmingCharacters(in: .whitespaces).lowercased()) {
            try? await insert("courses", course.row)
        }

        let knownHabits = Set(habits.map { $0.name.lowercased() })
        for habit in setup.habits.sorted() where !knownHabits.contains(habit.lowercased()) {
            try? await insert("habits", NewItem.habit(name: habit, icon: Self.habitIcon(habit), days: Set(0...6)).row)
        }

        celebrate(force: true)
        show(message: "Your board is set up.")
    }

    private static func habitIcon(_ name: String) -> String {
        switch name {
        case "Drink water": "droplet"
        case "Exercise": "dumbbell"
        case "Read 20 minutes", "Study 1 hour": "book"
        case "Meditate": "leaf"
        default: "target"
        }
    }
}
