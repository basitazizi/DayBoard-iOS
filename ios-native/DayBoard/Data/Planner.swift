import Foundation

// Ports of the web app's day logic (lib/agenda.ts, lib/work.ts, lib/planner.ts, lib/brief.ts),
// so Today shows the same plan, the same "up next" and the same brief on every device.

/// A task or an assignment, shown as one kind of thing in lists.
struct WorkItem: Identifiable, Hashable {
    enum Kind: Hashable { case task(TaskItem), assignment(AssignmentItem) }
    let kind: Kind
    let id: String
    let title: String
    let detail: String
    let dueDate: String?
    let dueLabel: String
    let overdue: Bool
    let dueToday: Bool
    let done: Bool
    let estimatedMinutes: Int
    let score: Double
    let imported: Bool
    var dueTime: String? = nil
    var inProgress = false
    var progress: Double = 0
    var steps: [TaskStep] = []
    var courseLabel = ""
    var tone: Tone = .neutral
    var urgency: Tone = .neutral
    var reason = ""
    /// When it was checked off, for listing the most recently finished first.
    var finishedAt: Date?

    var isTask: Bool { if case .task = kind { return true }; return false }
}

struct UpNext {
    let entry: AgendaEntry
    let startsIn: Int
    let happeningNow: Bool
    let tomorrow: Bool

    var countdown: String {
        if startsIn <= 0 { return "now" }
        if startsIn < 60 { return "\(startsIn) min" }
        let rest = startsIn % 60
        return rest == 0 ? "\(startsIn / 60)h" : "\(startsIn / 60)h \(rest)m"
    }
}

struct FreeTime {
    let start: Int
    let minutes: Int
    let title: String
    var taskID: String? = nil
    var end: Int { start + minutes }
}

extension DataStore {
    private static let dayStart = 8 * 60
    private static let dayEnd = 21 * 60

    func course(_ id: String?) -> CourseItem? {
        guard let id else { return nil }
        return courses.first { $0.id == id }
    }

    /// A class's colour: the one saved for it, else one handed out in order (same as the web).
    func tone(of course: CourseItem) -> Tone {
        let index = courses.firstIndex(of: course) ?? 0
        return Tone(course.color, fallback: Tone.courseTones[index % Tone.courseTones.count])
    }

    func courseTone(_ id: String?, fallback: Tone) -> Tone {
        course(id).map { tone(of: $0) } ?? fallback
    }

    static func categoryTone(_ category: String?) -> Tone {
        switch category {
        case "school": .blue
        case "personal": .accent
        case "gym": .green
        case "study": .amber
        case "appointment", "deadline": .rose
        case "social": .teal
        default: .neutral
        }
    }

    private func isLegacyDuplicate(_ title: String, _ day: String?) -> Bool {
        let needle = title.lowercased()
        return tasks.contains { $0.dueDate == day && $0.title.lowercased().contains(needle) && ($0.description ?? "").lowercased().contains("created from") }
    }

    /// Everything on one day, in the order a person would meet it, with the iPhone calendars they chose.
    /// For showing inside the app. Anything seen outside it (reminders, widgets) uses `ownAgenda` or `glanceAgenda`.
    func agenda(on day: String) -> [AgendaEntry] {
        let own = ownAgenda(on: day)
        let pieces = PhoneCalendars.shared.pieces(on: day)
        guard !pieces.isEmpty else { return own }
        let known = own.map { PhoneEvents.Known(title: $0.title, start: $0.start, due: $0.due) }
        let phone = pieces.filter { !PhoneEvents.isDuplicate($0, of: known) }.map { piece in
            AgendaEntry(id: "phone-\(piece.event.id)-\(day)", kind: .event, source: .phone(piece.event), title: piece.event.title,
                        start: piece.start, end: piece.end, due: nil, allDay: piece.allDay,
                        detail: [piece.event.calendarName, piece.event.location].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                        done: false, tone: .neutral)
        }
        return (own + phone).sorted { ($0.sortMinute, $0.title) < ($1.sortMinute, $1.title) }
    }

    /// For widgets and Live Activities, which other people can see on a locked phone.
    func glanceAgenda(on day: String) -> [AgendaEntry] {
        PhoneCalendars.shared.showsInWidgets ? agenda(on: day) : ownAgenda(on: day)
    }

