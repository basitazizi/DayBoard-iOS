import Foundation

// Smart Scan on ordinary writing: messages, flyers, emails and lists with no table.
func runFreeTextTests() {
    let today = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!   // a Monday
    let us = ScheduleParser(today: today, dayFirst: false)
    func read(_ lines: String..., title: String? = nil) -> [ScheduleItem] { us.parse(ScanDocument(title: title, lines: lines.map { .init(text: $0) })).items }
    func show(_ items: [ScheduleItem]) -> String {
        items.map { "[\($0.kind) '\($0.title)' \($0.date ?? "-") \($0.weekdays) \($0.start ?? -1)-\($0.end ?? -1) @'\($0.location)' \($0.doubts.map(\.rawValue).sorted())]" }.joined(separator: " ")
    }
    func one(_ items: [ScheduleItem], _ kind: ScheduleItem.Kind, _ title: String, _ date: String?, _ start: Int?, to end: Int? = nil, at place: String = "", _ name: String, line: Int = #line) {
        let i = items.first
        check(items.count == 1 && i?.kind == kind && i?.title == title && i?.date == date && i?.start == start && i?.end == end && i?.location == place, "\(name): \(show(items))", line: line)
    }

    // MARK: The five examples
    let a = read("Final exam on December 28 at 10 AM in Room 204.")
    one(a, .exam, "Final exam", "2026-12-28", 600, at: "Room 204", "exam sentence")
    check(a.first?.doubts == [.assumedYear] && a.first?.selectedByDefault == true, "this year is shown as assumed, and ready to add")

    let b = read("Monday 9 AM–5 PM, Wednesday 12 PM–8 PM, Friday 10 AM–6 PM.")
    check(b.map(\.date) == ["2026-12-21", "2026-12-23", "2026-12-25"] && b.map(\.start) == [540, 720, 600] && b.map(\.end) == [1020, 1200, 1080], "three shifts: \(show(b))")
    check(b.allSatisfy { $0.doubts.contains(.guessedWeek) && !$0.selectedByDefault && $0.category == "work" }, "the week waits for a yes")

    let c = read("Dentist appointment — March 14, 2:30 PM.")
    one(c, .event, "Dentist appointment", "2027-03-14", 870, "missing year")
    check(c.first?.doubts.contains(.guessedYear) == true && c.first?.category == "appointment", "next year is a question, not a fact")

    let flyer = us.parse(ScanDocument(title: "Student Engineering", lines: [
        .init(text: "ASME presents", height: 0.02), .init(text: "Student Engineering", height: 0.08), .init(text: "Conference", height: 0.08),
        .init(text: "February 12", height: 0.04), .init(text: "9 AM–4 PM", height: 0.04), .init(text: "Student Union", height: 0.03), .init(text: "Free pizza!", height: 0.02)])).items
    one(flyer, .event, "Student Engineering Conference", "2027-02-12", 540, to: 960, at: "Student Union", "flyer spread over the page")
    one(read("Student Engineering Conference, February 12, 9 AM–4 PM, Student Union."), .event, "Student Engineering Conference", "2027-02-12", 540, to: 960, at: "Student Union", "flyer on one line")

    let e = read("Project proposal due January 20. Final presentation February 15.")
    check(e.map(\.title) == ["Project proposal", "Final presentation"] && e.map(\.date) == ["2027-01-20", "2027-02-15"] && e.allSatisfy { $0.kind == .assignment }, "two deadlines: \(show(e))")

    // MARK: Dates
    one(read("Coffee with Sam tomorrow at 3 PM"), .event, "Coffee with Sam", "2026-12-22", 900, "tomorrow")
    check(read("Coffee with Sam tomorrow at 3 PM").first?.doubts.contains(.relativeDate) == true, "tomorrow is counted from today, and checked")
    one(read("Team dinner next Friday 7 PM"), .event, "Team dinner", "2027-01-01", 1140, "next Friday is next week")
    one(read("Movie night this Friday at 8 PM"), .event, "Movie night", "2026-12-25", 1200, "this Friday")
    one(read("Essay due Friday"), .assignment, "Essay", "2026-12-25", nil, "due on a weekday")
    let tt = read("Chess club every Tuesday and Thursday 5:30–6:45 PM")
    check(tt.count == 1 && tt[0].weekdays == [2, 4] && tt[0].date == "2026-12-22" && tt[0].start == 1050 && tt[0].end == 1125 && tt[0].title == "Chess club" && tt[0].doubts.contains(.recurrence), "every Tuesday and Thursday: \(show(tt))")
    let holiday = read("Winter break December 23–January 5")
    check(holiday.count == 1 && holiday[0].date == "2026-12-23" && holiday[0].endDate == "2027-01-05" && holiday[0].allDay && holiday[0].doubts.contains(.severalDays) && holiday[0].isComplete, "over New Year: \(show(holiday)) \(holiday.first?.endDate ?? "")")
    check(read("Book fair March 3-7").first?.endDate == "2027-03-07", "March 3-7")
    one(read("Review session 01/15 at 4 PM"), .event, "Review session", "2027-01-15", 960, "numeric date")
    one(read("Review session 01/15/2027 at 4 PM"), .event, "Review session", "2027-01-15", 960, "numeric date with a year")
    check(read("Review session 01/15/2027 at 4 PM").first?.doubts.isEmpty == true, "a full date has no doubts")
    check(read("Meeting Monday, January 15, 2 PM").first?.doubts.contains(.weekdayMismatch) == true, "a weekday that doesn't fit is flagged")
    check(read("Meeting Friday, January 15, 2 PM").first?.doubts.isEmpty == true, "a weekday that fits confirms the year")
    check(read("Meeting 03/04 at 2 PM").first?.doubts.contains(.ambiguousDate) == true, "03/04 is flagged")
    check(ScheduleParser(today: today, dayFirst: true).parse(ScanDocument(lines: [.init(text: "Meeting 03/04 at 2 PM")])).items.first?.date == "2027-04-03", "day first by region")
    one(read("Spring 2027 calendar", "Career fair March 9 10 AM - 2 PM"), .event, "Career fair", "2027-03-09", 600, to: 840, "the page's own year")
    check(read("Spring 2027 calendar", "Career fair March 9 10 AM - 2 PM").first?.doubts.isEmpty == true, "the page's year is no guess")
    check(read("Concert December 31 at 9 PM").first?.date == "2026-12-31", "this year is the default")
    check(read("Meeting February 30 at 2 PM").isEmpty, "a date that doesn't exist is never made up")
    let week = read("Week of January 11", "Monday 9 AM - 5 PM", "Thursday 1 PM - 9 PM")
    check(week.map(\.date) == ["2027-01-11", "2027-01-14"] && week.allSatisfy { !$0.doubts.contains(.guessedWeek) }, "the page names the week: \(show(week))")

    // MARK: Times
    let vague = read("Lunch with Ana December 30 at 1:15")
    check(vague.first?.start == 795 && vague.first?.doubts.contains(.ambiguousTime) == true, "no AM or PM: afternoon, flagged: \(show(vague))")
    check(read("Party tonight at 9").first?.start == 1260, "tonight at 9 is the evening: \(show(read("Party tonight at 9")))")
    let night = read("Night shift December 29, 10 PM - 6 AM")
    check(night.first?.overnight == true && night.first?.date == "2026-12-29" && night.first?.minutes == 480, "overnight")
    check(read("Study group Dec 29 at 4 PM").first?.end == nil, "a missing end time stays missing")

    // MARK: Emails and messages
    one(read("Hi Jordan,", "Your appointment with Dr. Lee is confirmed for", "Tuesday, January 12 at 2:30 PM at Riverside Clinic.", "Please arrive 10 minutes early.", "See you soon"),
        .event, "Appointment with Dr. Lee", "2027-01-12", 870, at: "Riverside Clinic", "appointment email")
    one(read("From: Prof. Kim", "Sent: Monday, December 21, 2026 9:04 AM", "Subject: Midterm", "Reminder: the midterm is on January 22 at 1 PM in Hall B"),
        .exam, "The midterm", "2027-01-22", 780, at: "Hall B", "the sent date isn't an event")
    check(read("Posted December 1", "Last updated 12/02/2026 at 3:00 PM").isEmpty, "page stamps aren't events")
    let chat = read("Movie Saturday 7 PM @ Regal, then brunch Sunday 11 AM")
    check(chat.count == 2 && chat.map(\.date) == ["2026-12-26", "2026-12-27"], "two plans in a message: \(show(chat))")
    check(read("Sunday brunch menu", "Eggs 12.50", "Coffee 3.50").isEmpty, "a menu isn't a schedule")
    check(read("Call 555-1234, open 24/7, 1/2 price").isEmpty, "phone numbers and fractions aren't dates")

    // MARK: Lists
    let above = read("Yoga", "Jan 4, 6 PM - 7 PM", "Book club", "Jan 6, 7 PM - 8 PM", "Pottery", "Jan 8, 5 PM - 7 PM")
    check(above.map(\.title) == ["Yoga", "Book club", "Pottery"], "titles above the dates: \(show(above))")
    let day = read("Tuesday, January 5", "9:00 AM - 10:00 AM Yoga", "1:00 PM - 2:00 PM Lunch with Sam")
    check(day.map(\.title) == ["Yoga", "Lunch with Sam"] && day.allSatisfy { $0.date == "2027-01-05" }, "two things on one day: \(show(day))")
    let quizzes = read("Quiz on January 12, January 19 and January 26")
    check(quizzes.map(\.date) == ["2027-01-12", "2027-01-19", "2027-01-26"] && quizzes.allSatisfy { $0.title == "Quiz" }, "one title, three dates: \(show(quizzes))")
    let classes = read("CS 210 Data Structures MWF 10:00-10:50 AM Hall B", "MATH 221 Calculus II TTh 1:00-2:15 PM Room 204")
    check(classes.count == 2 && classes.allSatisfy { $0.kind == .classItem } && classes.map(\.weekdays) == [[1, 3, 5], [2, 4]] && classes.map(\.title) == ["Data Structures", "Calculus II"]
          && classes.map(\.location) == ["Hall B", "Room 204"], "class list with day codes: \(show(classes))")
    let split = read("CS 210 — Data Structures", "Mon/Wed 10:00-10:50 AM", "Hall B")
    check(split.first?.kind == .classItem && split.first?.title == "Data Structures" && split.first?.weekdays == [1, 3] && split.first?.location == "Hall B", "class under its heading: \(show(split))")
    check(ScheduleParser.weekdays(in: "Mon–Fri") == [1, 2, 3, 4, 5] && ScheduleParser.weekdays(in: "Tu/Th") .isEmpty == false && ScheduleParser.weekdays(in: "TR") == [2, 4], "weekday spellings")

    // MARK: One class per row (used to come out as "Work shift" with no date)
    func cell(_ t: String) -> ScanDocument.Cell { .init(text: t) }
    let table = us.parse(ScanDocument(title: "Spring schedule", tables: [[
        ["Course", "Days", "Time", "Room"].map(cell), ["CS 210 Data Structures", "Mon, Wed", "10:00 AM - 11:15 AM", "Hall B"].map(cell),
        ["BIO 101 Biology", "TTh", "1:00 PM - 2:15 PM", "Sci 120"].map(cell), ["ENG 105 Writing", "Friday", "9:00 AM - 11:50 AM", "Rm 12"].map(cell)]]))
    check(table.items.map(\.title) == ["Data Structures", "Biology", "Writing"] && table.items.map(\.weekdays) == [[1, 3], [2, 4], [5]] && table.items.allSatisfy(\.selectedByDefault), "class table: \(show(table.items))")
    let undated = us.parse(ScanDocument(title: "Rota", tables: [[["", "Mon", "Tue"].map(cell), ["Me", "9:00-17:00", "10:00-18:00"].map(cell)]]))
    check(undated.items.map(\.date) == ["2026-12-21", "2026-12-22"] && undated.items.allSatisfy { $0.doubts.contains(.guessedWeek) }, "rota without dates asks about the week")

    // MARK: Reading mistakes
    one(read("Dentist January 12 at 1O:3O AM"), .event, "Dentist", "2027-01-12", 630, "letter O read as zero")
    one(read("Seminar January 12, l0:00 AM - ll:00 AM"), .event, "Seminar", "2027-01-12", 600, to: 660, "letter l read as one")
    let wrapped = us.parse(ScanDocument(title: "Monday 9 AM-5 PM, Wednesday 12 PM-8 PM,", lines: [.init(text: "Monday 9 AM-5 PM, Wednesday 12 PM-8 PM,"), .init(text: "Friday 10 \u{410}M-6 PM")])).items
    check(wrapped.map(\.title) == ["Work shift", "Work shift", "Work shift"] && wrapped.last?.start == 600, "wrapped shifts, a look-alike letter, and no heading made of times: \(show(wrapped))")
    check(read("Movie Saturday 7 PM?", "Yes! And brunch Sunday 11 AM").map(\.title) == ["Movie", "Brunch"], "chat words come off the title")
    check(ScheduleParser.repair("Calculus I/") == "Calculus I", "stray slash after a numeral")
    check(ScheduleParser.repair("Hello Olivia, Oct 10") == "Hello Olivia, Oct 10", "ordinary words are left alone")

    // Whatever comes in, nothing crashes and nothing without a real date is ready to add.
    for junk in ["", "—", "///", "Every", "and and and", "12", "Monday Monday Monday 9", String(repeating: "Jan 5 ", count: 60), "from – to 9 AM", "🎉 Jan 5 🎉 7 PM 🎉", "الاثنين 9:00"] {
        for item in read(junk) { check(item.date != nil || item.kind == .classItem || !item.isComplete, "junk stays out: \(junk)") }
    }
}

