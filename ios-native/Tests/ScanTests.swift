import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

// Smart Scan checks: the date/time reader, the schedule parser on recorded recognizer output
// (made-up schedules from Tests/ScanTrial/samples, as Phase 0 read them), and the image gate.

func runScanTests() {
    let today = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 9))!
    func c(_ text: String, _ confidence: Float = 1) -> ScanDocument.Cell { .init(text: text, confidence: confidence) }
    func l(_ text: String) -> ScanDocument.Line { .init(text: text) }
    let us = ScheduleParser(today: today, dayFirst: false)

    // MARK: Times
    let r = DateTimeReader(today: today, dayFirst: false)
    check(r.timeRange(in: "9:00-17:00")?.range == .init(start: 540, end: 1020), "24h range")
    check(r.timeRange(in: "22:00-06:00")?.range == .init(start: 1320, end: 360), "overnight range")
    check(r.timeRange(in: "13:00~21:00")?.range == .init(start: 780, end: 1260), "tilde is a dash")
    check(r.timeRange(in: "9:00 AM – 5:00 PM")?.range == .init(start: 540, end: 1020), "12h range")
    check(r.timeRange(in: "10a-2p")?.range == .init(start: 600, end: 840), "short am/pm")
    check(r.timeRange(in: "10-2pm")?.range == .init(start: 600, end: 840), "am/pm from the end time")
    check(r.timeRange(in: "1-3pm")?.range == .init(start: 780, end: 900), "pm shared by both")
    check(r.timeRange(in: "12 PM – 8 PM")?.range == .init(start: 720, end: 1200), "noon")
    check(r.timeRange(in: "0930-1745")?.range == .init(start: 570, end: 1065), "four-digit times")
    check(r.timeRange(in: "9:00-5:00")?.range.ambiguous == true, "9-5 without am/pm is flagged")
    check(r.timeRange(in: "9:00-5:00")?.range == .init(start: 540, end: 1020, ambiguous: true), "9-5 read as 9 AM to 5 PM")
    check(r.timeRange(in: "Score 9-5") == nil, "bare numbers aren't times")
    check(r.timeRange(in: "Rm 204") == nil, "room numbers aren't times")
    check(r.time("8:00 AM")?.minutes == 480, "single time")
    check(r.time("204") == nil, "lone number isn't a time")
    check(r.time("1:00 PM")?.minutes == 780, "1 PM")

    // MARK: Dates
    check(r.date(in: "Mon, Dec 21")?.key == "2026-12-21", "weekday month day")
    check(r.date(in: "Mon, Dec 21")?.doubts.isEmpty == true, "matching weekday has no doubt")
    check(r.date(in: "Tue, Dec 21")?.doubts.contains(.weekdayMismatch) == true, "wrong weekday is flagged")
    check(r.date(in: "21 December 2026")?.key == "2026-12-21", "day month year")
    check(r.date(in: "2027-01-05")?.key == "2027-01-05", "ISO date")
    check(r.date(in: "Jan 5")?.key == "2027-01-05", "no year: nearest is next January")
    check(r.date(in: "21/12/2026")?.key == "2026-12-21", "day > 12 is day-first")
    check(r.date(in: "21/12/2026")?.doubts.isEmpty == true, "unambiguous numeric date")
    check(r.date(in: "03/04")?.doubts.contains(.ambiguousDate) == true, "03/04 is flagged")
    check(r.date(in: "03/04")?.key == "2027-03-04", "US region reads month first")
    check(DateTimeReader(today: today, dayFirst: true).date(in: "03/04")?.key == "2027-04-03", "day-first region")
    check(r.date(in: "Feb 30") == nil, "impossible date")
    check(r.date(in: "Mon 14")?.doubts.contains(.guessedMonth) == true, "Mon 14 with no month is flagged")
    var ctx = r; ctx.contextMonth = 12; ctx.contextYear = 2026
    check(ctx.date(in: "Mon 14")?.key == "2026-12-14", "Mon 14 with the page's month")
    check(ctx.date(in: "Mon 14")?.doubts.isEmpty == true, "context month is not a guess")
    check(DateTimeReader.monthAndYear(in: "Week of 14 December 2026")! == (12, 2026), "month and year from a heading")

    // MARK: Rota (sample 01)
    let rota = ScanDocument(title: "Riverside Cafe - Staff Rota", tables: [[
        ["", "Mon 14", "Tue 15", "Wed 16", "Thu 17", "Fri 18", "Sat 19", "Sun 20"].map { c($0) },
        ["Alex P.", "9:00-17:00", "9:00-17:00", "OFF", "13:00-21:00", "13:00-21:00", "OFF", "OFF"].map { c($0) },
        ["Sam R.", "OFF", "22:00-06:00", "22:00-06:00", "OFF", "OFF", "10:00-18:00", "10:00-18:00"].map { c($0) },
        ["Jordan K.", "7:30-15:30", "OFF", "7:30-15:30", "7:30-15:30", "OFF", "OFF", "12:00-20:00"].map { c($0) },
    ]], lines: [l("Riverside Cafe - Staff Rota"), l("Week of 14 December 2026")])
    let rotaResult = us.parse(rota)
    check(rotaResult.layout == .rota, "rota layout")
    check(rotaResult.groups == ["Alex P.", "Sam R.", "Jordan K."], "rota people")
    check(rotaResult.items.count == 12, "12 shifts, OFF skipped")
    let alex = rotaResult.items.filter { $0.group == "Alex P." }
    check(alex.map(\.date) == ["2026-12-14", "2026-12-15", "2026-12-17", "2026-12-18"], "Alex's dates from the headers")
    check(alex.first?.title == "Shift · Riverside Cafe", "shift title from the page title")
    check(alex.first?.category == "work", "shifts are work")
    let night = rotaResult.items.first { $0.group == "Sam R." && $0.date == "2026-12-15" }
    check(night?.overnight == true && night?.doubts.contains(.overnight) == true, "overnight shift flagged")
    check(night?.minutes == 480, "overnight shift lasts 8 hours")
    check(rotaResult.items.allSatisfy { !$0.selectedByDefault }, "rota items wait until a person is picked")

    // One person's rota: no picker, complete items are ticked.
    let mine = us.parse(ScanDocument(title: "My schedule", tables: [[
        ["", "Mon 14", "Tue 15"].map { c($0) }, ["Me", "9:00-17:00", "OFF"].map { c($0) }]],
        lines: [l("December 2026")]))
    check(mine.groups.isEmpty && mine.items.count == 1 && mine.items[0].selectedByDefault, "single-person rota is ready")
    check(mine.items.first?.title == "Work shift", "generic shift title")

    // Blurry copy with a misread character and one low-confidence cell (sample 05).
    let blurry = us.parse(ScanDocument(title: "Kiverside Cafe - Staff Rota", tables: [[
        ["", "Mon 14", "Tue 15"].map { c($0) }, [c("Alex P."), c("9:00-17:00", 0.45), c("13:00~21:00", 0.2)]]],
        lines: [l("Week of 14 December 2026")]))
    check(blurry.items.count == 2, "blurry rota still read")
    check(blurry.items.last?.doubts.contains(.lowConfidence) == true, "low confidence is flagged")
    check(blurry.items.first?.doubts.contains(.lowConfidence) == false, "Vision's usual 0.3-0.8 scores aren't flagged")

    // Vision sometimes joins a cell's lines: the room still comes off the end, a plain title doesn't lose words.
    let joined = ScheduleParser.classParts("BIO 101\nLecture Sci 120")
    check(joined.code == "BIO 101" && joined.title == "Lecture" && joined.room == "Sci 120", "trailing room split off")
    let plain = ScheduleParser.classParts("ENG 105\nWriting Lab")
    check(plain.title == "Writing Lab" && plain.room.isEmpty, "room word without a number stays in the title")

    // MARK: Timetable (samples 02/04)
    let tt = ScanDocument(title: "Spring 2027 Class Schedule", tables: [[
        ["Time", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday"].map { c($0) },
        ["8:00 AM", "", "MATH 221\nCalculus II\nRm 204", "", "MATH 221\nCalculus II\nRm 204", ""].map { c($0) },
        ["10:00 AM", "CS 210\nData Structures\nHall B", "", "CS 210\nData Structures\nHall B", "", "CS 210 Lab\nLab 3"].map { c($0) },
        ["1:00 PM", "BIO 101\nLecture Sci 120", "ENG 105\nWriting\nRm 12", "BIO 101\nLecture\nSci 120", "ENG 105\nWriting\nRm 12", ""].map { c($0) },
        ["3:00 PM", "", "", "Office hours\nCS 210", "", ""].map { c($0) },
    ]])
    let ttResult = us.parse(tt)
    check(ttResult.layout == .timetable, "timetable layout")
    let math = ttResult.items.first { $0.courseCode == "MATH 221" }
    check(math?.kind == .classItem && math?.weekdays == [2, 4], "MATH 221 on Tue and Thu, merged")
    check(math?.title == "Calculus II" && math?.location == "Rm 204", "class name and room")
    check(math?.start == 480 && math?.end == 600 && math?.doubts.contains(.endFromNextRow) == true, "end from the next row, flagged")
    let cs = ttResult.items.first { $0.courseCode == "CS 210" && $0.title == "Data Structures" }
    check(cs?.weekdays == [1, 3] && cs?.location == "Hall B", "CS 210 Mon and Wed")
    check(ttResult.items.contains { $0.courseCode == "CS 210" && $0.title == "Lab" && $0.weekdays == [5] && $0.location == "Lab 3" }, "CS 210 Lab on Friday")
    let office = ttResult.items.first { $0.title == "Office hours" }
    check(office?.end == nil && office?.problems.contains(.missingEnd) == true, "last row has no end time: left empty")
    check(ttResult.items.allSatisfy { !$0.selectedByDefault }, "guessed end times keep classes unticked")

    // Timetable whose rows carry their own time ranges: nothing guessed.
    let ranged = us.parse(ScanDocument(tables: [[
        ["", "Mon", "Wed"].map { c($0) }, ["10:00-11:15", "CS 210\nHall B", "CS 210\nHall B"].map { c($0) }]]))
    check(ranged.items.count == 1 && ranged.items[0].weekdays == [1, 3] && ranged.items[0].selectedByDefault, "ranged timetable is ready")

    // MARK: Shift list (sample 03)
    let shifts = us.parse(ScanDocument(title: "My Shifts", lines: [
        "My Shifts", "December 2026", "Mon, Dec 21", "9:00 AM - 5:00 PM", "Front desk • Store #42",
        "Wed, Dec 23", "2:30 PM - 10:00 PM", "Stockroom", "Fri, Dec 25", "Day off",
        "Sat, Dec 26", "10:00 PM - 6:00 AM", "Overnight • Store #42", "Tue, Dec 29 12 PM - 8 PM", "Front desk",
    ].map(l)))
    check(shifts.layout == .list, "list layout")
    check(shifts.items.map(\.date) == ["2026-12-21", "2026-12-23", "2026-12-26", "2026-12-29"], "four shifts, day off skipped")
    check(shifts.items.first?.title == "Front desk • Store #42", "title from the line under the time")
    check(shifts.items.last?.start == 720 && shifts.items.last?.title == "Front desk", "date and time on one line")
    check(shifts.items[2].overnight, "overnight list shift")
    check(shifts.items[0].category == "work", "shift list is work")

    // MARK: Appointment and exam (sample 06)
    let appt = us.parse(ScanDocument(title: "Clinique Dentaire - Confirmation", lines: [
        "Clinique Dentaire - Confirmation", "Rendez-vous : 21/12/2026 à 14:30 - 15:15", "Appointment: 21/12/2026, 14:30-15:15",
        "Location: 12 Rue Victor, Suite 3", "Exam reminder: CHEM 110 Final 03/04 09:00-11:00 Gym A",
    ].map(l)))
    check(appt.items.count == 2, "appointment written twice counts once, plus the exam")
    check(appt.items.first?.date == "2026-12-21" && appt.items.first?.start == 870 && appt.items.first?.end == 915, "appointment time")
    check(appt.items.first?.category == "appointment", "appointment category")
    check(appt.items.last?.doubts.contains(.ambiguousDate) == true && appt.items.last?.selectedByDefault == false, "03/04 exam is unticked")

    // MARK: No schedule (sample 07) and size limits
    let grocery = us.parse(ScanDocument(title: "Grocery list", tables: [[
        [c(""), c("Grocery list")], [c(""), c("• Oat milk")], [c("• Rice"), c("")]]],
        lines: ["Grocery list", "• Oat milk", "• Bananas"].map(l)))
    check(grocery.layout == .none && grocery.items.isEmpty, "a list with no dates or times finds nothing")
    let huge = ScanDocument(lines: [l(String(repeating: "Mon, Dec 21 9:00 AM - 5:00 PM ", count: 400))])
    check(us.parse(huge).items.isEmpty, "over 10,000 characters is refused")

    // MARK: Validation and cleaning
    var item = ScheduleItem(kind: .event, title: "  Shift\u{0}\u{202E} at\n the cafe  ", date: "2026-12-21", start: 540, end: 1020, category: "work")
    check(ScanText.clean(item.title, limit: 200) == "Shift at the cafe", "control and direction characters removed")
    check(item.problems.isEmpty, "valid item")
    item.date = "2026-02-30"; check(item.problems.contains(.badDate), "impossible date rejected")
    item.date = nil; check(item.problems.contains(.missingDate), "missing date")
    item.date = "2026-12-21"; item.end = 542; check(item.problems.contains(.badDuration), "3-minute event rejected")
    item.end = 1020; item.title = String(repeating: "a", count: 201); check(item.problems.contains(.titleTooLong), "long title rejected")
    check(ScheduleParser.classParts("<script>alert(1)</script>\nRm 1").title == "<script>alert(1)</script>", "text is kept as plain text, never run")

    // MARK: Image gate
    func png(_ w: Int, _ h: Int, type: UTType = .png, frames: Int = 1) -> Data {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let image = ctx.makeImage()!
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, frames, nil)!
        for _ in 0..<frames { CGImageDestinationAddImage(dest, image, nil) }
        CGImageDestinationFinalize(dest)
        return data as Data
    }
    func failure(_ data: Data) -> ImageGate.Failure? {
        do { _ = try ImageGate.prepare(data); return nil } catch { return error as? ImageGate.Failure }
    }
    let small = png(1200, 800)
    check((try? ImageGate.prepare(small))?.width == 1200, "normal PNG accepted at its size")
    check((try? ImageGate.prepare(png(4000, 3000)))?.width == 2560, "large picture is shrunk to 2,560 px")
    check((try? ImageGate.prepare(png(900, 600, type: .jpeg))) != nil, "JPEG accepted")
    check(failure(png(5000, 4100)) == .tooManyPixels, "over 20 megapixels refused before decoding")
    check(failure(png(300, 200, type: .gif, frames: 3)) == .unsupported, "GIF refused")
    check(failure(png(300, 200, type: .tiff)) == .unsupported, "TIFF refused")
    var mp4 = Data([0, 0, 0, 0x18] + Array("ftypmp42".utf8)); mp4.append(Data(count: 2000))
    check(failure(mp4) == .unsupported, "a video named .jpg is refused")
    check(failure(Data("<svg xmlns='http://www.w3.org/2000/svg'></svg>".utf8)) == .unsupported, "SVG refused")
    check(failure(Data([0x50, 0x4B, 0x03, 0x04] + Array(repeating: 0, count: 100))) == .unsupported, "ZIP refused")
    check(failure(Data("%PDF-1.7\n".utf8) + Data(count: 100)) == .unsupported, "PDF refused")
    check(failure(Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 0, count: 60))) == .unreadable, "broken JPEG refused")
    check(failure(small.prefix(small.count / 2)) == .unreadable, "cut-off PNG refused")
    var big = Data([0xFF, 0xD8, 0xFF, 0xE0]); big.append(Data(count: ScanLimits.maxFileBytes))
    check(failure(big) == .tooLarge, "over 10 MB refused")
    check(ImageGate.rotateClockwise(try! ImageGate.prepare(small)).map { ($0.width, $0.height) }! == (800, 1200), "rotate turns the picture")
    check(ImageGate.crop(try! ImageGate.prepare(small), to: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5))?.width == 600, "crop keeps the middle")
}