    /// Takes up time, so it counts for free time and clashes.
    func isBusy(_ entry: AgendaEntry) -> Bool {
        entry.phoneEvent.map { $0.busy && PhoneCalendars.shared.countsAsBusy } ?? true
    }

    /// "Overlaps Study group by 30 min", by entry id.
    func clashes(in entries: [AgendaEntry]) -> [String: String] {
        guard entries.contains(where: { $0.phoneEvent != nil }) else { return [:] }
        let slots = entries.compactMap { entry -> PhoneEvents.Slot? in
            guard !entry.allDay, !entry.done, isBusy(entry), let start = entry.start, let end = entry.end else { return nil }
            return .init(id: entry.id, title: entry.title, start: start, end: end, phone: entry.phoneEvent != nil)
        }
        return PhoneEvents.clashes(slots).mapValues { "Overlaps \($0.title) by \(Estimates.label($0.minutes))" }
    }

    /// What's on the DayBoard itself, without the iPhone's calendars.
    func ownAgenda(on day: String) -> [AgendaEntry] {
        var items: [AgendaEntry] = []
        let weekday = DayKey.date(day).map { DayKey.weekday($0) } ?? 0

        for event in events where event.occurs(on: day) {
            let study = event.category == "study" || event.isPlanned
            let allDay = event.allDay == true
            items.append(AgendaEntry(
                id: "event-\(event.id)-\(day)", kind: study ? .study : .event, source: .event(event), title: event.title,
                start: allDay ? nil : DayKey.minutes(event.startTime), end: allDay ? nil : DayKey.minutes(event.endTime), due: nil,
                allDay: allDay, detail: event.location?.nonEmpty ?? event.description?.nonEmpty ?? "", done: false,
                planned: event.isPlanned, imported: event.isImported,
                tone: courseTone(tasks.first { $0.id == event.linkedTaskId }?.courseId, fallback: Self.categoryTone(event.category))))
        }

        for course in courses where course.startTime != nil && course.endTime != nil && course.weekdays.contains(weekday) {
            let room = course.room.flatMap { $0 == "TBA" ? nil : $0.nonEmpty }
            items.append(AgendaEntry(
                id: "class-\(course.id)-\(day)", kind: .classTime, source: .course(course), title: course.name,
                start: DayKey.minutes(course.startTime), end: DayKey.minutes(course.endTime), due: nil,
                allDay: false, detail: room ?? course.code, done: false, tone: tone(of: course)))
        }

        for exam in exams where exam.examDate == day {
            let start = DayKey.minutes(exam.examTime)
            items.append(AgendaEntry(
                id: "exam-\(exam.id)", kind: .exam, source: .exam(exam), title: exam.title,
                start: start, end: start.map { min($0 + 90, 24 * 60 - 1) }, due: nil,
                allDay: false, detail: course(exam.courseId)?.name ?? "Exam", done: exam.score != nil, imported: exam.isImported, tone: .amber))
        }

        for task in tasks where task.dueDate == day {
            items.append(AgendaEntry(
                id: "task-\(task.id)", kind: .task, source: .task(task), title: task.title,
                start: nil, end: nil, due: DayKey.minutes(task.dueTime),
                allDay: false, detail: course(task.courseId)?.name ?? task.category ?? "", done: task.isDone,
                tone: courseTone(task.courseId, fallback: .accent)))
        }

        for assignment in assignments where assignment.dueDate == day && !isLegacyDuplicate(assignment.title, day) {
            items.append(AgendaEntry(
                id: "assignment-\(assignment.id)", kind: .assignment, source: .assignment(assignment), title: assignment.title,
                start: nil, end: nil, due: DayKey.minutes(assignment.dueTime),
                allDay: false, detail: course(assignment.courseId)?.name ?? "Assignment", done: assignment.isDone, imported: assignment.isImported,
                tone: courseTone(assignment.courseId, fallback: .accent)))
        }

        return items.sorted { ($0.sortMinute, $0.title) < ($1.sortMinute, $1.title) }
    }

