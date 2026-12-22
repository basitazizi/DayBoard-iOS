import Foundation

// The iPhone's own calendars: which day each event lands on, what counts as the same thing twice, and clashes.
func runCalendarTests() {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "America/New_York")!
    func at(_ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: m, day: d, hour: h, minute: min))!
    }
    func event(_ start: Date, _ end: Date, title: String = "Dentist", allDay: Bool = false) -> PhoneEvent {
        PhoneEvent(id: "x", title: title, start: start, end: end, allDay: allDay, calendarID: "c", calendarName: "Personal", color: "#ff0000")
    }
    func pieces(_ e: PhoneEvent) -> [PhonePiece] { PhoneEvents.pieces(of: e, calendar: cal) }

    let simple = pieces(event(at(12, 22, 13, 30), at(12, 22, 14, 15)))
    check(simple.count == 1 && simple[0].day == "2026-12-22" && simple[0].start == 810 && simple[0].end == 855, "an ordinary event is on its day")

    let night = pieces(event(at(12, 22, 22), at(12, 23, 6)))
    check(night.map(\.day) == ["2026-12-22", "2026-12-23"], "an overnight event is on both days")
    check(night[0].start == 1320 && night[0].end == 1440 && night[1].start == 0 && night[1].end == 360, "an overnight event has the right hours on each day")
    check(pieces(event(at(12, 22, 20), at(12, 23, 0))).count == 1, "ending at midnight stays on one day")

    let trip = pieces(event(at(12, 22, 15), at(12, 25, 11)))
    check(trip.count == 4 && trip[1].allDay && trip[2].allDay && !trip[0].allDay && !trip[3].allDay, "the middle days of a trip are all day")

    // EventKit ends all-day events at 11:59:59 PM of the last day; other sources use the next midnight.
    check(pieces(event(at(12, 25, 0), at(12, 25, 23, 59), allDay: true)).map(\.day) == ["2026-12-25"], "an all-day event is one day")
    let holiday = pieces(event(at(12, 24, 0), at(12, 27, 0), allDay: true))
    check(holiday.map(\.day) == ["2026-12-24", "2026-12-25", "2026-12-26"] && holiday.allSatisfy(\.allDay), "a long all-day event doesn't spill into the next day")
    let instant = pieces(event(at(12, 22, 9), at(12, 22, 9)))
    check(instant.count == 1 && instant[0].start == 540 && instant[0].end == nil, "an event with no length keeps its start and takes no time")

    // Made in London, seen in New York: 1 AM there is the evening before here.
    var london = cal; london.timeZone = TimeZone(identifier: "Europe/London")!
    let call = london.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 1))!
    let seen = pieces(event(call, call.addingTimeInterval(3600)))
    check(seen.first?.day == "2026-12-22" && seen.first?.start == 1200, "another time zone shows in the phone's own time")

    // Clock changes: forward on 14 March 2027, back on 7 November 2027.
    let spring = pieces(event(at(3, 13, 22, year: 2027), at(3, 14, 9, year: 2027)))
    check(spring.map(\.day) == ["2027-03-13", "2027-03-14"] && spring[1].end == 540, "right clock time after the clocks go forward")
    let back = at(11, 7, 1, 30, year: 2027)
    let autumn = pieces(event(back, back.addingTimeInterval(3600)))
    check(autumn.count == 1 && (autumn[0].end ?? autumn[0].start!) >= autumn[0].start!, "never ends before it starts when the clocks go back")
    check(pieces(event(at(11, 6, 0, year: 2027), at(11, 9, 0, year: 2027), allDay: true)).count == 3, "no day is lost or doubled when the clocks go back")

    // The same thing twice, for example from a Canvas calendar feed.
    typealias K = PhoneEvents.Known
    func same(_ title: String, _ start: Int?, _ known: K) -> Bool {
        let e = event(at(12, 22, 0), at(12, 22, 1), title: title)
        return PhoneEvents.isDuplicate(PhonePiece(event: e, day: "2026-12-22", start: start, end: nil), of: [known])
    }
    check(same("Lab 3 Report [CS 210]", 1439, K(title: "Lab 3 report", start: nil, due: 1439)), "the same Canvas deadline isn't shown twice")
    check(same("Data Structures", 600, K(title: "data structures", start: 600, due: nil)), "the same class at the same time isn't shown twice")
    check(!same("Data Structures", 840, K(title: "Data Structures", start: 600, due: nil)), "the same name at another time is still shown")
    check(!same("Data Structures review", 600, K(title: "Data Structures", start: 600, due: nil)), "a different name is still shown")
    check(!same("Lunch", 720, K(title: "Lab", start: 720, due: nil)), "a different event at the same time is still shown")
    check(!same("Gym", nil, K(title: "Gym", start: 600, due: nil)), "an all-day event isn't mistaken for a timed one")
    check(!same("!!!", 600, K(title: "???", start: 600, due: nil)), "names without letters never count as the same")

    // Clashes.
    typealias S = PhoneEvents.Slot
    let study = S(id: "a", title: "Study group", start: 960, end: 1020, phone: false)
    let dentist = S(id: "b", title: "Dentist", start: 990, end: 1050, phone: true)
    let clash = PhoneEvents.clashes([dentist, study])
    check(clash.count == 1 && clash["b"]?.title == "Study group" && clash["b"]?.minutes == 30, "two things overlapping by 30 minutes")
    check(PhoneEvents.clashes([study, S(id: "c", title: "Gym", start: 1020, end: 1080, phone: true)]).isEmpty, "back to back is not a clash")
    check(PhoneEvents.clashes([study, S(id: "d", title: "Task", start: 970, end: 980, phone: false)]).isEmpty, "DayBoard's own things don't get new warnings")
    check(PhoneEvents.clashes([S(id: "e", title: "Shift", start: 540, end: 1020, phone: true), S(id: "f", title: "Call", start: 600, end: 615, phone: false)])["f"]?.minutes == 15,
          "something inside another overlaps for its own length")
}
