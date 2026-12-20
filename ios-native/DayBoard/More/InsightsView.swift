import SwiftUI
import Charts

/// Insights: what your days really look like, worked out on the phone from your own data.
/// A one-line summary, numbers with their change from the period before, charts for keeping up,
/// focus, golden hours, the next two weeks, where time went, estimates, habits and grades, then
/// plain-language findings. Every chart hides itself until there's enough data to say something true.
struct InsightsView: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @State private var range = 7
    @State private var sessions: [FocusRecord] = []
    @State private var loaded = false
    @State private var pickedFocusDay: Date?
    @State private var pickedLoadDay: Date?

    typealias M = InsightMath

    var body: some View {
        let data = Snapshot(store: store, sessions: sessions, range: range)
        ScrollView {
            VStack(spacing: 14) {
                Segmented(selection: $range, options: [(7, "7 days"), (30, "30 days"), (90, "90 days")])
                headline(data)
                stats(data)
                keepingUp(data)
                focusChart(data)
                goldenHours(data)
                nextTwoWeeks(data)
                timeSplit(data)
                estimates(data)
                habitsCard(data)
                gradesCard
                byClass
                findingsCard(data)
            }
            .padding(16)
            .animation(.snappy, value: range)
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Insights")
        .navigationSubtitle("Your last \(range) days")
        .task {
            sessions = await FocusHistory.load(userID: store.userID, days: 190)
            loaded = true
        }
    }

    private var rangeName: String { range == 7 ? "week" : range == 30 ? "month" : "quarter" }
    private var beforeName: String { range == 7 ? "last week" : range == 30 ? "the month before" : "the 90 days before" }

    // MARK: The data, gathered once per render

    struct Snapshot {
        let days: [String]
        let before: [String]
        let work: [M.Work]
        let focus: [M.Focus]
        let open: [M.Open]
        let overdue: Int
        let weakest: String?

        @MainActor init(store: DataStore, sessions: [FocusRecord], range: Int) {
            let today = DayKey.today
            days = M.days(range, endingOn: today)
            before = M.previousDays(range, endingOn: today)
            let items = store.workItems()
            let groupOf = Dictionary(items.map { ($0.id, $0.courseLabel) }, uniquingKeysWith: { a, _ in a })
            work = items.map { item in
                var created: String?, actual: Int?
                switch item.kind {
                case let .task(t): created = t.createdAt; actual = t.actualMinutes
                case let .assignment(a): actual = a.actualMinutes
                }
                return M.Work(createdDay: created, finishedAt: item.done ? item.finishedAt : nil, dueDay: item.dueDate,
                              estimated: item.estimatedMinutes, actual: actual, group: item.courseLabel)
            }
            focus = sessions.map { M.Focus(start: $0.startedAt, seconds: $0.focusedSeconds, group: $0.taskID.flatMap { groupOf[$0] }) }
            let openItems = items.filter { !$0.done }
            open = openItems.map { M.Open(dueDay: $0.dueDate, minutes: $0.estimatedMinutes, group: $0.courseLabel) }
            overdue = openItems.filter(\.overdue).count
            let late = Dictionary(grouping: openItems.filter(\.overdue), by: \.courseLabel).mapValues(\.count)
            let classes = Set(store.courses.map(\.name))
            weakest = late.filter { $0.value >= 2 && classes.contains($0.key) }.max { $0.value < $1.value }?.key
        }
    }

    private func tone(_ group: String) -> Tone {
        if let course = store.courses.first(where: { $0.name == group }) { return store.tone(of: course) }
        switch group {
        case "Other", "Not linked": return .neutral
        default:
            let tones: [Tone] = [.accent, .teal, .blue, .amber, .rose, .green]
            return tones[abs(group.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % tones.count]
        }
    }

    // MARK: Headline

    private func headline(_ d: Snapshot) -> some View {
        let rate = habitRate(store.habits, days: d.days).map { Int(($0 * 100).rounded()) }
        let text = M.headline(.init(finished: M.finishedCount(d.work, on: d.days), finishedBefore: M.finishedCount(d.work, on: d.before),
                                    focus: M.focusMinutes(d.focus, on: d.days), focusBefore: M.focusMinutes(d.focus, on: d.before),
                                    habitRate: rate, overdue: d.overdue, weakest: d.weakest), rangeName: rangeName)
        return DBCard(ai: true) {
            HStack(alignment: .top, spacing: 12) {
                IconTile(systemName: "sparkles", tone: .accent, size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    SmallLabel(text: "Your \(rangeName)")
                    Text(loaded ? text : "Looking at your \(rangeName)…").font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Numbers

    private func stats(_ d: Snapshot) -> some View {
        let focusNow = M.focusMinutes(d.focus, on: d.days), focusBefore = M.focusMinutes(d.focus, on: d.before)
        let doneNow = M.finishedCount(d.work, on: d.days), doneBefore = M.finishedCount(d.work, on: d.before)
        let onTime = M.onTimeRate(d.work, on: d.days), onTimeBefore = M.onTimeRate(d.work, on: d.before)
        let habitsNow = habitRate(store.habits, days: d.days).map { Int(($0 * 100).rounded()) }
        let habitsBefore = habitRate(store.habits, days: d.before).map { Int(($0 * 100).rounded()) }
        let habitDaily = d.days.map { day in (habitRate(store.habits, days: [day]) ?? 0) * 100 }
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            stat("Focus time", M.durationText(focusNow), icon: "timer", tone: .accent,
                 change: M.change(focusNow, focusBefore).map { ($0, M.durationText(abs($0))) },
                 trend: M.dailyFocus(d.focus, days: d.days).map(Double.init))
            stat("Done", "\(doneNow)", icon: "checkmark.circle", tone: .green,
                 change: M.change(doneNow, doneBefore).map { ($0, "\(abs($0))") },
                 trend: M.dailyFinished(d.work, days: d.days).map(Double.init))
            stat("On time", onTime.map { "\($0)%" } ?? "–", icon: "clock", tone: .blue,
                 change: onTime.flatMap { now in onTimeBefore.map { (now - $0, "\(abs(now - $0)) pts") } }, trend: [])
            stat("Habits", habitsNow.map { "\($0)%" } ?? "–", icon: "target", tone: .teal,
                 change: habitsNow.flatMap { now in habitsBefore.map { (now - $0, "\(abs(now - $0)) pts") } },
                 trend: habitsNow == nil ? [] : habitDaily)
        }
    }

    private func stat(_ title: String, _ value: String, icon: String, tone: Tone, change: (Int, String)?, trend: [Double]) -> some View {
        DBCard {
            HStack(alignment: .top) {
                IconTile(systemName: icon, tone: tone, size: 34)
                Spacer(minLength: 4)
                if let (delta, text) = change, delta != 0 {
                    Label(text, systemImage: delta > 0 ? "arrow.up" : "arrow.down")
                        .font(.caption.weight(.semibold)).labelStyle(.titleAndIcon).imageScale(.small)
                        .foregroundStyle(palette.color(delta > 0 ? .green : .rose))
                        .accessibilityLabel("\(delta > 0 ? "Up" : "Down") \(text) vs \(beforeName)")
                }
            }
            Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().padding(.top, 10)
                .contentTransition(.numericText())
            Text(title).font(.caption).foregroundStyle(Color.ink2)
            Sparkline(values: trend, color: palette.color(tone)).frame(height: 26).padding(.top, 6)
                .opacity(trend.contains { $0 > 0 } ? 1 : 0)
        }
    }

    // MARK: Keeping up

    @ViewBuilder private func keepingUp(_ d: Snapshot) -> some View {
        let points = M.flow(d.work, days: d.days)
        let added = points.reduce(0) { $0 + $1.added }, finished = points.reduce(0) { $0 + $1.finished }
        if added + finished >= 3 {
            DBCard {
                CardHeader(title: "Keeping up") { Text(range == 7 ? "per day" : "per week").font(.caption).foregroundStyle(Color.ink3) }
                Chart {
                    ForEach(points, id: \.start) { point in
                        let date = DayKey.date(point.start) ?? .now
                        BarMark(x: .value("Day", date, unit: range == 7 ? .day : .weekOfYear), y: .value("Count", point.added))
                            .foregroundStyle(by: .value("Kind", "Added"))
                            .position(by: .value("Kind", "Added"))
                            .clipShape(.rect(cornerRadius: 3))
                        BarMark(x: .value("Day", date, unit: range == 7 ? .day : .weekOfYear), y: .value("Count", point.finished))
                            .foregroundStyle(by: .value("Kind", "Finished"))
                            .position(by: .value("Kind", "Finished"))
                            .clipShape(.rect(cornerRadius: 3))
                    }
                }
                .chartForegroundStyleScale(["Added": Color.ink3.opacity(0.55), "Finished": palette.color(.green)])
                .chartLegend(position: .top, alignment: .leading)
                .chartXAxis {
                    AxisMarks(values: .stride(by: range == 7 ? .day : .weekOfYear, count: range == 90 ? 2 : 1)) { _ in
                        AxisValueLabel(format: range == 7 ? .dateTime.weekday(.narrow) : .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 170)
                let gap = added - finished
                footnote(gap > 0 ? "You added \(gap) more than you finished. Your list is growing."
                         : gap < 0 ? "You finished \(-gap) more than you added. Your list is shrinking."
                         : "You finished as much as you added. Holding steady.",
                         icon: gap > 0 ? "arrow.up.right" : "arrow.down.right", tone: gap > 0 ? .amber : .green)
            }
        }
    }

    // MARK: Focus

    @ViewBuilder private func focusChart(_ d: Snapshot) -> some View {
        let series = Array(zip(d.days, M.dailyFocus(d.focus, days: d.days)))
        let total = series.reduce(0) { $0 + $1.1 }
        let active = series.filter { $0.1 > 0 }
        let average = active.isEmpty ? 0 : total / active.count
        DBCard {
            CardHeader(title: "Focus") {
                Button("Start") { router.open(.focus) }.buttonStyle(SoftButtonStyle(small: true))
            }
            if total == 0 {
                Text(loaded ? "No focus sessions in this range yet. Finished sessions show up here." : "Loading…")
                    .font(.subheadline).foregroundStyle(Color.ink2).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                let picked = pickedFocusDay.flatMap { date in series.first { $0.0 == DayKey.key(date) } }
                Text(picked.map { "\(M.durationText($0.1)) on \((DayKey.date($0.0) ?? .now).formatted(.dateTime.weekday(.wide).month().day()))" }
                     ?? "\(M.durationText(average)) on an average focus day")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2).contentTransition(.opacity)
                Chart {
                    ForEach(series, id: \.0) { day, minutes in
                        BarMark(x: .value("Day", DayKey.date(day) ?? .now, unit: .day), y: .value("Minutes", minutes))
                            .foregroundStyle(day == picked?.0 || (picked == nil && day == DayKey.today) ? palette.accent : palette.accent.opacity(0.45))
                            .clipShape(.rect(cornerRadius: range == 90 ? 1 : 4))
                    }
                    if average > 0 {
                        RuleMark(y: .value("Average", average))
                            .foregroundStyle(Color.ink3)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .chartXSelection(value: $pickedFocusDay)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: range == 7 ? 1 : range == 30 ? 7 : 21)) { _ in
                        AxisValueLabel(format: range == 7 ? .dateTime.weekday(.narrow) : .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 160)
            }
        }
    }

    // MARK: Golden hours

    @ViewBuilder private func goldenHours(_ d: Snapshot) -> some View {
        let cells = M.goldenHours(d.focus, d.work, days: d.days)
        if !cells.isEmpty {
            let top = max(cells.map(\.score).max() ?? 1, 1)
            let order = Array(1...6) + [0] // Monday first
            let symbols = Calendar.current.shortWeekdaySymbols
            DBCard {
                CardHeader(title: "Golden hours") { EmptyView() }
                Grid(horizontalSpacing: 5, verticalSpacing: 5) {
                    GridRow {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        ForEach(M.Part.allCases, id: \.self) { part in
                            Text(part.short).font(.caption2.weight(.semibold)).foregroundStyle(Color.ink3)
                        }
                    }
                    ForEach(order, id: \.self) { day in
                        GridRow {
                            Text(symbols[day]).font(.caption2.weight(.semibold)).foregroundStyle(Color.ink3)
                                .frame(width: 34, alignment: .leading)
                            ForEach(M.Part.allCases, id: \.self) { part in
                                let score = cells.first { $0.weekday == day && $0.part == part }?.score ?? 0
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(score == 0 ? Color.track : palette.color(.amber).opacity(0.25 + 0.75 * Double(score) / Double(top)))
                                    .frame(height: 24)
                                    .accessibilityLabel("\(Calendar.current.weekdaySymbols[day]) \(part.label.lowercased()): \(score == 0 ? "nothing" : "\(score) minutes of work")")
                            }
                        }
                    }
                }
                if let slot = M.bestSlot(cells) {
                    footnote("\(Calendar.current.weekdaySymbols[slot.weekday]) \(slot.part.label.lowercased())s are your strongest. Save hard work for then.", icon: "sun.max", tone: .amber)
                } else if let (part, share) = M.bestPart(cells) {
                    footnote("\(share)% of your work happens in the \(part.label.lowercased()). That's your window.", icon: "sun.max", tone: .amber)
                } else {
                    footnote("Your work is spread across the day. No single time stands out yet.", icon: "sun.max", tone: .amber)
                }
            }
        }
    }

    // MARK: Next 14 days

    @ViewBuilder private func nextTwoWeeks(_ d: Snapshot) -> some View {
        let load = M.forecast(d.open, today: DayKey.today)
        if !load.isEmpty {
            let heavy = M.heavyDays(load)
            let perDay = Dictionary(grouping: load, by: \.day).mapValues { $0.reduce(0) { $0 + $1.minutes } }
            let groups = Array(Set(load.map(\.group))).sorted()
            let picked = pickedLoadDay.map { DayKey.key($0) }
            DBCard {
                CardHeader(title: "Next 14 days") {
                    Text(M.durationText(perDay.values.reduce(0, +)) + " due").font(.caption).foregroundStyle(Color.ink3)
                }
                if let picked, let minutes = perDay[picked] {
                    Text("\(M.durationText(minutes)) due \((DayKey.date(picked) ?? .now).formatted(.dateTime.weekday(.wide).month().day()))")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2)
                }
                Chart {
                    ForEach(load, id: \.self) { item in
                        BarMark(x: .value("Day", DayKey.date(item.day) ?? .now, unit: .day), y: .value("Hours", Double(item.minutes) / 60))
                            .foregroundStyle(by: .value("Class", item.group))
                            .opacity(picked == nil || picked == item.day ? 1 : 0.4)
                    }
                    ForEach(heavy, id: \.self) { day in
                        PointMark(x: .value("Day", DayKey.date(day) ?? .now, unit: .day), y: .value("Hours", Double(perDay[day] ?? 0) / 60 + 0.4))
                            .symbol { Image(systemName: "exclamationmark.circle.fill").font(.caption).foregroundStyle(palette.color(.rose)) }
                    }
                }
                .chartForegroundStyleScale(domain: groups, range: groups.map { palette.color(tone($0)) })
                .chartLegend(position: .bottom, alignment: .leading)
                .chartXSelection(value: $pickedLoadDay)
                .chartXScale(domain: (DayKey.date(DayKey.today) ?? .now)...(DayKey.date(DayKey.adding(14, to: DayKey.today)) ?? .now),
                             range: .plotDimension(padding: 6))
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { value in AxisGridLine(); AxisValueLabel { if let h = value.as(Double.self) { Text(M.durationText(Int((h * 60).rounded()))) } } } }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 2)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated)) }
                }
                .frame(height: 190)
                if let first = heavy.first {
                    let name = (DayKey.date(first) ?? .now).formatted(.dateTime.weekday(.wide))
                    footnote("\(name) looks heavy with \(M.durationText(perDay[first] ?? 0)) due. Starting something early evens it out.",
                             icon: "exclamationmark.circle", tone: .rose)
                } else {
                    footnote("No overloaded days coming up. Nice and even.", icon: "checkmark.circle", tone: .green)
                }
            }
        }
    }

    // MARK: Where the time went

    @ViewBuilder private func timeSplit(_ d: Snapshot) -> some View {
        let slices = M.split(d.focus, days: d.days)
        let total = slices.reduce(0) { $0 + $1.minutes }
        if slices.count >= 2 {
            DBCard {
                CardHeader(title: "Where your focus went") { EmptyView() }
                HStack(spacing: 18) {
                    Chart(slices, id: \.group) { slice in
                        SectorMark(angle: .value("Minutes", slice.minutes), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .foregroundStyle(palette.color(tone(slice.group)))
                            .cornerRadius(3)
                    }
                    .chartBackground { _ in
                        VStack(spacing: 0) {
                            Text(M.durationText(total)).font(.headline).monospacedDigit()
                            Text("total").font(.caption2).foregroundStyle(Color.ink3)
                        }
                    }
                    .frame(width: 130, height: 130)
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(slices, id: \.group) { slice in
                            HStack(spacing: 7) {
                                Circle().fill(palette.color(tone(slice.group))).frame(width: 9, height: 9)
                                Text(slice.group).font(.subheadline).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(Int((Double(slice.minutes) / Double(max(total, 1)) * 100).rounded()))%")
                                    .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Color.ink2)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }

    // MARK: Estimates

    @ViewBuilder private func estimates(_ d: Snapshot) -> some View {
        let points = M.estimatePoints(d.work)
        if let ratio = M.estimateRatio(points) {
            let top = Double(points.flatMap { [$0.estimated, $0.actual] }.max() ?? 60)
            DBCard {
                CardHeader(title: "Estimate check") { Chip(text: "×\(DataStore.number(ratio))", tone: ratio > 1.2 ? .amber : ratio < 0.8 ? .blue : .green) }
                Chart {
                    LineMark(x: .value("Guess", 0), y: .value("Took", 0))
                    LineMark(x: .value("Guess", top), y: .value("Took", top))
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        PointMark(x: .value("Guess", point.estimated), y: .value("Took", point.actual))
                            .foregroundStyle(palette.color(point.actual > point.estimated ? .amber : .green))
                            .symbolSize(60)
                    }
                }
                .foregroundStyle(Color.ink3.opacity(0.5))
                .chartXAxisLabel("Your guess (min)")
                .chartYAxisLabel("It took (min)")
                .frame(height: 170)
                footnote(ratio > 1.2 ? "Things usually take \(DataStore.number(ratio))× your guess. Add a buffer when you plan."
                         : ratio < 0.8 ? "You usually finish faster than you guess. You can plan a little tighter."
                         : "Your guesses are spot on. Your plans are realistic.",
                         icon: "hourglass", tone: ratio > 1.2 ? .amber : .green)
            }
        }
    }

    // MARK: Habits

    @ViewBuilder private func habitsCard(_ d: Snapshot) -> some View {
        if !store.habits.isEmpty {
            let rows = store.habits.map { habit in (habit, habitRate([habit], days: d.days) ?? 0, store.streak(habit)) }
            let weekdayRates = (0..<7).map { weekday -> Double? in
                var due = 0, done = 0
                for day in d.days where M.weekday(day) == weekday {
                    for habit in store.habits where habit.isDue(on: weekday) && day >= habitStart(habit) {
                        due += 1
                        if store.isHabitDone(habit, on: day) { done += 1 }
                    }
                }
                return due == 0 ? nil : Double(done) / Double(due)
            }
            DBCard {
                CardHeader(title: "Habits") {
                    Button("Open") { router.morePath = [.habits] }.buttonStyle(SoftButtonStyle(small: true))
                }
                VStack(spacing: 12) {
                    ForEach(rows, id: \.0.id) { habit, rate, streak in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Image(systemName: habit.symbol).font(.caption).foregroundStyle(palette.color(.teal))
                                Text(habit.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Spacer()
                                if streak > 1 { Chip(text: "\(streak)", tone: .amber, icon: "flame.fill") }
                                Text("\(Int((rate * 100).rounded()))%").font(.subheadline.weight(.semibold)).monospacedDigit()
                            }
                            ToneProgress(value: rate, tone: .teal, height: 8)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                if range >= 30, let best = weekdayRates.enumerated().compactMap({ i, r in r.map { (i, $0) } }).max(by: { $0.1 < $1.1 }),
                   let worst = weekdayRates.enumerated().compactMap({ i, r in r.map { (i, $0) } }).min(by: { $0.1 < $1.1 }),
                   best.1 - worst.1 >= 0.25 {
                    let names = Calendar.current.weekdaySymbols
                    footnote("Best on \(names[best.0])s (\(Int(best.1 * 100))%), hardest on \(names[worst.0])s (\(Int(worst.1 * 100))%).", icon: "calendar", tone: .teal)
                }
            }
        }
    }

    // MARK: Grades

    @ViewBuilder private var gradesCard: some View {
        let graded = store.courses.compactMap { course in store.grade(course).map { (course, $0) } }
        if !graded.isEmpty {
            DBCard {
                CardHeader(title: "Grades") { EmptyView() }
                Chart(graded, id: \.0.id) { course, grade in
                    BarMark(x: .value("Grade", grade), y: .value("Class", course.name))
                        .foregroundStyle(palette.color(store.tone(of: course)))
                        .clipShape(.rect(cornerRadius: 4))
                        .annotation(position: .trailing) { Text("\(DataStore.number(grade))%").font(.caption.weight(.semibold)).monospacedDigit() }
                }
                .chartXScale(domain: 0...110)
                .chartXAxis(.hidden)
                .frame(height: CGFloat(graded.count) * 34 + 10)
            }
        }
    }

    /// The first day a habit counts from: its first check-in (or today if it has none), so a new
    /// habit isn't marked down for the weeks before it existed.
    private func habitStart(_ habit: HabitItem) -> String {
        store.habitLogs.filter { $0.habitId == habit.id }.map { String($0.logDate.prefix(10)) }.min() ?? DayKey.today
    }

    /// Share of due days done across the given days, counting each habit from its start. Nil if nothing was due.
    private func habitRate(_ habits: [HabitItem], days: [String]) -> Double? {
        var due = 0, done = 0
        for habit in habits {
            let start = habitStart(habit)
            for day in days where day >= start && habit.isDue(on: M.weekday(day)) {
                due += 1
                if store.isHabitDone(habit, on: day) { done += 1 }
            }
        }
        return due == 0 ? nil : Double(done) / Double(due)
    }

    private func footnote(_ text: String, icon: String, tone: Tone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.caption.weight(.bold)).foregroundStyle(palette.color(tone))
            Text(text).font(.subheadline).foregroundStyle(Color.ink2).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 10)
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

    private func findingsCard(_ d: Snapshot) -> some View {
        let findings = Array((store.findings(sessions: sessions) + moreFindings(d)).prefix(8))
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

    /// Findings beyond the web's list, each backed by the numbers above. Problems first, then wins.
    private func moreFindings(_ d: Snapshot) -> [Finding] {
        var problems: [Finding] = [], wins: [Finding] = []
        let names = Calendar.current.weekdaySymbols

        if let growth = M.backlogGrowth(M.flow(d.work, days: d.days)), growth >= 3 {
            problems.append(Finding(id: "backlog", tone: .amber, icon: "tray.full",
                                    title: "Your list is growing",
                                    body: "You added \(growth) more items than you finished this \(rangeName). Clearing two small ones today turns it around.",
                                    action: ("Open tasks", .tasks)))
        }
        if let share = M.lastMinuteShare(d.work, days: d.days), share >= 60 {
            problems.append(Finding(id: "last-minute", tone: .rose, icon: "alarm",
                                    title: "Most work gets done on the due day",
                                    body: "\(share)% of what you finished was on the day it was due or later. Starting one day earlier takes the pressure off.",
                                    action: ("Open calendar", .calendar)))
        }
        if let ratio = M.estimateRatio(M.estimatePoints(d.work)), ratio >= 1.3 {
            problems.append(Finding(id: "estimates", tone: .amber, icon: "hourglass",
                                    title: "Things take longer than planned",
                                    body: "Work usually takes \(DataStore.number(ratio))× your estimate. Planning with that in mind keeps your days realistic.",
                                    action: nil))
        }
        if Calendar.current.component(.hour, from: .now) >= 17,
           let habit = store.habits.filter({ store.dueToday($0) && !store.isHabitDone($0) }).max(by: { store.streak($0) < store.streak($1) }),
           store.streak(habit) >= 3 {
            problems.append(Finding(id: "streak-risk", tone: .amber, icon: "flame",
                                    title: "Keep your \(store.streak(habit))-day \(habit.name) streak",
                                    body: "It isn't checked off yet today. A quick check-in keeps it alive.",
                                    action: ("Open habits", .tool(.habits))))
        }
        let fortnight = Set(M.days(14, endingOn: DayKey.today))
        let active = Set(d.work.filter { $0.finishedAt.map { fortnight.contains(M.key($0)) } ?? false }.map(\.group)
                         + d.focus.filter { fortnight.contains(M.key($0.start)) }.compactMap(\.group))
        if let quiet = store.courses.first(where: { course in !active.contains(course.name) && d.open.filter { $0.group == course.name }.count >= 2 }) {
            problems.append(Finding(id: "quiet-class", tone: .blue, icon: "moon.zzz",
                                    title: "\(quiet.name) has gone quiet",
                                    body: "Nothing finished or focused on for it in two weeks, with \(d.open.filter { $0.group == quiet.name }.count) items still open.",
                                    action: ("Open School", .tool(.school))))
        }

        let doneNow = M.finishedCount(d.work, on: d.days), doneBefore = M.finishedCount(d.work, on: d.before)
        if doneNow >= 5, doneBefore > 0, Double(doneNow) >= Double(doneBefore) * 1.25 {
            wins.append(Finding(id: "more-done", tone: .green, icon: "chart.line.uptrend.xyaxis",
                                title: "More done than \(beforeName)",
                                body: "\(doneNow) finished, up from \(doneBefore). Whatever you changed is working.", action: nil))
        }
        if let best = M.bestWeekday(d.work, days: d.days) {
            wins.append(Finding(id: "best-day", tone: .green, icon: "star",
                                title: "\(names[best.weekday])s are your power day",
                                body: "You finish the most then (\(best.count) items this \(rangeName)). Line up your biggest task for it.", action: nil))
        }
        if let habit = store.habits.max(by: { store.streak($0) < store.streak($1) }), store.streak(habit) >= 7 {
            wins.append(Finding(id: "streak-win", tone: .amber, icon: "flame.fill",
                                title: "\(store.streak(habit)) days of \(habit.name)",
                                body: "Your longest streak right now. Habits this steady start to feel automatic.", action: nil))
        }
        return problems + wins
    }

    private func go(_ target: Finding.Target) {
        switch target {
        case .tasks: router.tab = .tasks
        case .calendar: router.tab = .calendar
        case let .tool(tool): router.morePath = [tool]
        }
    }
}

/// A tiny line chart with no axes, for the number cards.
private struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { index, value in
            AreaMark(x: .value("Day", index), y: .value("Value", value))
                .foregroundStyle(LinearGradient(colors: [color.opacity(0.3), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.linear)
            LineMark(x: .value("Day", index), y: .value("Value", value))
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .interpolationMethod(.linear)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
        .accessibilityHidden(true)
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