    /// The next timed thing: something in progress, else the next start today, else the first one tomorrow.
    func upNext(now: Date = .now) -> UpNext? {
        let today = DayKey.key(now)
        let current = Self.minutes(of: now)
        let timed = agenda(on: today).filter { $0.start != nil && !$0.done }
        if let active = timed.first(where: { $0.start! <= current && ($0.end ?? $0.start!) > current }) {
            return UpNext(entry: active, startsIn: active.start! - current, happeningNow: true, tomorrow: false)
        }
        if let later = timed.first(where: { $0.start! > current }) {
            return UpNext(entry: later, startsIn: later.start! - current, happeningNow: false, tomorrow: false)
        }
        if let next = agenda(on: DayKey.adding(1, to: today)).first(where: { $0.start != nil }) {
            return UpNext(entry: next, startsIn: 24 * 60 - current + next.start!, happeningNow: false, tomorrow: true)
        }
        return nil
    }

    /// All open and finished work, most pressing first (web lib/work.ts `getWorkItems`).
    func workItems(now: Date = .now) -> [WorkItem] {
        let today = DayKey.key(now)
        var items: [WorkItem] = []

        for task in tasks {
            let distance = task.dueDate.map { Self.distance($0, from: today) }
            let done = task.isDone
            let steps = task.steps ?? []
            let course = course(task.courseId)
            var item = WorkItem(
                kind: .task(task), id: task.id, title: task.title,
                detail: Self.describe(task),
                dueDate: task.dueDate, dueLabel: done ? "Done" : Self.dueLabel(task.dueDate, task.dueTime, today: today),
                overdue: !done && (distance ?? 0) < 0, dueToday: distance == 0, done: done,
                estimatedMinutes: task.estimatedMinutes ?? 0,
                score: Self.priorityScore(priority: task.priority, status: task.status, distance: distance), imported: false)
            item.dueTime = task.dueTime
            item.finishedAt = done ? DoneTimes.parse(task.completedAt) : nil
            item.inProgress = task.status == "in_progress"
            item.steps = steps
            item.progress = done ? 1 : steps.isEmpty ? Double(task.progressPercent ?? 0) / 100 : Double(steps.filter(\.done).count) / Double(steps.count)
            item.courseLabel = course?.name ?? task.category ?? "Personal"
            item.tone = course.map { tone(of: $0) } ?? .neutral
            item.urgency = Self.urgency(distance, done)
            item.reason = Self.reason(status: task.status, priority: task.priority, distance: distance,
                                      remaining: max((task.estimatedMinutes ?? 0) - (task.actualMinutes ?? 0), 0))
            items.append(item)
        }

        for assignment in assignments where !isLegacyDuplicate(assignment.title, assignment.dueDate) {
            let distance = assignment.dueDate.map { Self.distance($0, from: today) }
            let done = assignment.isDone
            let heavy = (assignment.gradeWeight ?? 0) >= 15 || (assignment.difficulty ?? 0) >= 4
            let status = assignment.status == "in_progress" ? "in_progress" : assignment.status == "not_started" ? "not_started" : "completed"
            let doneLabel = assignment.score.map { "Graded \(Self.number($0))%" } ?? "Submitted"
            let steps = assignment.steps ?? []
            let course = course(assignment.courseId)
            let type = assignment.assignmentType ?? "homework"
            let detail = [type == "other" ? "" : type.capitalized,
                          assignment.gradeWeight.map { "\(Self.number($0))% of grade" } ?? "",
                          (assignment.estimatedMinutes ?? 0) > 0 ? "\(assignment.estimatedMinutes!) min" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
            var item = WorkItem(
                kind: .assignment(assignment), id: assignment.id, title: assignment.title,
                detail: detail,
                dueDate: assignment.dueDate, dueLabel: done ? doneLabel : Self.dueLabel(assignment.dueDate, assignment.dueTime, today: today),
                overdue: !done && (distance ?? 0) < 0, dueToday: distance == 0, done: done,
                estimatedMinutes: assignment.estimatedMinutes ?? 0,
                score: Self.priorityScore(priority: heavy ? "high" : "medium", status: status, distance: distance) + min((assignment.gradeWeight ?? 0) * 2, 40),
                imported: assignment.isImported)
            item.dueTime = assignment.dueTime
            item.finishedAt = done ? DoneTimes.date(for: assignment.id) ?? DoneTimes.parse(assignment.updatedAt) : nil
            item.inProgress = assignment.status == "in_progress"
            item.steps = steps
            item.progress = done ? 1 : !steps.isEmpty ? Double(steps.filter(\.done).count) / Double(steps.count) : item.inProgress ? 0.5 : 0
            item.courseLabel = course?.name ?? "School"
            item.tone = course.map { tone(of: $0) } ?? .neutral
            item.urgency = Self.urgency(distance, done)
            item.reason = Self.reason(status: status, priority: heavy ? "high" : "medium", distance: distance,
                                      remaining: max((assignment.estimatedMinutes ?? 0) - (assignment.actualMinutes ?? 0), 0))
            items.append(item)
        }

        return items.sorted { a, b in
            if a.done != b.done { return !a.done }
            if a.score != b.score { return a.score > b.score }
            return (a.dueDate ?? "9999-12-31") < (b.dueDate ?? "9999-12-31")
        }
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(format: "%.1f", value)
    }

    private static func describe(_ task: TaskItem) -> String {
        let steps = task.steps ?? []
        if !steps.isEmpty { return "\(steps.filter(\.done).count) of \(steps.count) steps" }
        if let minutes = task.estimatedMinutes, minutes > 0 {
            return minutes >= 60 ? "About \(number((Double(minutes) / 60 * 10).rounded() / 10))h" : "About \(minutes) min"
        }
        return task.description?.nonEmpty ?? ""
    }

    private static func urgency(_ distance: Int?, _ done: Bool) -> Tone {
        guard !done, let distance else { return .neutral }
        if distance <= 0 { return .rose }
        if distance <= 2 { return .amber }
        return .green
    }

    /// The web's `getTaskPriority(...).reason`.
    private static func reason(status: String?, priority: String?, distance: Int?, remaining: Int) -> String {
        let d = distance ?? 30
        if status == "completed" { return "Completed" }
        if status == "in_progress" { return "Currently in progress" }
        if d < 0 || status == "overdue" { return "Overdue" }
        if d == 0 && remaining >= 75 { return "Due today with significant work remaining" }
        if d <= 1 && priority == "critical" { return "Critical and due soon" }
        if d <= 1 || priority == "high" { return "Needs attention soon" }
        return "Flexible"
    }

    /// The best remaining opening today, paired with the most pressing piece of open work.
    func freeTime(now: Date = .now) -> FreeTime? {
        let today = DayKey.key(now)
        let from = Self.roundUp(Self.minutes(of: now) + 15)
        guard from < Self.dayEnd - 30 else { return nil }
        let slots = freeSlots(on: today, from: max(from, Self.dayStart), minLength: 40)
        guard let slot = slots.max(by: { $0.1 - $0.0 < $1.1 - $1.0 }) else { return nil }

        let scheduled = Set(agenda(on: today).compactMap { entry -> String? in
            if case let .event(event) = entry.source { return event.linkedTaskId }
            return nil
        })
        guard let work = workItems(now: now).first(where: { !$0.done && !($0.isTask && scheduled.contains($0.id)) }) else { return nil }
        let minutes = min(slot.1 - slot.0, max(30, min(work.estimatedMinutes > 0 ? work.estimatedMinutes : 45, 90)))
        return FreeTime(start: slot.0, minutes: minutes, title: work.title, taskID: work.isTask ? work.id : nil)
    }

    func freeSlots(on day: String, from: Int, to: Int = dayEnd, minLength: Int, extra: [(String, Int, Int)] = [],
                   agenda entries: [AgendaEntry]? = nil) -> [(Int, Int)] {
        let buffer = 10
        var busy = (entries ?? agenda(on: day)).compactMap { entry -> (Int, Int)? in
            guard isBusy(entry), let start = entry.start, let end = entry.end else { return nil }
            return (start - buffer, end + buffer)
        }
        busy += extra.filter { $0.0 == day }.map { ($0.1 - buffer, $0.2 + buffer) }
        busy.sort { $0.0 < $1.0 }
        var slots: [(Int, Int)] = []
        var cursor = from
        for (start, end) in busy {
            if start - cursor >= minLength { slots.append((cursor, min(start, to))) }
            cursor = max(cursor, end)
            if cursor >= to { break }
        }
        if to - cursor >= minLength { slots.append((cursor, to)) }
        return slots.filter { $0.1 - $0.0 >= minLength }
    }

    /// Spreads study sessions across the days before a deadline, avoiding what's already on the calendar
    /// (web lib/planner.ts `planStudySessions`). Returns (day, start, end) in minutes.
    func planStudySessions(dueDate: String, totalMinutes: Int, sessionMinutes: Int = 50, maxSessions: Int = 4, now: Date = .now) -> [(String, Int, Int)] {
        let today = DayKey.key(now)
        let daysUntil = Self.distance(dueDate, from: today)
        guard daysUntil >= 0 else { return [] }
        let wanted = max(1, min(maxSessions, Int((Double(totalMinutes) / Double(sessionMinutes)).rounded(.up))))
        let candidates = (0..<max(daysUntil, 1)).map { DayKey.adding($0, to: today) }
        let count = min(wanted, candidates.count)
        var days: [String] = []
        for index in 0..<count {
            let pick = Int(((Double(index) + 0.5) * Double(candidates.count) / Double(count) - 0.5).rounded())
            let day = candidates[min(candidates.count - 1, max(0, pick))]
            if !days.contains(day) { days.append(day) }
        }
        var planned: [(String, Int, Int)] = []
        for day in days {
            let from = day == today ? max(Self.dayStart, Self.roundUp(Self.minutes(of: now) + 30)) : Self.dayStart
            let slots = freeSlots(on: day, from: from, minLength: sessionMinutes, extra: planned)
            guard !slots.isEmpty else { continue }
            let preferredStart = 16 * 60
            let preferred = slots.first { $0.1 - max($0.0, preferredStart) >= sessionMinutes }
            let chosen = preferred ?? slots[0]
            let start = Self.roundUp(preferred != nil ? max(chosen.0, preferredStart) : chosen.0)
            planned.append(start + sessionMinutes > chosen.1 ? (day, chosen.0, chosen.0 + sessionMinutes) : (day, start, start + sessionMinutes))
        }
        return planned
    }

    /// A sensible first breakdown for a large piece of work (web `defaultSteps`).
    static func defaultSteps(for title: String, totalMinutes: Int) -> [TaskStep] {
        let lower = title.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { lower.range(of: "\\b\($0)\\b", options: .regularExpression) != nil } }
        func part(_ share: Double) -> Int { max(15, Int((Double(totalMinutes) * share / 5).rounded()) * 5) }
        if has(["exam", "midterm", "final", "test", "quiz"]) {
            return [TaskStep(title: "Review notes and key concepts", minutes: part(0.3)), TaskStep(title: "Work through practice problems", minutes: part(0.4)), TaskStep(title: "Timed past paper, then fix weak spots", minutes: part(0.3))]
        }
        if has(["essay", "paper", "report"]) {
            return [TaskStep(title: "Research and outline", minutes: part(0.25)), TaskStep(title: "Write the first draft", minutes: part(0.5)), TaskStep(title: "Revise and proofread", minutes: part(0.25))]
        }
        if has(["project"]) {
            return [TaskStep(title: "Plan the pieces", minutes: part(0.2)), TaskStep(title: "Build the main part", minutes: part(0.55)), TaskStep(title: "Test, polish and submit", minutes: part(0.25))]
        }
        if has(["lab"]) {
            return [TaskStep(title: "Organise data and results", minutes: part(0.35)), TaskStep(title: "Write up method and analysis", minutes: part(0.45)), TaskStep(title: "Check and submit", minutes: part(0.2))]
        }
        guard totalMinutes >= 90 else { return [] }
        let chunks = min(4, Int((Double(totalMinutes) / 50).rounded(.up)))
        return (0..<chunks).map { TaskStep(title: "Part \($0 + 1) of \(chunks)", minutes: Int((Double(totalMinutes) / Double(chunks) / 5).rounded()) * 5) }
    }

