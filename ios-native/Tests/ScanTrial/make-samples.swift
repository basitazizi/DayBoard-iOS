import AppKit
// Draws made-up schedule images for the Smart Scan trial. No real data.
let out = CommandLine.arguments[1]
func save(_ name: String, w: Int, h: Int, rotate: CGFloat = 0, blur: Bool = false, _ draw: () -> Void) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)   // top-left origin
    if rotate != 0 { ctx.translateBy(x: CGFloat(w)/2, y: CGFloat(h)/2); ctx.rotate(by: rotate * .pi / 180); ctx.translateBy(x: -CGFloat(w)/2, y: -CGFloat(h)/2) }
    NSColor(white: 0.97, alpha: 1).setFill(); NSRect(x: -200, y: -200, width: w + 400, height: h + 400).fill()
    draw()
    NSGraphicsContext.restoreGraphicsState()
    var cg = rep.cgImage!
    if blur, let f = CIFilter(name: "CIGaussianBlur", parameters: [kCIInputImageKey: CIImage(cgImage: cg), kCIInputRadiusKey: 1.6]),
       let o = f.outputImage { cg = CIContext().createCGImage(o, from: CIImage(cgImage: cg).extent)! }
    let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
func text(_ s: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 22, bold: Bool = false, color: NSColor = .black) {
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState(); ctx.translateBy(x: x, y: y + size); ctx.scaleBy(x: 1, y: -1)
    (s as NSString).draw(at: .zero, withAttributes: [.font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size), .foregroundColor: color])
    ctx.restoreGState()
}
func grid(x: CGFloat, y: CGFloat, cols: [CGFloat], rowH: CGFloat, rows: [[String]], lines: Bool = true, header: Bool = true) {
    var cy = y
    for (r, row) in rows.enumerated() {
        var cx = x
        if lines && header && r == 0 { NSColor(white: 0.88, alpha: 1).setFill(); NSRect(x: x, y: cy, width: cols.reduce(0,+), height: rowH).fill() }
        for (c, cell) in row.enumerated() {
            let parts = cell.split(separator: "\n").map(String.init)
            for (i, p) in parts.enumerated() { text(p, cx + 10, cy + 8 + CGFloat(i) * 22, size: parts.count > 1 ? 17 : 20, bold: header && (r == 0 || c == 0)) }
            if lines { NSColor.gray.setStroke(); NSBezierPath(rect: NSRect(x: cx, y: cy, width: cols[c], height: rowH)).stroke() }
            cx += cols[c]
        }
        cy += rowH
    }
}
let days = ["", "Mon 14", "Tue 15", "Wed 16", "Thu 17", "Fri 18", "Sat 19", "Sun 20"]
let rota: [[String]] = [days,
    ["Alex P.", "9:00-17:00", "9:00-17:00", "OFF", "13:00-21:00", "13:00-21:00", "OFF", "OFF"],
    ["Sam R.", "OFF", "22:00-06:00", "22:00-06:00", "OFF", "OFF", "10:00-18:00", "10:00-18:00"],
    ["Jordan K.", "7:30-15:30", "OFF", "7:30-15:30", "7:30-15:30", "OFF", "OFF", "12:00-20:00"]]
func drawRota() {
    text("Riverside Cafe - Staff Rota", 40, 30, size: 30, bold: true)
    text("Week of 14 December 2026", 40, 72, size: 20, color: .darkGray)
    grid(x: 40, y: 120, cols: [150] + Array(repeating: 145, count: 7), rowH: 56, rows: rota)
}
save("01-rota-grid", w: 1240, h: 380, drawRota)
save("05-rota-rotated-blurry", w: 1240, h: 380, rotate: 4, blur: true, drawRota)

