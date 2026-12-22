import Foundation

extension DataStore {
    /// Saves the answers from first-run setup to the board, once the person is signed in or chose
    /// guest mode: their name, the Today cards, the look, and anything they added or scanned.
    /// Things that already exist (same code or name) are not added twice.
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

        if let kinds = setup.reminders { setReminderGroups(Set(kinds.compactMap(ReminderPlan.Group.init))) }

        var missed = 0
        let knownCodes = Set(courses.map { $0.code.lowercased() }.filter { !$0.isEmpty })
        for course in setup.courses where !knownCodes.contains(course.code.trimmingCharacters(in: .whitespaces).lowercased()) {
            do { try await insert("courses", course.row) } catch { missed += 1 }
        }

        let knownHabits = Set(habits.map { $0.name.lowercased() })
        for habit in setup.habits.sorted() where !knownHabits.contains(habit.lowercased()) {
            do { try await insert("habits", NewItem.habit(name: habit, icon: Self.habitIcon(habit), days: Set(0...6)).row) } catch { missed += 1 }
        }

        let knownPlans = Set((tasks.map(\.title) + events.map(\.title)).map { $0.lowercased() })
        for plan in setup.plans where !knownPlans.contains(plan.title.lowercased()) {
            do { try await insert(plan.newItem.table, plan.newItem.row) } catch { missed += 1 }
        }

        // Classes from a scan first, so homework and exams from the same page can find their class.
        for batch in [setup.scanned.filter { $0.kind == .classItem }, setup.scanned.filter { $0.kind != .classItem }] {
            for start in stride(from: 0, to: batch.count, by: ScanLimits.maxItemsPerImport) {
                let items = Array(batch[start..<min(start + ScanLimits.maxItemsPerImport, batch.count)])
                let reviews = ScanMatcher(board: scanBoard(for: items)).review(items)
                let new = items.filter { reviews[$0.id]?.group != .alreadyAdded }
                guard !new.isEmpty else { continue }
                missed += await importScan(adds: new.map { ($0, $0.courseID ?? reviews[$0.id]?.course.courseID) }, updates: [], retry: false).failed.count
            }
        }

        celebrate(force: true)
        show(message: missed == 0 ? "Your board is set up."
             : "Your board is set up, but \(missed) item\(missed == 1 ? "" : "s") couldn't be saved. Add \(missed == 1 ? "it" : "them") again with +.")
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