    /// A few sentences on what matters right now. Text wrapped in ** is shown bold.
    func brief(now: Date = .now) -> [String] {
        let today = DayKey.key(now)
        let current = Self.minutes(of: now)
        var sentences: [String] = []
        let work = workItems(now: now).filter { !$0.done }

        let overdue = work.filter(\.overdue)
        if let first = overdue.first {
            sentences.append("**\(overdue.count) overdue item\(overdue.count == 1 ? "" : "s")** to clear first, starting with \(first.title).")
        }
        let dueToday = work.filter(\.dueToday)
        if dueToday.count == 1 {
            sentences.append("**\(dueToday[0].title)** is due \(dueToday[0].dueLabel.lowercased()).")
        } else if dueToday.count > 1 {
            sentences.append("**\(dueToday.count) things are due today**, including \(dueToday[0].title).")
        }

        if let exam = exams.filter({ $0.examDate >= today && $0.score == nil }).min(by: { $0.examDate < $1.examDate }) {
            let days = Self.distance(exam.examDate, from: today)
            if days <= 10 {
                let sessions = events.filter { $0.category == "study" && $0.eventDate >= today && $0.eventDate <= exam.examDate }.count
                let when = days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days"
                sentences.append("**\(exam.title) is \(when)**\(sessions > 0 ? ", with \(sessions) study session\(sessions == 1 ? "" : "s") planned" : "").")
            }
        }

        let remaining = agenda(on: today).filter { ($0.start ?? -1) > current && !$0.done }
        if !remaining.isEmpty, sentences.count < 3 {
            sentences.append("\(remaining.count) more thing\(remaining.count == 1 ? "" : "s") on your schedule today.")
        }
        if let free = freeTime(now: now), sentences.count < 3 {
            sentences.append("You're free from **\(DayKey.timeLabel(free.start))**, a good window for \(free.title).")
        }
        let weekday = DayKey.weekday(now)
        let habitsLeft = habits.filter { $0.isDue(on: weekday) && !isHabitDone($0, on: today) }.count
        if habitsLeft > 0, sentences.count < 3 {
            sentences.append("\(habitsLeft) habit\(habitsLeft == 1 ? "" : "s") left to check in.")
        }

        if sentences.isEmpty {
            let anything = !(tasks.isEmpty && events.isEmpty && assignments.isEmpty && exams.isEmpty && habits.isEmpty)
            return [anything ? "Nothing urgent right now. A good moment to get ahead on something small."
                             : "Add your classes and a few tasks, and DayBoard will show what matters each day."]
        }
        return Array(sentences.prefix(3))
    }

