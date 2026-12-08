import SwiftUI
import Charts

/// Insights (web components/pages/insights.tsx + lib/findings.ts): a few numbers, a focus chart,
/// open work by class, and plain-language findings that are always backed by your own data.
struct InsightsView: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @State private var range = 7
    @State private var sessions: [FocusRecord] = []
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Segmented(selection: $range, options: [(7, "7 days"), (30, "30 days")])
                stats
                focusChart
                byClass
                findingsCard
            }
            .padding(16)
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Insights")
        .navigationSubtitle("Your last \(range) days")
        .task {
            sessions = await FocusHistory.load(userID: store.userID, days: 60)
            loaded = true
        }
    }

    // MARK: Numbers

    private var since: String { DayKey.adding(-(range - 1), to: DayKey.today) }

    private var focusMinutes: Int {
        sessions.filter { DayKey.key($0.startedAt) >= since }.reduce(0) { $0 + $1.focusedSeconds } / 60
    }

    private var finished: [TaskItem] {
        store.tasks.filter { $0.isDone && ($0.completedAt.map { String($0.prefix(10)) } ?? "") >= since }
    }

    private var onTimeRate: Int? {
        let dated = finished.filter { $0.dueDate != nil }
        guard !dated.isEmpty else { return nil }
        let onTime = dated.filter { task in
            guard let done = task.completedAt.flatMap { FocusHistory.parse($0) }, let due = task.dueDate else { return true }
            return DayKey.key(done) <= due
        }
        return Int(Double(onTime.count) / Double(dated.count) * 100)
    }

    private var stats: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            stat("Focus time", TodayWidget.duration(focusMinutes), icon: "timer", tone: .accent)
            stat("Tasks finished", "\(finished.count)", icon: "checkmark.circle", tone: .green)
            stat("On time", onTimeRate.map { "\($0)%" } ?? "–", icon: "clock", tone: .blue)
            stat("Habit consistency", store.habits.isEmpty ? "–" : "\(Int(store.consistency(days: range) * 100))%", icon: "target", tone: .teal)
        }
    }

    private func stat(_ title: String, _ value: String, icon: String, tone: Tone) -> some View {
        DBCard {
            IconTile(systemName: icon, tone: tone, size: 34)
            Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().padding(.top, 10)
                .contentTransition(.numericText())
            Text(title).font(.caption).foregroundStyle(Color.ink2)
        }
    }

    // MARK: Focus chart

    private var series: [(day: String, minutes: Int)] {
        (0..<range).reversed().map { offset in
            let day = DayKey.adding(-offset, to: DayKey.today)
            return (day, sessions.filter { DayKey.key($0.startedAt) == day }.reduce(0) { $0 + $1.focusedSeconds } / 60)
        }
    }

    private var focusChart: some View {
        DBCard {
            CardHeader(title: "Focus") {
                Button("Start") { router.open(.focus) }.buttonStyle(SoftButtonStyle(small: true))
            }
            if focusMinutes == 0 {
                Text(loaded ? "No focus sessions in this range yet. Finished sessions show up here." : "Loading…")
                    .font(.subheadline).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                Chart(series, id: \.day) { point in
                    BarMark(x: .value("Day", DayKey.date(point.day) ?? .now, unit: .day), y: .value("Minutes", point.minutes))
                        .foregroundStyle(point.day == DayKey.today ? palette.accent : palette.accent.opacity(0.45))
                        .clipShape(.rect(cornerRadius: 4))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : 7)) { _ in
                        AxisValueLabel(format: range == 7 ? .dateTime.weekday(.narrow) : .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 160)
            }
        }
    }

    // MARK: By class

    private var byClass: some View {
        let open = store.workItems().filter { !$0.done }
        let groups = store.courses.map { course in (course, open.filter { item in
            if case let .assignment(a) = item.kind { return a.courseId == course.id }
            if case let .task(t) = item.kind { return t.courseId == course.id }
            return false
        }) }.filter { !$0.1.isEmpty }
        let maxCount = groups.map(\.1.count).max() ?? 1
        return Group {
            if !groups.isEmpty {
                DBCard {
                    CardHeader(title: "Open work by class")
                    VStack(spacing: 12) {
                        ForEach(groups, id: \.0.id) { course, items in
                            let tone = store.tone(of: course)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(course.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    if let grade = store.grade(course) { Chip(text: "\(DataStore.number(grade))%", tone: tone) }
                                    Text("\(items.count) open" + { let m = items.reduce(0) { $0 + $1.estimatedMinutes }; return m > 0 ? " · \(TodayWidget.duration(m))" : "" }())
                                        .font(.caption).foregroundStyle(Color.ink2)
                                }
                                ToneProgress(value: Double(items.count) / Double(maxCount), tone: tone, height: 8)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: Findings

    private var findingsCard: some View {
        let findings = store.findings(sessions: sessions)
        return DBCard(ai: true) {
            CardHeader(title: "What we noticed")
            if findings.isEmpty {
                Text("Nothing stands out right now. As you use DayBoard, patterns in your week show up here.")
                    .font(.subheadline).foregroundStyle(Color.ink2)
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(findings) { finding in
                        HStack(alignment: .top, spacing: 12) {
                            IconTile(systemName: finding.icon, tone: finding.tone, size: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(finding.title).font(.subheadline.weight(.semibold))
                                Text(finding.body).font(.subheadline).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
                                if let action = finding.action {
                                    Button(action.label) { go(action.target) }
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent).padding(.top, 2)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func go(_ target: Finding.Target) {
        switch target {
        case .tasks: router.tab = .tasks
        case .calendar: router.tab = .calendar
        case let .tool(tool): router.morePath = [tool]
        }
    }
}

struct Finding: Identifiable {
    enum Target { case tasks, calendar, tool(Router.Tool) }
    let id: String
    let tone: Tone
    let icon: String
    let title: String
    let body: String
    var action: (label: String, target: Target)?
}

extension DataStore {
    /// Weighted course grade from scored work (web getCourseGrade).
    func grade(_ course: CourseItem) -> Double? {
        let scored = assignments.filter { $0.courseId == course.id && $0.score != nil }.map { ($0.score!, $0.gradeWeight) }
            + exams.filter { $0.courseId == course.id && $0.score != nil }.map { ($0.score!, $0.gradeWeight) }
        guard !scored.isEmpty else { return nil }
        let weight = { (w: Double?) in (w ?? 0) > 0 ? w! : 5 }
        let total = scored.reduce(0) { $0 + weight($1.1) }
        return (scored.reduce(0) { $0 + $1.0 * weight($1.1) } / total * 10).rounded() / 10
    }

    /// Port of lib/findings.ts. Says nothing it can't back up.
    func findings(sessions: [FocusRecord], now: Date = .now) -> [Finding] {
        var out: [Finding] = []
        let today = DayKey.today
        let open = workItems(now: now).filter { !$0.done }

        let overdue = open.filter(\.overdue)
        if let first = overdue.first {
            out.append(Finding(id: "overdue", tone: .rose, icon: "exclamationmark.triangle",
                               title: overdue.count == 1 ? "One item is overdue" : "\(overdue.count) items are overdue",
                               body: "\(first.title)\(overdue.count > 1 ? " and \(overdue.count - 1) more" : ""). Clearing these first keeps new work from piling on top.",
                               action: ("Open tasks", .tasks)))
        }

        if let exam = exams.filter({ $0.examDate >= today && $0.score == nil }).sorted(by: { $0.examDate < $1.examDate }).first {
            let days = DataStore.distance(exam.examDate, from: today)
            let planned = events.filter { $0.category == "study" && $0.eventDate >= today && $0.eventDate <= exam.examDate && $0.title.lowercased().contains(exam.title.lowercased()) }.count
            if days <= 7 && planned == 0 {
                out.append(Finding(id: "exam", tone: .amber, icon: "graduationcap",
                                   title: "\(exam.title) is in \(days) day\(days == 1 ? "" : "s")",
                                   body: "No study sessions are on your calendar for it yet. Planning them now spreads the work out.",
                                   action: ("Open School", .tool(.school))))
            }
        }

        let graded = courses.compactMap { course in grade(course).map { (course, $0) } }
        if graded.count >= 2, let lowest = graded.min(by: { $0.1 < $1.1 }) {
            let average = graded.reduce(0) { $0 + $1.1 } / Double(graded.count)
            if average - lowest.1 >= 4 {
                out.append(Finding(id: "lowest", tone: .amber, icon: "graduationcap",
                                   title: "\(lowest.0.name) is your lowest grade",
                                   body: "It sits at \(DataStore.number(lowest.1))%, \(Int((average - lowest.1).rounded())) points under your average. A little extra time here moves your overall result the most.",
                                   action: ("Open School", .tool(.school))))
            }
        }

        let timed = sessions.filter { $0.focusedSeconds >= 300 }
        if timed.count >= 5 {
            var buckets = ["morning": 0, "afternoon": 0, "evening": 0]
            for s in timed {
                let hour = Calendar.current.component(.hour, from: s.startedAt)
                buckets[hour < 12 ? "morning" : hour < 17 ? "afternoon" : "evening", default: 0] += 1
            }
            if let best = buckets.max(by: { $0.value < $1.value }) {
                let share = Int(Double(best.value) / Double(timed.count) * 100)
                if share >= 50 {
                    out.append(Finding(id: "best-time", tone: .accent, icon: best.key == "evening" ? "moon.stars" : "sun.max",
                                       title: "You focus best in the \(best.key)",
                                       body: "\(share)% of your focus sessions happen then. Put your hardest work in that window.",
                                       action: ("Start a session", .tool(.focus))))
                }
            }
        }

        let days = (0..<28).map { DayKey.adding(-$0, to: today) }
        let minutes = Dictionary(grouping: sessions, by: { DayKey.key($0.startedAt) }).mapValues { $0.reduce(0) { $0 + $1.focusedSeconds } / 60 }
        let isWeekend = { (day: String) in [0, 6].contains(DayKey.weekday(DayKey.date(day) ?? .now)) }
        let weekday = days.filter { !isWeekend($0) }, weekend = days.filter(isWeekend)
        let weekdayAvg = Double(weekday.reduce(0) { $0 + (minutes[$1] ?? 0) }) / Double(max(weekday.count, 1))
        let weekendAvg = Double(weekend.reduce(0) { $0 + (minutes[$1] ?? 0) }) / Double(max(weekend.count, 1))
        if weekdayAvg >= 30 && weekendAvg < weekdayAvg * 0.4 {
            out.append(Finding(id: "weekend", tone: .green, icon: "flame",
                               title: "Weekends go quiet",
                               body: "You average \(Int(weekdayAvg)) minutes of focus on weekdays and \(Int(weekendAvg)) at weekends. One short weekend session keeps momentum.",
                               action: ("Open calendar", .calendar)))
        }

        let fortnight = (1...14).map { DayKey.adding(-$0, to: today) }
        let weekAgo = DayKey.adding(-7, to: today)
        let slipping = habits.compactMap { habit -> (HabitItem, Double)? in
            guard habit.scheduleType != "weekly",
                  habitLogs.contains(where: { $0.habitId == habit.id && $0.logDate <= weekAgo }) else { return nil }
            let required = fortnight.filter { habit.isDue(on: DayKey.weekday(DayKey.date($0) ?? .now)) }
            guard required.count >= 5 else { return nil }
            let rate = Double(required.filter { isHabitDone(habit, on: $0) }.count) / Double(required.count)
            return rate < 0.5 ? (habit, rate) : nil
        }.min { $0.1 < $1.1 }
        if let (habit, rate) = slipping {
            out.append(Finding(id: "habit", tone: .teal, icon: "target",
                               title: "\(habit.name) is slipping",
                               body: "Done on \(Int(rate * 100))% of days over the last two weeks. Try tying it to something you already do every day.",
                               action: ("Open habits", .tool(.habits))))
        }

        let loads = (0..<7).map { offset -> (String, Int) in
            let day = DayKey.adding(offset, to: today)
            return (day, open.filter { $0.dueDate == day }.reduce(0) { $0 + ($1.estimatedMinutes > 0 ? $1.estimatedMinutes : 30) })
        }
        if let heaviest = loads.max(by: { $0.1 < $1.1 }), heaviest.1 >= 240 {
            let name = (DayKey.date(heaviest.0) ?? .now).formatted(.dateTime.weekday(.wide))
            out.append(Finding(id: "heavy", tone: .blue, icon: "calendar",
                               title: "\(name) is overloaded",
                               body: "About \(Int((Double(heaviest.1) / 60).rounded())) hours of work is due that day. Starting one item early would even it out.",
                               action: ("Open tasks", .tasks)))
        }
        return Array(out.prefix(6))
    }
}
