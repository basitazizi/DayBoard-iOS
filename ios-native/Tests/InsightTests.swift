// Checks for the Insights numbers (DayBoard/Data/InsightMath.swift).

import Foundation

func runInsightTests() {
    typealias M = InsightMath
    let today = "2026-12-19" // a Saturday
    func at(_ day: String, _ hour: Int) -> Date { M.date(day)!.addingTimeInterval(Double(hour) * 3600) }
    func done(_ day: String, hour: Int = 10, due: String? = nil, created: String? = nil, est: Int? = nil, act: Int? = nil, group: String = "Bio") -> M.Work {
        M.Work(createdDay: created, finishedAt: at(day, hour), dueDay: due, estimated: est, actual: act, group: group)
    }

    // Windows
    let week = M.days(7, endingOn: today)
    check(week.first == "2026-12-13" && week.last == today && week.count == 7, "7-day window ends today")
    check(M.previousDays(7, endingOn: today) == M.days(7, endingOn: "2026-12-12"), "previous window is the 7 days before")
    check(M.weekday(today) == 6, "Dec 19 2026 is a Saturday")

    // Totals
    let focus = [M.Focus(start: at(today, 9), seconds: 1800, group: "Bio"),
                 M.Focus(start: at("2026-12-18", 20), seconds: 3600, group: "History"),
                 M.Focus(start: at("2026-12-01", 9), seconds: 3600, group: "Bio")]
    check(M.focusMinutes(focus, on: week) == 90, "focus inside the window only")
    check(M.dailyFocus(focus, days: week) == [0, 0, 0, 0, 0, 60, 30], "focus per day")
    check(M.change(0, 0) == nil && M.change(5, 3) == 2 && M.change(1, 4) == -3, "change vs before")

    // On time
    let work = [done("2026-12-14", due: "2026-12-15"), done("2026-12-15", due: "2026-12-15"),
                done("2026-12-17", due: "2026-12-16"), done("2026-12-18")]
    check(M.finishedCount(work, on: week) == 4, "finished in window")
    check(M.onTimeRate(work, on: week) == 67, "2 of 3 dated on time")
    check(M.onTimeRate(Array(work.prefix(2)), on: week) == nil, "on-time needs 3 dated items")

    // Flow
    let flowWork = [done("2026-12-14", created: "2026-12-14"), M.Work(createdDay: "2026-12-14T08:00:00", group: "Bio"),
                    M.Work(createdDay: "2026-12-19", group: "Bio")]
    let daily = M.flow(flowWork, days: week)
    check(daily.count == 7 && daily[1].added == 2 && daily[1].finished == 1 && daily[6].added == 1, "daily flow buckets")
    let monthly = M.flow(flowWork, days: M.days(30, endingOn: today))
    check(monthly.count == 5 && monthly.reduce(0) { $0 + $1.added } == 3, "30 days in weekly buckets")
    check(M.backlogGrowth(daily) == nil, "too little activity for backlog trend")
    check(M.backlogGrowth([M.FlowPoint(start: today, added: 8, finished: 3)]) == 5, "list growing by 5")

    // Golden hours
    let evenings = (0..<4).map { M.Focus(start: at(week[$0], 20), seconds: 1800, group: nil) }
    let cells = M.goldenHours(evenings, [], days: week)
    check(cells.count == 28, "7 days × 4 parts")
    check(M.bestPart(cells)?.0 == .evening && M.bestPart(cells)?.1 == 100, "all work in the evening")
    check(M.goldenHours([M.Focus(start: at(today, 9), seconds: 600, group: nil)], [], days: week).isEmpty, "too little for golden hours")
    check(M.Part(hour: 4) == .night && M.Part(hour: 5) == .morning && M.Part(hour: 17) == .evening, "parts of day")

    // Best weekday
    let fridays = (0..<6).map { _ in done("2026-12-18") } + [done("2026-12-14"), done("2026-12-15")]
    check(M.bestWeekday(fridays, days: week)?.weekday == 5, "Friday stands out")
    check(M.bestWeekday(Array(fridays.prefix(5)), days: week) == nil, "needs 8 finishes")

    // Forecast
    let open = [M.Open(dueDay: "2026-12-20", minutes: 120, group: "Bio"), M.Open(dueDay: "2026-12-20", minutes: 0, group: "Bio"),
                M.Open(dueDay: "2026-12-22", minutes: 300, group: "History"), M.Open(dueDay: "2027-01-30", minutes: 60, group: "Bio"),
                M.Open(dueDay: nil, minutes: 60, group: "Bio"), M.Open(dueDay: "2026-12-23", minutes: 30, group: "Bio")]
    let load = M.forecast(open, today: today)
    check(load.first { $0.day == "2026-12-20" }?.minutes == 150, "no estimate counts as 30 min")
    check(!load.contains { $0.day == "2027-01-30" }, "beyond 14 days left out")
    check(M.heavyDays(load) == ["2026-12-22"], "5h day is heavy")

    // Split
    let many = ["A", "B", "C", "D", "E", "F", "G"].enumerated().map { M.Focus(start: at(today, 9), seconds: (10 - $0.offset) * 60, group: $0.element) }
    let slices = M.split(many, days: week)
    check(slices.count == 6 && slices.last?.group == "Other" && slices.last?.minutes == 9, "top five plus Other")
    check(M.split([M.Focus(start: at(today, 9), seconds: 600, group: nil)], days: week).first?.group == "Not linked", "unlinked focus")

    // Estimates
    let est = [done(today, est: 60, act: 90), done(today, est: 30, act: 30), done(today, est: 20, act: 40), done(today, est: 0, act: 40)]
    check(M.estimatePoints(est).count == 3, "only items with both numbers")
    check(M.estimateRatio(M.estimatePoints(est)) == 1.5, "median ratio")
    check(M.estimateRatio(M.estimatePoints(Array(est.prefix(2)))) == nil, "ratio needs 3")

    // Last minute
    let late = [done("2026-12-15", due: "2026-12-15"), done("2026-12-16", due: "2026-12-16"), done("2026-12-17", due: "2026-12-16"),
                done("2026-12-14", due: "2026-12-18"), done("2026-12-18", due: "2026-12-18")]
    check(M.lastMinuteShare(late, days: week) == 80, "4 of 5 on the day or later")
    check(M.lastMinuteShare(Array(late.prefix(4)), days: week) == nil, "needs 5")

    // Headline
    let good = M.headline(.init(finished: 12, finishedBefore: 8, focus: 140, focusBefore: 100, habitRate: 80, overdue: 0, weakest: "Biology"), rangeName: "week")
    check(good == "Good week: 12 items done, focus up 40%, habits at 80%. Biology needs attention.", "good week headline")
    let quiet = M.headline(.init(finished: 0, finishedBefore: 2, focus: 0, focusBefore: 0, habitRate: nil, overdue: 2, weakest: nil), rangeName: "week")
    check(quiet == "Quiet week so far, with 2 overdue items waiting.", "quiet headline")
    let slow = M.headline(.init(finished: 1, finishedBefore: 5, focus: 20, focusBefore: 25, habitRate: nil, overdue: 0, weakest: nil), rangeName: "month")
    check(slow == "Slower month: 1 item done, 20m of focus.", "slower headline")
    let small = M.headline(.init(finished: 0, finishedBefore: 0, focus: 2, focusBefore: 0, habitRate: 20, overdue: 0, weakest: nil), rangeName: "week")
    check(small == "So far this week: 2m of focus, habits at 20%.", "tiny numbers aren't called good")
    check(M.durationText(90) == "1h 30m" && M.durationText(120) == "2h" && M.durationText(45) == "45m", "durations")
}