    /// Deadlines and exams in the next two weeks (after today).
    func comingUp(now: Date = .now) -> [AgendaEntry] {
        let today = DayKey.key(now)
        return (1...14).flatMap { offset -> [AgendaEntry] in
            let day = DayKey.adding(offset, to: today)
            return agenda(on: day).filter { [.task, .assignment, .exam].contains($0.kind) && !$0.done }
                .map { AgendaEntry(id: $0.id, kind: $0.kind, source: $0.source, title: $0.title, start: $0.start, end: $0.end, due: $0.due,
                                   allDay: $0.allDay, detail: DayKey.relativeLabel(day), done: $0.done, planned: $0.planned, imported: $0.imported) }
        }
    }

    var pinnedNote: NoteItem? {
        notes.first { $0.pinned == true } ?? notes.max { ($0.updatedAt ?? "") < ($1.updatedAt ?? "") }
    }

    // MARK: Helpers

    static func minutes(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    static func distance(_ day: String, from today: String) -> Int {
        guard let a = DayKey.date(today), let b = DayKey.date(day) else { return 0 }
        return DayKey.days(from: a, to: b)
    }

    static func roundUp(_ minutes: Int, step: Int = 15) -> Int { (minutes + step - 1) / step * step }

    private static func priorityScore(priority: String?, status: String?, distance: Int?) -> Double {
        let manual: Double = switch priority { case "low": 10; case "high": 50; case "critical": 80; default: 25 }
        let d = distance ?? 30
        let deadline: Double = d < 0 ? 100 : d == 0 ? 70 : d == 1 ? 50 : d <= 3 ? 30 : d <= 7 ? 15 : 0
        let statusBonus: Double = status == "in_progress" ? 35 : status == "paused" ? 20 : 0
        let overdueBonus: Double = (status == "overdue" || d < 0) ? 100 : 0
        return manual + deadline + statusBonus + overdueBonus
    }

    static func dueLabel(_ day: String?, _ time: String?, today: String) -> String {
        guard let day else { return "No date" }
        let distance = distance(day, from: today)
        let timeText = DayKey.minutes(time).map { " \(DayKey.timeLabel($0))" } ?? ""
        if distance < 0 { return distance == -1 ? "Yesterday" : "\(-distance) days late" }
        if distance == 0 { return (time ?? "") >= "18:00" ? "Tonight\(timeText)" : "Today\(timeText)" }
        if distance == 1 { return "Tomorrow\(timeText)" }
        if distance < 7, let date = DayKey.date(day) { return date.formatted(.dateTime.weekday(.abbreviated)) + timeText }
        return DayKey.relativeLabel(day)
    }
}

extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
