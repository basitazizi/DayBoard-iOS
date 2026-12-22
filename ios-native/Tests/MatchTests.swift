import Foundation

// Smart Scan matching: labelled cases against a made-up board (docs/SMART_SCAN_MATCHING.md §9).
// The rule that matters most: "Already added" and confident course links must never be wrong,
// because a wrong one would hide a real item or file it under the wrong course.

func runMatchTests() {
    typealias Course = BoardSnapshot.Course
    typealias Work = BoardSnapshot.Work
    let board = BoardSnapshot(
        courses: [
            Course(id: "cs250", code: "CS 250", name: "Computer Organization", weekdays: [1, 3], start: 600, end: 675, room: "Eng 101"),
            Course(id: "calc1", code: "MATH 151", name: "Calculus I", weekdays: [1, 3, 5], start: 480, end: 530, room: "Rm 204"),
            Course(id: "calc2", code: "MATH 152", name: "Calculus II", weekdays: [2, 4], start: 480, end: 600, room: "Rm 204"),
            Course(id: "bio", code: "BIO 101", name: "Biology", weekdays: [1, 3, 5], start: 600, end: 675, room: "Hall 204"),
            Course(id: "cs210", code: "CS 210", name: "Data Structures", weekdays: [1, 3], start: 600, end: 780, room: "Hall B"),
            Course(id: "eng", code: "ENG 105", name: "Writing", weekdays: [2, 4], start: 780, end: 900, room: "Rm 12"),
            Course(id: "chem", code: "CHEM 201", name: "Organic Chemistry", weekdays: [2, 4], start: 540, end: 615, room: "Sci 3"),
            Course(id: "psy", code: "PSY 100", name: "Introduction to Psychology", weekdays: [5], start: 660, end: 750),
            Course(id: "hist", code: "HIS 210", name: "World History", weekdays: [2], start: 900, end: 975),
        ],
        work: [
            Work(id: "a1", kind: .assignment, title: "Lab 3 report", courseID: "cs250", date: "2027-03-06", start: 1439, canvas: true),
            Work(id: "a2", kind: .assignment, title: "Quiz 4", courseID: "cs250", date: "2027-03-10", canvas: true),
            Work(id: "a3", kind: .assignment, title: "Problem Set 5", courseID: "calc2", date: "2027-02-20"),
            Work(id: "a4", kind: .assignment, title: "Essay draft", courseID: "eng", date: "2027-02-14", canvas: true, hidden: true),
            Work(id: "a5", kind: .assignment, title: "Homework", courseID: "bio", date: "2027-02-02"),
            Work(id: "a6", kind: .assignment, title: "Reading response", courseID: "psy", date: "2027-02-03"),
            Work(id: "e1", kind: .exam, title: "Midterm 1", courseID: "cs250", date: "2027-03-03", start: 600),
            Work(id: "e2", kind: .exam, title: "Final Exam", courseID: "chem", date: "2027-05-10", start: 540),
            Work(id: "v1", kind: .event, title: "Dentist", date: "2027-01-12", start: 870, end: 930, location: "Smile Clinic"),
            Work(id: "v2", kind: .event, title: "Shift · Riverside Cafe", date: "2026-12-19", start: 600, end: 1080),
            Work(id: "v3", kind: .event, title: "Career fair", date: "2027-02-10", start: 660, end: 840),
        ],
        aliases: ["orgo": "chem"])
    let m = ScanMatcher(board: board)

    // MARK: Text
    check(MatchText.canonicalCode("CS 250") == "CS250", "code with a space")
    check(MatchText.canonicalCode("cs-250") == "CS250", "code with a dash, lower case")
    check(MatchText.canonicalCode("CS 25O") == "CS250", "O read for 0 in the number")
    check(MatchText.canonicalCode("MATH 22l") == "MATH221", "l read for 1 in the number")
    check(MatchText.canonicalCode("Computer Organization") == nil, "a name is not a code")
    check(MatchText.tokens("Calculus II") == ["calculus", "2"], "roman numeral after a word")
    check(MatchText.tokens("Quiz3") == ["quiz", "3"], "number stuck to a word")
    check(MatchText.similarity("Quiz 3", "Quiz 4") < 0.85, "different numbers are not alike")
    check(MatchText.similarity("Lab 3 Report", "lab 3 report") == 1, "case doesn't matter")
    check(MatchText.similarity("Organizaton", "Organization") > 0.9, "a small misspelling still matches")
    check(MatchText.isGeneric("Homework") && MatchText.isGeneric("Reading response") && !MatchText.isGeneric("Homework 4"), "generic names")
    check(ScanMatcher.examType("CS 250 Midterm 2") == "midterm 2" && ScanMatcher.examType("Final Exam") == "final", "exam types")

    // MARK: Courses
    func course(_ label: String, code: String = "") -> CourseMatch { m.matchCourse(label: label, code: code) }
    check(course("CS250").courseID == "cs250" && course("CS250").isConfident, "CS250")
    check(course("CS 250").courseID == "cs250", "CS 250")
    check(course("cs-250").courseID == "cs250", "cs-250")
    check(course("CS 25O").courseID == "cs250", "CS 25O (OCR)")
    check(course("Computer Organization").courseID == "cs250" && course("Computer Organization").isConfident, "full name")
    check(course("Computer Organisation").courseID == "cs250" && !course("Computer Organisation").isConfident, "near spelling is medium")
    check(course("Comp Org").courseID == "cs250" && course("Comp Org").strength == .medium, "abbreviation is medium")
    check(course("CS 250 — Computer Organization").courseID == "cs250" && course("CS 250 — Computer Organization").isConfident, "code and name agree")
    check(course("Calculus").isAmbiguous && Set(course("Calculus").candidates) == ["calc1", "calc2"], "two Calculus courses: ask")
    do {
        let shared = BoardSnapshot(courses: [Course(id: "lec", code: "BIO 101", name: "Lecture"), Course(id: "bio", code: "BIO 101", name: "Biology")],
                                   work: [], aliases: ["bio101": "bio"])
        let m = ScanMatcher(board: shared)
        check(m.matchCourse(label: "BIO 101", code: "BIO 101").courseID == "bio", "remembered choice for a shared code")
        check(m.matchCourse(label: "BIO101", code: "").courseID == "bio", "remembered code, written differently")
        let spaced = ScanMatcher(board: BoardSnapshot(courses: shared.courses, work: [], aliases: ["bio 101": "lec"]))
        check(spaced.matchCourse(label: "BIO101", code: "").courseID == "lec", "remembered as \"BIO 101\"")
        check(MatchText.spacedCode("BIO101") == "BIO 101" && MatchText.spacedCode("CS250A") == "CS 250A", "code shown with a space")
        check(m.matchCourse(label: "BIO 101 Lecture", code: "BIO 101").courseID == "lec", "a name on the page beats the remembered code")
        check(ScanMatcher(board: BoardSnapshot(courses: shared.courses, work: [])).matchCourse(label: "BIO 101", code: "BIO 101").isAmbiguous, "shared code without a choice: ask")
    }
    check(course("MATH 152").courseID == "calc2", "code picks Calculus II")
    check(course("Calculus II").courseID == "calc2" && course("Calculus II").isConfident, "name picks Calculus II")
    check(course("Calc II").courseID == "calc2", "Calc II")
    check(course("Calc I").courseID == "calc1", "Calc I")
    check(course("Orgo").courseID == "chem" && course("Orgo").strength == .certain, "confirmed alias")
    check(course("Intro to Psych").courseID == "psy" && !course("Intro to Psych").isConfident, "short name is medium")
    check(course("History").courseID == "hist" && !course("History").isConfident, "part of a name is medium")
    check(course("Physics 101").courseID == nil && course("Physics 101").named && !course("Physics 101").isAmbiguous, "unknown course")
    check(course("Data Structures", code: "CS 250").isAmbiguous, "code and name disagree: ask")
    check(!course("").named, "nothing named")

    // MARK: Items
    func item(_ kind: ScheduleItem.Kind, _ title: String, course label: String = "", date: String? = nil, days: [Int] = [],
              start: Int? = nil, end: Int? = nil, room: String = "") -> ScheduleItem {
        var i = ScheduleItem(kind: kind, title: title, date: date, weekdays: days, start: start, end: end, location: room,
                             category: kind == .event ? "other" : "school")
        i.courseLabel = label
        i.courseCode = ScheduleParser.code(in: label) ?? ""
        return i
    }
    var counts: [ScanReview.Group: Int] = [:]
    var wrongAlready = 0
    func expect(_ i: ScheduleItem, _ group: ScanReview.Group, existing: String? = nil, course: String? = nil, _ name: String, line: Int = #line) {
        let r = m.check(i)
        counts[r.group, default: 0] += 1
        if r.group == .alreadyAdded && group != .alreadyAdded { wrongAlready += 1 }
        var ok = r.group == group
        if let existing { ok = ok && r.existing?.id == existing }
        if let course { ok = ok && r.course.courseID == course }
        if !ok { print("   got \(r.group) existing=\(r.existing?.id ?? "-") course=\(r.course.courseID ?? "-") notes=\(r.notes)") }
        check(ok, name, line: line)
    }

    // Assignments
    expect(item(.assignment, "Lab 3 report", course: "CS 250", date: "2027-03-06", start: 1439), .alreadyAdded, existing: "a1", course: "cs250", "same Canvas assignment")
    expect(item(.assignment, "Lab 3 Report", course: "CS 250", date: "2027-03-09"), .possibleUpdate, existing: "a1", "Canvas deadline moved")
    expect(item(.assignment, "Lab 4 report", course: "CS 250", date: "2027-03-06"), .newItem, "Lab 4 isn't Lab 3")
    expect(item(.assignment, "Lab 3 report", course: "CS 250", date: "2027-06-06"), .needsReview, "three months apart: not a move, but worth a look")
    expect(item(.assignment, "Problem Set 5", course: "Calculus", date: "2027-02-25"), .needsReview, "course not settled: never an update")
    expect(item(.assignment, "Quiz 3", course: "CS 250", date: "2027-03-10"), .newItem, "Quiz 3 isn't Quiz 4")
    expect(item(.assignment, "Quiz 4", course: "CS 250", date: "2027-03-10"), .alreadyAdded, existing: "a2", "Quiz 4 again")
    expect(item(.assignment, "Essay draft", course: "ENG 105", date: "2027-02-14"), .alreadyAdded, existing: "a4", "hidden Canvas item stays hidden")
    expect(item(.assignment, "Essay draft", course: "ENG 105", date: "2027-02-16"), .alreadyAdded, existing: "a4", "hidden item is never offered as an update")
    expect(item(.assignment, "Homework", course: "BIO 101", date: "2027-02-09"), .newItem, "generic name on another day is new")
    expect(item(.assignment, "Homework", course: "BIO 101", date: "2027-02-02"), .alreadyAdded, existing: "a5", "generic name on the same day")
    expect(item(.assignment, "Problem Set 5", course: "Calculus II", date: "2027-02-20"), .alreadyAdded, existing: "a3", "by course name")
    expect(item(.assignment, "Problem Set 5", course: "Calculus", date: "2027-02-20"), .alreadyAdded, existing: "a3", "ambiguous course, still a duplicate")
    expect(item(.assignment, "Problem Set 6", course: "MATH 152", date: "2027-02-27"), .newItem, course: "calc2", "next problem set")
    expect(item(.assignment, "Problem set 5", course: "MATH 151", date: "2027-02-20"), .newItem, course: "calc1", "same name, other course")
    expect(item(.assignment, "Midterm 1 study guide", course: "CS 250", date: "2027-03-03"), .newItem, "an assignment isn't the exam")
    expect(item(.assignment, "Lab 5", course: "Comp Org", date: "2027-03-20"), .needsReview, course: "cs250", "course by abbreviation needs a look")
    expect(item(.assignment, "Lab 5", course: "Orgo", date: "2027-03-20"), .newItem, course: "chem", "confirmed alias is confident")
    expect(item(.assignment, "Lab 1", course: "Physics 101", date: "2027-03-20"), .needsReview, "unknown course needs a choice")
    expect(item(.assignment, "Read chapter 4", date: "2027-03-20"), .newItem, "no course named")
    expect(item(.assignment, "Lab 6", course: "Calculus", date: "2027-03-20"), .needsReview, "ambiguous course needs a choice")
    check(m.check(item(.assignment, "Lab 6", course: "Calculus", date: "2027-03-20")).needsCourseChoice, "course picker shown")
    expect(item(.assignment, "Lab 7", date: nil), .needsReview, "missing date")

    // Exams
    expect(item(.exam, "Midterm 1", course: "CS 250", date: "2027-03-03", start: 600), .alreadyAdded, existing: "e1", "same exam")
    expect(item(.exam, "Midterm 1", course: "CS 250", date: "2027-03-05", start: 600), .possibleUpdate, existing: "e1", "exam moved")
    expect(item(.exam, "Midterm 1", course: "CS 250", date: "2027-03-03", start: 660), .possibleUpdate, existing: "e1", "exam time changed")
    expect(item(.exam, "Midterm 2", course: "CS 250", date: "2027-03-31"), .newItem, "second midterm")
    expect(item(.exam, "Final", course: "CHEM 201", date: "2027-05-10"), .alreadyAdded, existing: "e2", "Final = Final Exam, same course")
    expect(item(.exam, "Final Exam", course: "CHEM 201", date: "2027-05-12"), .possibleUpdate, existing: "e2", "final moved")
    expect(item(.exam, "Final", course: "BIO 101", date: "2027-05-10"), .newItem, "another course's final")

    // Events
    expect(item(.event, "Dentist", date: "2027-01-12", start: 870, end: 930), .alreadyAdded, existing: "v1", "same appointment")
    expect(item(.event, "Dentist appointment", date: "2027-01-12", start: 875, end: 930), .alreadyAdded, existing: "v1", "near title, near time")
    expect(item(.event, "Dentist", date: "2027-01-12", start: 960, end: 1020), .possibleUpdate, existing: "v1", "appointment moved")
    expect(item(.event, "Dentist", date: "2027-01-19", start: 870, end: 930), .newItem, "another appointment")
    expect(item(.event, "Dentist", date: "2027-01-12", start: 870, end: 930, room: "Downtown Dental"), .possibleUpdate, existing: "v1", "place changed")
    expect(item(.event, "Shift · Riverside Cafe", date: "2026-12-19", start: 600, end: 1080), .alreadyAdded, existing: "v2", "same shift")
    expect(item(.event, "Shift · Riverside Cafe", date: "2026-12-20", start: 600, end: 1080), .newItem, "next day's shift")
    expect(item(.event, "Team meeting", date: "2027-02-10", start: 660, end: 720), .newItem, "same start, different thing")

    // Classes
    expect(item(.classItem, "Data Structures", course: "CS 210", days: [1, 3], start: 600, end: 780, room: "Hall B"), .alreadyAdded, existing: "cs210", "same class")
    expect(item(.classItem, "Data Structures", course: "CS 210", days: [1, 3, 5], start: 600, end: 780, room: "Hall B"), .possibleUpdate, existing: "cs210", "a day added")
    expect(item(.classItem, "Lab", course: "CS 210", days: [5], start: 600, end: 780, room: "Lab 3"), .newItem, "lab shares the code, isn't the lecture")
    expect(item(.classItem, "Writing", course: "ENG 105", days: [2, 4], start: 780, end: 900, room: "Rm 14"), .possibleUpdate, existing: "eng", "room changed")
    expect(item(.classItem, "Calculus", days: [2], start: 480, end: 600), .needsReview, "which Calculus?")
    expect(item(.classItem, "Robotics", course: "ROB 300", days: [2], start: 480, end: 600), .newItem, "a new class")

    // Within one page
    let twice = [item(.event, "Book club", date: "2027-02-01", start: 1080, end: 1140), item(.event, "Book club", date: "2027-02-01", start: 1080, end: 1140)]
    let twiceReview = m.review(twice)
    check(twiceReview[twice[0].id]?.group == .newItem && twiceReview[twice[1].id]?.group == .alreadyAdded, "listed twice on one page")
    let weekly = [item(.assignment, "Reading response", course: "PSY 100", date: "2027-02-10"), item(.assignment, "Reading response", course: "PSY 100", date: "2027-02-17")]
    let weeklyReview = m.review(weekly)
    check(weekly.allSatisfy { weeklyReview[$0.id]?.group == .newItem || weeklyReview[$0.id]?.group == .needsReview }, "weekly items aren't updates of last week's")

    // MARK: Parsing assignment lists, headings, tables and calendars into the matcher
    let today = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
    let parser = ScheduleParser(today: today, dayFirst: false)
    func l(_ text: String) -> ScanDocument.Line { .init(text: text) }
    let list = parser.parse(ScanDocument(title: "Spring 2027 deadlines", lines: [
        l("CS 250 — Computer Organization"),
        l("Lab 3 report due Mar 6 at 11:59 PM"),
        l("Quiz 4 — Mar 10"),
        l("Midterm 1 Mar 3 10:00 AM"),
        l("MATH 152 Calculus II"),
        l("Problem Set 5 due Feb 20"),
        l("Office hours moved Feb 22 2:00 PM - 3:00 PM"),
        l("Study group Feb 23 at 4 PM"),
    ]))
    let kinds = list.items.map(\.kind)
    check(kinds == [.assignment, .assignment, .exam, .assignment, .event, .event], "list kinds: \(kinds)")
    if list.items.count == 6 {
        check(list.items[0].title == "Lab 3 report" && list.items[0].start == 1439 && list.items[0].courseCode == "CS 250", "assignment under a heading")
        check(list.items[1].assignmentType == "quiz" && list.items[1].start == nil, "quiz with no time")
        check(list.items[2].title == "Midterm 1" && list.items[2].start == 600, "exam with a time")
        check(list.items[3].courseCode == "MATH 152", "second heading")
        let reviewed = m.review(list.items)
        check(list.items.prefix(4).allSatisfy { reviewed[$0.id]?.group == .alreadyAdded }, "a re-scanned deadline page adds nothing twice")
        check(reviewed[list.items[4].id]?.group == .newItem, "a new timed event is new")
        check(list.items[5].start == 960 && list.items[5].end == nil && reviewed[list.items[5].id]?.group == .needsReview, "no end time: needs review, nothing invented")
    }

    func c(_ text: String) -> ScanDocument.Cell { .init(text: text) }
    let table = parser.parse(ScanDocument(title: "Assignments", tables: [[
        ["Assignment", "Course", "Due"].map(c),
        ["Lab 3 report", "CS 250", "Mar 6, 11:59 PM"].map(c),
        ["Essay 2", "ENG 105", "Mar 12"].map(c),
        ["Final Exam", "CHEM 201", "May 10 9:00 AM"].map(c),
    ]]))
    check(table.items.map(\.kind) == [.assignment, .assignment, .exam], "table kinds")
    check(table.items.first?.courseCode == "CS 250" && table.items.first?.start == 1439, "table course and time")
    let tableReview = m.review(table.items)
    check(table.items.count == 3 && tableReview[table.items[0].id]?.group == .alreadyAdded && tableReview[table.items[1].id]?.group == .needsReview
          && tableReview[table.items[2].id]?.group == .alreadyAdded, "table rows matched, and a guessed year waits for a look")

    let month = parser.parse(ScanDocument(title: "March 2027", tables: [[
        ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].map(c),
        ["28", "1", "2", "3\nMidterm 1 CS 250 10:00 AM", "4", "5", "6\nLab 3 report due 11:59 PM"].map(c),
        ["7", "8", "9\nCareer talk 2:00 PM - 3:00 PM", "10", "11", "12", "13"].map(c),
        ["14", "15", "16", "17", "18", "19", "20"].map(c),
    ]]))
    check(month.layout == .calendar && month.items.count == 3, "month calendar items: \(month.items.map(\.title))")
    if month.items.count == 3 {
        check(month.items[0].kind == .exam && month.items[0].date == "2027-03-03" && month.items[0].start == 600, "calendar exam")
        check(month.items[1].kind == .assignment && month.items[1].date == "2027-03-06" && month.items[1].start == 1439, "calendar deadline")
        check(month.items[2].kind == .event && month.items[2].date == "2027-03-09" && month.items[2].end == 900, "calendar event")
    }

    // The reader missed the 1st and 2nd, and the numbers on the 3rd and 6th.
    let gappy = parser.parse(ScanDocument(title: "March 2027", tables: [[
        ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].map(c),
        ["28", "", "", "Midterm 1 CS 250 10:00 AM", "4", "5", "Lab 3 report due 11:59 PM"].map(c),
        ["7", "8", "9\nCareer talk 2:00 PM - 3:00 PM", "10", "11", "12", "13"].map(c),
        ["14", "15", "16", "17", "18", "19", "20"].map(c),
    ]]))
    check(gappy.items.map { $0.date ?? "-" } == ["2027-03-03", "2027-03-06", "2027-03-09"], "calendar with missing numbers: \(gappy.items.map { $0.date ?? "-" })")
    check(gappy.items.first?.doubts.contains(.dateFromPosition) == true && gappy.items.last?.doubts.contains(.dateFromPosition) == false, "position dates flagged")

    // MARK: Accuracy summary
    check(wrongAlready == 0, "no item wrongly called Already Added")
    let summary = ScanReview.Group.allCases.map { "\($0): \(counts[$0] ?? 0)" }.joined(separator: ", ")
    print("   matching cases → \(summary)")
}
