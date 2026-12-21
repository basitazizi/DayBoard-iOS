// Checks for first-run setup (DayBoard/Onboarding/SetupRules.swift).

import Foundation

func runSetupTests() {
    // The keys setup has always saved.
    check(Set(SetupFocus.allCases.map(\.rawValue)) == ["school", "work", "habits", "projects"], "focus keys are unchanged")

    check(SetupFocus.guess("gym friday") == .habits, "gym is a habit colour")
    check(SetupFocus.guess("Bio exam") == .school, "exam is school")
    check(SetupFocus.guess("Library shift") == .work, "shift is work")
    check(SetupFocus.guess("Prune the roses") == .projects, "'run' inside a word doesn't count")
    check(SetupFocus.guess("Available later") == .projects, "'lab' inside a word doesn't count")

    // Squares fill in the order things were added.
    check(SetupOrder.updated([], with: ["a"]) == ["a"], "first thing")
    check(SetupOrder.updated(["b"], with: ["a", "b"]) == ["b", "a"], "a new thing goes last")
    check(SetupOrder.updated(["b", "a", "c"], with: ["a", "c"]) == ["a", "c"], "a removed thing frees its square")

    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    func day(_ d: Int, _ h: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
    let now = day(20, 15)
    check(SetupPlan(title: "x", date: day(18)).due(now: now, calendar: calendar) == day(20), "an old 'today' task moves to today")
    check(SetupPlan(title: "x", date: day(18, 9), hasTime: true).due(now: now, calendar: calendar) == day(20, 9), "and keeps its time")
    check(SetupPlan(title: "x", date: day(18, 9), hasTime: true, isEvent: true).due(now: now, calendar: calendar) == day(18, 9), "an event keeps its day")
    check(SetupPlan(title: "x", date: day(25)).due(now: now, calendar: calendar) == day(25), "a later task stays put")
    check(SetupPlan(title: "x").due(now: now, calendar: calendar) == nil, "no date stays no date")
    check(SetupPlan(title: "x", date: day(21)).whenText(now: now, calendar: calendar) == "Tomorrow", "tomorrow")

    // Kept on the phone until sign-in, and read back the same.
    let plan = SetupPlan(title: "Gym", date: day(25, 18), hasTime: true, isEvent: true)
    check((try? JSONDecoder().decode(SetupPlan.self, from: JSONEncoder().encode(plan))) == plan, "a plan survives saving")
    var item = ScheduleItem(kind: .classItem, title: "Biology", weekdays: [1, 3], start: 570, end: 645, category: "school")
    item.doubts = [.lowConfidence]
    check((try? JSONDecoder().decode(ScheduleItem.self, from: JSONEncoder().encode(item))) == item, "a scanned class survives saving")
}
