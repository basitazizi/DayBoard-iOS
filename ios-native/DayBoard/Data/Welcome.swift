import Foundation

/// What the welcome screen says when the app opens: a greeting for the time of day, one line about
/// the day that matters most right now, and a card about what's next.
struct WelcomeMessage: Equatable {
    enum Scene: Equatable { case morning, afternoon, evening, night }

    var scene: Scene
    var greeting: String
    /// nil while the day hasn't loaded yet.
    var line: String?
    var cardLabel: String?
    var cardText: String?
    var cardIcon = "clock"

    static func scene(at date: Date) -> Scene {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12: .morning
        case 12..<17: .afternoon
        case 17..<21: .evening
        default: .night
        }
    }
}

extension DataStore {
    /// Picks the most useful thing to say, in this order: something on right now, something
    /// starting within the hour, an exam today or tomorrow, overdue work, a finished day (with
    /// habits still to do or the focus time), then a summary of what's left.
    func welcomeMessage(name: String?, now: Date = .now) -> WelcomeMessage {
        let scene = WelcomeMessage.scene(at: now)
        let hello = switch scene {
        case .morning: "Good morning"
        case .afternoon: "Good afternoon"
        case .evening: "Good evening"
        case .night: "Good night"
        }
        var message = WelcomeMessage(scene: scene, greeting: isBirthday ? "Happy birthday" : hello)
        if let name { message.greeting += ", \(name)" }
        if isBirthday { message.greeting += "!" }
        guard phase == .ready else { return message }

        let today = DayKey.key(now)
        let tomorrow = DayKey.adding(1, to: today)
        let minute = Self.minutes(of: now)
        let todayItems = agenda(on: today)
        let timed = todayItems.filter { $0.start != nil && !$0.done }
        let current = timed.first { $0.start! <= minute && ($0.end ?? $0.start!) > minute }
        let next = timed.first { $0.start! > minute }
        let openWork = todayItems.filter { $0.canComplete && !$0.done }
        let overdue = workItems(now: now).filter { $0.overdue && !$0.done }
        let weekday = DayKey.weekday(now)
        let habitsLeft = habits.filter { $0.isDue(on: weekday) && !isHabitDone($0, on: today) }
        let examToday = exams.first { $0.examDate == today && $0.score == nil }
        let examTomorrow = exams.first { $0.examDate == tomorrow && $0.score == nil }
        let dayDone = !todayItems.isEmpty && openWork.isEmpty && current == nil && next == nil
        let late = scene == .evening || scene == .night
        var usedNext = false

        func at(_ entry: AgendaEntry) -> String { entry.start.map { " at \(DayKey.timeLabel($0))" } ?? "" }
        func examTime(_ exam: ExamItem) -> String { DayKey.minutes(exam.examTime).map { " at \(DayKey.timeLabel($0))" } ?? "" }
        func list(_ names: [String]) -> String {
            names.count <= 1 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
        }

        if let current {
            message.line = "\(current.title) is on now, until \(DayKey.timeLabel(current.end ?? current.start!))."
        } else if let next, next.start! - minute <= 60 {
            let minutes = next.start! - minute
            message.line = "\(next.title) starts in \(minutes) min\(next.detail.isEmpty ? "" : ", \(next.detail)")."
            usedNext = true
        } else if let exam = examToday {
            message.line = "\(exam.title) is today\(examTime(exam)). You've got this."
        } else if let exam = examTomorrow {
            message.line = late ? "\(exam.title) is tomorrow\(examTime(exam)). Get some good sleep."
                                : "\(exam.title) is tomorrow\(examTime(exam)). Time for one more review?"
        } else if let first = overdue.first {
            message.line = "\(first.title) is overdue" + (overdue.count > 1 ? ", and \(overdue.count - 1) more." : ".")
        } else if dayDone {
            if !habitsLeft.isEmpty, scene != .morning {
                message.line = "Day complete. Still time for \(list(habitsLeft.prefix(2).map(\.name)))."
            } else if focusMinutesToday >= 30 {
                message.line = "Day complete. You focused \(Estimates.label(focusMinutesToday)) today."
            } else {
                message.line = "Day complete. Everything's checked off."
            }
        } else if todayItems.isEmpty {
            message.line = late ? "A quiet day. Rest up." : "Nothing planned yet. A good day to get ahead."
        } else if scene == .morning {
            let count = todayItems.count
            message.line = "\(count) thing\(count == 1 ? "" : "s") today" + (next.map { ", first up \($0.title)\(at($0))" } ?? "") + "."
            usedNext = next != nil
        } else if !openWork.isEmpty {
            let left = openWork.reduce(0) { $0 + workMinutes($1) }
            message.line = "\(openWork.count) left today" + (left > 0 ? ", about \(Estimates.label(left)) of work." : ".")
        } else if let next {
            message.line = "Next up: \(next.title)\(at(next))."
            usedNext = true
        } else {
            message.line = "Your board is up to date."
        }

        // The card: tomorrow's first thing at night, what's next during the day, else what's due soon.
        if late, let first = agenda(on: tomorrow).first(where: { $0.start != nil }) {
            message.cardLabel = "Tomorrow starts with"
            message.cardText = "\(first.title)\(at(first))"
            message.cardIcon = "sunrise.fill"
        } else if !late, let next, !usedNext {
            message.cardLabel = "Up next"
            message.cardText = "\(next.title)\(at(next))"
            message.cardIcon = "clock.fill"
        } else if let due = workItems(now: now).first(where: { !$0.done && !$0.overdue && ($0.dueDate ?? "9999") <= DayKey.adding(3, to: today) }) {
            message.cardLabel = "Due soon"
            message.cardText = "\(due.title) · \(due.dueLabel)"
            message.cardIcon = "doc.text.fill"
        }
        return message
    }

    private func workMinutes(_ entry: AgendaEntry) -> Int {
        switch entry.source {
        case let .task(task):
            task.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil } ?? suggestedMinutes(title: task.title, excluding: task.id)
        case let .assignment(item):
            item.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil } ?? suggestedMinutes(title: item.title, type: item.assignmentType, excluding: item.id)
        default:
            0
        }
    }
}
