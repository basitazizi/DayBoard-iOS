// Plain checks for the week planner (DayBoard/Data/WeekLoad.swift) and the widget summary
// (Shared/WidgetSnapshot.swift). They need no simulator. Run with:  ios-native/Tests/run.sh

import Foundation

var failures = 0
var passed = 0
func check(_ ok: Bool, _ name: String, line: Int = #line) {
    if ok { passed += 1 } else { failures += 1; print("FAIL line \(line): \(name)") }
}

// MARK: Week planner

typealias Day = WeekLoad.Day
typealias Movable = WeekLoad.Movable
let week = ["2026-12-14", "2026-12-15", "2026-12-16", "2026-12-17", "2026-12-18", "2026-12-19", "2026-12-20"]
func days(_ minutes: [Int], movable: [Int: [Movable]] = [:], exam: Set<Int> = []) -> [Day] {
    minutes.enumerated().map { i, m in
        Day(key: week[i], minutes: m, count: m > 0 ? 1 : 0, hasExam: exam.contains(i), movable: movable[i] ?? [])
    }
}
let essay = Movable(id: "t1", title: "Essay draft", minutes: 120)
let reading = Movable(id: "t2", title: "Reading", minutes: 60)
let emails = Movable(id: "t3", title: "Emails", minutes: 30)

// 1. A calm week gives no tip.
check(WeekLoad.suggestion(days([60, 90, 60, 120, 60, 30, 0]), today: week[0]) == nil, "calm week has no tip")

// 2. A packed Thursday moves the biggest task that fits to the lightest day.
do {
    let d = days([60, 60, 90, 420, 60, 0, 30], movable: [3: [reading, essay, emails]])
    let tip = WeekLoad.suggestion(d, today: week[0])
    check(tip?.task.id == "t1", "biggest task is suggested")
    check(tip?.from == week[3], "moves from the packed day")
    check(tip?.to == week[5], "moves to the lightest day")
    check(tip?.key == "t1|\(week[3])", "tip key")
}

// 3. Days before today don't count, as busiest or as a target.
do {
    let d = days([600, 0, 60, 300, 60, 60, 60], movable: [0: [essay], 3: [reading]])
    let tip = WeekLoad.suggestion(d, today: week[2])
    check(tip?.from == week[3], "past packed day is ignored")
    check(tip?.to == week[2], "past empty day is not a target; sooner of the tied light days wins")
    check(WeekLoad.busiest(d, today: week[2])?.key == week[3], "busiest ignores past days")
}

// 4. Keep it: the same tip doesn't come back, the next task can.
do {
    let d = days([60, 60, 90, 420, 60, 0, 30], movable: [3: [reading, essay]])
    let tip = WeekLoad.suggestion(d, today: week[0], skipping: ["t1|\(week[3])"])
    check(tip?.task.id == "t2", "kept task is skipped, next one offered")
    check(WeekLoad.suggestion(d, today: week[0], skipping: ["t1|\(week[3])", "t2|\(week[3])"]) == nil, "all kept, no tip")
}

// 5. A move that would make the other day the busier one is not offered.
do {
    let d = days([0, 0, 0, 300, 0, 0, 0], movable: [3: [Movable(id: "big", title: "Big", minutes: 200)]])
    check(WeekLoad.suggestion(d, today: week[0]) == nil, "move that flips the load is not offered")
    let d2 = days([0, 0, 0, 300, 0, 0, 0], movable: [3: [Movable(id: "big", title: "Big", minutes: 200), emails]])
    check(WeekLoad.suggestion(d2, today: week[0])?.task.id == "t3", "smaller task that fits is offered instead")
}

// 6. Busy but even weeks get no tip (needs 1.4x the average).
check(WeekLoad.suggestion(days([300, 300, 300, 320, 300, 300, 300], movable: [3: [emails]]), today: week[0]) == nil,
      "evenly busy week has no tip")

// 7. Under 4 hours is never packed.
check(WeekLoad.suggestion(days([0, 0, 0, 230, 0, 0, 0], movable: [3: [reading]]), today: week[0]) == nil, "under 4h is not packed")

// 8. Nothing movable (only assignments/exams) means no tip.
check(WeekLoad.suggestion(days([0, 0, 0, 500, 0, 0, 0]), today: week[0]) == nil, "nothing movable, no tip")

// 9. On the last day of the week there's nowhere to move to.
check(WeekLoad.suggestion(days([0, 0, 0, 0, 0, 0, 500], movable: [6: [reading]]), today: week[6]) == nil, "last day, no tip")

// 10. Zero-minute tasks are never moved.
check(WeekLoad.suggestion(days([0, 0, 0, 500, 0, 0, 0], movable: [3: [Movable(id: "z", title: "Z", minutes: 0)]]), today: week[0]) == nil,
      "zero-minute task not moved")

// 11. Busiest ties go to the sooner day; an empty week has no busiest day.
check(WeekLoad.busiest(days([0, 300, 300, 0, 0, 0, 0]), today: week[0])?.key == week[1], "busiest tie goes to the sooner day")
check(WeekLoad.busiest(days([0, 0, 0, 0, 0, 0, 0]), today: week[0]) == nil, "empty week has no busiest")