// The review screen's quick answers, and text the person typed or corrected.
func runScanAnswerTests() {
    let shift = ScheduleItem(kind: .event, title: "Shift", date: "2026-12-23", start: 1380, category: "work", doubts: [.guessedWeek, .ambiguousTime])
    check(ScheduleItem.monday(of: "2026-12-27") == "2026-12-21" && ScheduleItem.monday(of: "2026-12-21") == "2026-12-21", "weeks run Monday to Sunday")
    let moved = shift.moved(toWeekOf: "2026-12-28")
    check(moved.date == "2026-12-30" && !moved.doubts.contains(.guessedWeek) && moved.doubts.contains(.ambiguousTime), "picking a week keeps the weekday and any other doubt")
    check(shift.lasting(minutes: 60).end == 0 && shift.lasting(minutes: 60).overnight, "one hour from 11 PM ends at midnight")
    check(ScheduleItem(kind: .event, title: "A", date: "2026-12-23", category: "personal").lasting(minutes: 60).end == nil, "no start, no made-up end")
    check(shift.settled(.ambiguousTime).doubts == [.guessedWeek], "answering one question leaves the others")

    check(!shift.isSureOfTime && !moved.isSureOfTime && moved.settled(.ambiguousTime).isSureOfTime, "Select all waits until the day and time are certain")

    let typed = ScanDocument(typed: "Team dinner Dec 30, 2026 7 PM - 9 PM\n\n  Biology exam January 14, 2027 9 AM  ")
    check(typed.lines.count == 2, "typed text is read line by line")
    var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
    let found = ScheduleParser(today: cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9))!).parse(typed).items
    check(found.map(\.date) == ["2026-12-30", "2027-01-14"], "typed text gives the same kind of items as a picture")
    check(ScanDocument(title: "Rota", tables: [[[.init(text: "Mon"), .init(text: ""), .init(text: "9-5")]]]).plainText == "Rota\nMon 9-5", "a table becomes text to correct")
    check(ScanDocument(title: "Hello", lines: [.init(text: "Hello"), .init(text: " there ")]).plainText == "Hello\nthere", "the title isn't repeated in the text")
}
