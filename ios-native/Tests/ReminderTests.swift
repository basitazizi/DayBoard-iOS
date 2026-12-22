import Foundation

// Which reminders wait on the phone, and when DayBoard should ask iOS for permission.
func runReminderTests() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    func at(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))! }
    typealias E = ReminderPlan.Entry
    let now = at(12, 21, 9)
    let bio = E(id: "class-1", day: "2026-12-21", title: "Biology", minute: 600)

    // The bug from TestFlight: reminders on for the account, iOS never asked on this install.
    check(ReminderPlan.shouldAsk(remindersOn: true, permission: .unknown), "asks when reminders are on but iOS never asked")
    check(!ReminderPlan.shouldAsk(remindersOn: true, permission: .denied), "never asks again after a no")
    check(!ReminderPlan.shouldAsk(remindersOn: true, permission: .granted), "doesn't ask when allowed")
    check(!ReminderPlan.shouldAsk(remindersOn: false, permission: .unknown), "doesn't ask when reminders are off")

    let one = ReminderPlan.reminders(for: [bio], lead: 10, now: now, calendar: cal)
    check(one.first?.fire == at(12, 21, 9, 50), "fires 10 minutes before")
    check(ReminderPlan.reminders(for: [bio], lead: 10, now: at(12, 21, 9, 55), calendar: cal).isEmpty, "a time already past is left out")
    check(ReminderPlan.reminders(for: [bio, bio], lead: 10, now: now, calendar: cal).count == 1, "never two reminders for one thing")

    // Moved: the same id with a new time replaces the old one. Deleted or done: removed.
    var moved = bio; moved.minute = 720
    let after = ReminderPlan.reminders(for: [moved], lead: 10, now: now, calendar: cal)
    check(after.first?.id == one.first?.id && after.first?.fire == at(12, 21, 11, 50), "a moved item keeps its id with the new time")
    let waiting = ["dayboard-class-1-2026-12-21", "dayboard-task-9-2026-12-21", "dayboard-focus", "other-app"]
    check(ReminderPlan.outdated(waiting: waiting, keeping: one, except: ["dayboard-focus"]) == ["dayboard-task-9-2026-12-21"], "only outdated reminders are removed")
    check(ReminderPlan.outdated(waiting: waiting, keeping: [], except: ["dayboard-focus"]).count == 2, "sign-out clears them all but the focus alert")

    // A midnight item reminds the evening before; daylight saving keeps the clock time.
    let midnight = ReminderPlan.reminders(for: [E(id: "e", day: "2026-12-22", title: "Late", minute: 5)], lead: 10, now: now, calendar: cal)
    check(midnight.first?.fire == at(12, 21, 23, 55), "just after midnight reminds the night before")
    let spring = cal.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 12))!
    let dst = ReminderPlan.reminders(for: [E(id: "e", day: "2027-03-14", title: "Run", minute: 540)], lead: 10, now: spring, calendar: cal)
    check(dst.first.map { cal.component(.hour, from: $0.fire) * 60 + cal.component(.minute, from: $0.fire) } == 530, "right clock time on the day clocks change")

    // iOS keeps 64 at most: the soonest win.
    let many = (0..<100).map { E(id: "t\($0)", day: $0 < 50 ? "2026-12-23" : "2026-12-22", title: "T", minute: 600 + $0) }
    let kept = ReminderPlan.reminders(for: many, lead: 5, now: now, calendar: cal)
    check(kept.count == ReminderPlan.limit && kept.prefix(50).allSatisfy { $0.id.hasSuffix("2026-12-22") }, "the soonest 60 are kept")

    // Each kind can be switched off by itself.
    let mixed = [bio, E(id: "exam-1", day: "2026-12-21", title: "Final", minute: 700, group: .exams), E(id: "task-1", day: "2026-12-21", title: "Email", minute: 720, isDue: true, group: .tasks)]
    check(ReminderPlan.reminders(for: mixed, lead: 10, now: now, calendar: cal).count == 3, "every kind reminds by default")
    check(ReminderPlan.reminders(for: mixed, groups: [.exams], lead: 10, now: now, calendar: cal).map(\.title) == ["Final"], "only the chosen kinds remind")
    check(ReminderPlan.reminders(for: mixed, groups: [], lead: 10, now: now, calendar: cal).isEmpty, "with none chosen nothing reminds")

    // The morning plan.
    let days = [(day: "2026-12-21", body: "3 things today."), (day: "2026-12-22", body: "1 thing today."), (day: "2026-12-23", body: "")]
    let mornings = ReminderPlan.mornings(days, now: now, calendar: cal)
    check(mornings.count == 1 && mornings[0].fire == at(12, 22, 8) && mornings[0].body == "1 thing today.", "one plan at 8 for each coming morning with something on it")
    check(ReminderPlan.outdated(waiting: ["dayboard-morning-2026-12-22"], keeping: [], except: []).count == 1, "switching the plan off removes it")
    let together = ReminderPlan.together(kept, mornings)
    check(together.count == ReminderPlan.limit && together.first?.id == "dayboard-morning-2026-12-22", "plans and reminders share iOS's limit, soonest first")
}