// 12. Bar heights: against the busiest day, or 4 hours when every day is light.
do {
    let h = WeekLoad.heights(days([0, 120, 480, 240, 0, 0, 960]))
    check(h == [0, 0.125, 0.5, 0.25, 0, 0, 1], "heights against the busiest day")
    let light = WeekLoad.heights(days([60, 120, 0, 0, 0, 0, 0]))
    check(light[0] == 0.25 && light[1] == 0.5, "light week uses a 4h scale")
    check(WeekLoad.heights([]).isEmpty, "no days, no bars")
}

// 13. Ties between equal-sized tasks are stable (by title).
do {
    let a = Movable(id: "a", title: "Alpha", minutes: 60), b = Movable(id: "b", title: "Beta", minutes: 60)
    check(WeekLoad.suggestion(days([0, 0, 0, 500, 0, 0, 0], movable: [3: [b, a]]), today: week[0])?.task.id == "a", "equal tasks: first by title")
}

// MARK: Widget summary

typealias Item = WidgetSnapshot.Item
func item(_ id: String, start: Int?, end: Int? = nil, done: Bool = false, work: Bool = false, allDay: Bool = false) -> Item {
    Item(id: id, title: id, time: "", detail: "", icon: "circle", start: start, end: end, allDay: allDay,
         done: done, canComplete: work, isExam: false, tintLight: "000000", tintDark: "FFFFFF")
}
let snap = WidgetSnapshot(
    day: "2026-12-19",
    items: [
        item("holiday", start: nil, allDay: true),
        item("run", start: 420, end: 450),                 // 7:00-7:30 event
        item("class", start: 540, end: 615),               // 9:00-10:15 class
        item("overdue", start: 480, work: true),           // task due 8 AM, still open
        item("quiz", start: 960, end: 1020),               // 4-5 PM
        item("done", start: 600, done: true, work: true),  // finished task
        item("anytime", start: nil, work: true)            // task with no time
    ],
    dueSoon: [item("lab", start: 1439, work: true)],
    freeStart: 630, freeEnd: 840, freeLabel: "3h 30m",
    accentLight: "6D5EF5", accentDark: "8B7FFF", signedIn: true)

check(snap.counted.count == 6, "all-day items don't count")
check(snap.upcoming(at: 0).map(\.id) == ["run", "overdue", "class", "quiz", "anytime"], "morning order: \(snap.upcoming(at: 0).map(\.id))")
check(snap.upcoming(at: 560).map(\.id) == ["overdue", "class", "quiz", "anytime"], "class in progress still shows; run is over")
check(snap.upcoming(at: 1100).map(\.id) == ["overdue", "anytime"], "evening: only open work")
check(snap.finished(at: 0) == 1, "only the done task at midnight")
check(snap.finished(at: 700) == 3, "run and class count once over")
check(snap.finished(at: 1100) == 4, "quiz counts once over")
check(abs(snap.progress(at: 1100) - 4.0 / 6.0) < 0.0001, "progress fraction")
check(WidgetSnapshot.signedOut.progress(at: 600) == 0, "empty progress is 0, not NaN")
check(snap.changeMinutes == [420, 450, 480, 540, 600, 615, 960, 1020], "change minutes: \(snap.changeMinutes)")

let ticked = snap.marking("overdue", done: true).marking("lab", done: true)
check(ticked.items.first { $0.id == "overdue" }?.done == true, "marking ticks a today item")
check(ticked.dueSoon.first?.done == true, "marking ticks a due-soon item")
check(!ticked.upcoming(at: 0).contains { $0.id == "overdue" }, "ticked item leaves upcoming")
check(snap.marking("missing", done: true) == snap, "unknown id changes nothing")

// Codable round trip, and data saved without dayLabel still loads.
do {
    let data = try JSONEncoder().encode(snap)
    check(try JSONDecoder().decode(WidgetSnapshot.self, from: data) == snap, "round trip")
    var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    var items = json["items"] as! [[String: Any]]
    items[0].removeValue(forKey: "dayLabel")
    json["items"] = items
    let old = try JSONSerialization.data(withJSONObject: json)
    check((try? JSONDecoder().decode(WidgetSnapshot.self, from: old)) != nil, "decodes without dayLabel")
} catch {
    check(false, "codable threw \(error)")
}

// Storage: save reports whether anything changed.
WidgetStore.clear()
check(WidgetStore.load() == nil, "nothing stored after clear")
check(WidgetStore.save(snap) == true, "first save changes")
check(WidgetStore.save(snap) == false, "same save changes nothing")
check(WidgetStore.load() == snap, "load gives back what was saved")
check(WidgetStore.save(ticked) == true, "different save changes")
WidgetStore.clear()
check(WidgetStore.load() == nil, "clear removes it")

runScanTests()
runMatchTests()
runInsightTests()
runAppleTests()
runSetupTests()
runReminderTests()
runCalendarTests()
runScanAnswerTests()
runFreeTextTests()

print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