let tt: [[String]] = [["Time", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday"],
    ["8:00 AM", "", "MATH 221\nCalculus II\nRm 204", "", "MATH 221\nCalculus II\nRm 204", ""],
    ["10:00 AM", "CS 210\nData Structures\nHall B", "", "CS 210\nData Structures\nHall B", "", "CS 210 Lab\nLab 3"],
    ["1:00 PM", "BIO 101\nLecture\nSci 120", "ENG 105\nWriting\nRm 12", "BIO 101\nLecture\nSci 120", "ENG 105\nWriting\nRm 12", ""],
    ["3:00 PM", "", "", "Office hours\nCS 210", "", ""]]
save("02-timetable-grid", w: 1100, h: 560) {
    text("Spring 2027 Class Schedule", 40, 30, size: 30, bold: true)
    grid(x: 40, y: 90, cols: [130, 186, 186, 186, 186, 146], rowH: 88, rows: tt)
}
save("04-timetable-no-lines", w: 1100, h: 560) {
    text("My classes", 40, 30, size: 30, bold: true)
    grid(x: 40, y: 90, cols: [130, 186, 186, 186, 186, 146], rowH: 88, rows: tt, lines: false)
}
save("03-shift-list-phone", w: 750, h: 1100) {
    text("My Shifts", 40, 60, size: 40, bold: true)
    text("December 2026", 40, 120, size: 22, color: .gray)
    let items = [("Mon, Dec 21", "9:00 AM – 5:00 PM", "Front desk · Store #42"),
                 ("Wed, Dec 23", "2:30 PM – 10:00 PM", "Stockroom"),
                 ("Fri, Dec 25", "Day off", ""),
                 ("Sat, Dec 26", "10:00 PM – 6:00 AM", "Overnight · Store #42"),
                 ("Tue, Dec 29", "12 PM – 8 PM", "Front desk")]
    for (i, it) in items.enumerated() {
        let y = 190 + CGFloat(i) * 170
        NSColor.white.setFill(); NSBezierPath(roundedRect: NSRect(x: 30, y: y, width: 690, height: 150), xRadius: 18, yRadius: 18).fill()
        text(it.0, 60, y + 20, size: 26, bold: true); text(it.1, 60, y + 62, size: 24); text(it.2, 60, y + 102, size: 20, color: .gray)
    }
}
save("06-regional-24h", w: 900, h: 420) {
    text("Clinique Dentaire - Confirmation", 40, 30, size: 28, bold: true)
    text("Rendez-vous : 21/12/2026 à 14:30 - 15:15", 40, 100, size: 24)
    text("Appointment: 21/12/2026, 14:30–15:15", 40, 150, size: 24)
    text("Location: 12 Rue Victor, Suite 3", 40, 200, size: 24)
    text("Exam reminder: CHEM 110 Final  03/04  09:00-11:00  Gym A", 40, 280, size: 24)
}
save("07-no-schedule", w: 900, h: 500) {
    text("Grocery list", 40, 30, size: 30, bold: true)
    for (i, s) in ["Oat milk", "Bananas", "Coffee beans", "Rice", "Spinach", "Dish soap"].enumerated() { text("• \(s)", 60, 100 + CGFloat(i) * 50, size: 24) }
}
// Phase 2: deadlines under course headings, an exam table and a month calendar (all made up).
save("08-deadlines-list", w: 900, h: 1000) {
    text("Spring 2027 — Upcoming deadlines", 40, 40, size: 32, bold: true)
    let lines: [(String, Bool)] = [
        ("CS 210 — Data Structures", true),
        ("Lab 3 report due Mar 6 at 11:59 PM", false),
        ("Quiz 4 — Mar 10", false),
        ("Midterm 1 — Mar 3, 10:00 AM", false),
        ("Course: World History", true),
        ("Essay 2 due Mar 12", false),
        ("BIO 101", true),
        ("Problem set 6 due Mar 9 at 5:00 PM", false),
        ("Final exam May 12 at 9:00 AM", false),
    ]
    var y: CGFloat = 120
    for (line, heading) in lines {
        if heading { y += 24 }
        text(line, heading ? 40 : 70, y, size: heading ? 28 : 24, bold: heading)
        y += heading ? 56 : 50
    }
}
save("09-exam-table", w: 1100, h: 420) {
    text("Exam schedule", 40, 30, size: 30, bold: true)
    grid(x: 40, y: 100, cols: [220, 200, 180, 170, 220], rowH: 64, rows: [
        ["Exam", "Course", "Date", "Time", "Room"],
        ["Midterm 1", "CS 210", "Mar 5", "10:00 AM", "Hall B"],
        ["Final Exam", "MATH 221", "May 10", "9:00 AM", "Gym"],
        ["Final Exam", "History", "May 14", "1:00 PM", "Rm 12"],
    ])
}
save("10-month-calendar", w: 1260, h: 820) {
    text("March 2027", 40, 30, size: 34, bold: true)
    grid(x: 40, y: 100, cols: Array(repeating: 168, count: 7), rowH: 130, rows: [
        ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
        ["28", "1", "2", "3\nMidterm 1 CS 210\n10:00 AM", "4", "5", "6\nLab 3 report\ndue 11:59 PM"],
        ["7", "8", "9\nCareer talk\n2:00 PM - 3:00 PM", "10", "11", "12", "13"],
        ["14", "15", "16\nBIO 101 Quiz 2", "17", "18", "19", "20"],
        ["21", "22", "23", "24", "25", "26", "27"],
    ])
}
print("ok")

// Pages with no table: a flyer, an email, a chat, a short shift text and a notice on its side (all made up).
save("11-flyer", w: 900, h: 1200) {
    NSColor(red: 0.12, green: 0.2, blue: 0.45, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 900, height: 1200).fill()
    text("ENGINEERING CLUB PRESENTS", 180, 100, size: 26, color: .white)
    text("Student Engineering", 90, 220, size: 72, bold: true, color: .white)
    text("Conference", 230, 320, size: 72, bold: true, color: .white)
    text("February 12", 290, 560, size: 50, bold: true, color: .yellow)
    text("9 AM – 4 PM", 310, 640, size: 44, color: .yellow)
    text("Student Union", 310, 800, size: 38, color: .white)
    text("Free lunch for everyone", 270, 1040, size: 28, color: .white)
}
save("12-email", w: 1000, h: 760) {
    let lines = ["From: Riverside Clinic", "Sent: Monday, December 21, 2026 9:04 AM", "Subject: Appointment confirmed", "", "Hi Jordan,", "",
                 "Your appointment with Dr. Lee is confirmed for Tuesday,", "January 12 at 2:30 PM at Riverside Clinic.", "Please arrive 10 minutes early.", "", "See you soon,", "The front desk"]
    for (i, line) in lines.enumerated() { text(line, 50, 40 + CGFloat(i) * 54, size: 28) }
}
save("13-chat", w: 750, h: 700) {
    for (i, m) in [("Hey! Movie Saturday 7 PM?", false), ("Yes! And brunch Sunday 11 AM", true), ("Perfect, see you there", false)].enumerated() {
        let y = 80 + CGFloat(i) * 160
        (m.1 ? NSColor.systemBlue : NSColor(white: 0.88, alpha: 1)).setFill()
        NSBezierPath(roundedRect: NSRect(x: m.1 ? 170 : 40, y: y, width: 540, height: 100), xRadius: 36, yRadius: 36).fill()
        text(m.0, m.1 ? 200 : 70, y + 32, size: 30, color: m.1 ? .white : .black)
    }
}
save("14-shift-text", w: 1000, h: 300) {
    text("Monday 9 AM–5 PM, Wednesday 12 PM–8 PM,", 40, 80, size: 32)
    text("Friday 10 AM–6 PM", 40, 140, size: 32)
}
save("15-exam-notice-sideways", w: 700, h: 700, rotate: 90) {
    text("Final exam on December 28", 80, 260, size: 38)
    text("at 10 AM in Room 204.", 80, 330, size: 38)
}
save("16-deadlines-sentence", w: 1000, h: 300) {
    text("Project proposal due January 20. Final", 40, 80, size: 34)
    text("presentation February 15.", 40, 140, size: 34)
}
save("17-class-rows", w: 1100, h: 420) {
    text("Spring schedule", 40, 30, size: 30, bold: true)
    grid(x: 40, y: 100, cols: [360, 160, 320, 160], rowH: 64, rows: [["Course", "Days", "Time", "Room"], ["CS 210 Data Structures", "Mon, Wed", "10:00 AM - 11:15 AM", "Hall B"],
        ["BIO 101 Biology", "TTh", "1:00 PM - 2:15 PM", "Sci 120"], ["ENG 105 Writing", "Friday", "9:00 AM - 11:50 AM", "Rm 12"]])
}
