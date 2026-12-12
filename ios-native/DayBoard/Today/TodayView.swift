import SwiftUI

/// Today: the web dashboard's widgets, in the order and with the visibility saved in the account
/// (`user_settings.prefs.widgets`). Main-column cards come first, then side-column cards, and two
/// small cards next to each other share a row, exactly like the web and Android app.
struct TodayView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.density) private var density
    @State private var appeared = false
    @State private var customizing = false
    @State private var searching = false
    @State private var opened: AgendaEntry?

    private var title: String {
        let first = auth.firstName.map { ", \($0)" } ?? ""
        if store.isBirthday { return "Happy birthday\(first)!" }
        let greeting = switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        case 17..<22: "Good evening"
        default: "Good night"
        }
        return greeting + first
    }

    private var subtitle: String {
        let date = Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return store.motto.isEmpty ? date : "\(date) · \u{201C}\(store.motto)\u{201D}"
    }

    /// Rows of widgets: one wide card, or two small ones side by side.
    private var rows: [[WidgetSlot.Kind]] {
        var result: [[WidgetSlot.Kind]] = []
        for column in ["main", "side"] {
            let kinds = store.widgets.filter { $0.column == column && $0.visible && shows($0.id) }.map(\.id)
            var index = 0
            while index < kinds.count {
                if kinds[index].small, index + 1 < kinds.count, kinds[index + 1].small {
                    result.append([kinds[index], kinds[index + 1]])
                    index += 2
                } else {
                    result.append([kinds[index]])
                    index += 1
                }
            }
        }
        return result
    }

    /// A widget with nothing useful to say is left out (same as the web).
    private func shows(_ kind: WidgetSlot.Kind) -> Bool {
        switch kind {
        case .freeTime: store.freeTime() != nil
        case .note: !store.notes.isEmpty
        default: true
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: density.gap) {
                    if case let .failed(message) = store.phase {
                        DBCard {
                            Label(message, systemImage: "wifi.exclamationmark").foregroundStyle(Color.ink2)
                            Button("Try again") { Task { await store.load(userID: auth.userID) } }
                                .buttonStyle(AccentButtonStyle(small: true))
                                .padding(.top, 12)
                        }
                    } else if store.phase == .loading || store.phase == .idle {
                        ForEach(0..<3, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 20).fill(Color.surface).frame(height: index == 0 ? 190 : 130)
                        }
                        .redacted(reason: .placeholder)
                    } else if rows.isEmpty {
                        DBCard {
                            EmptyCard(icon: "slider.horizontal.3", title: "Your dashboard is empty",
                                      message: "Every card is hidden. Turn some back on to see them here.",
                                      action: ("Customize dashboard", { customizing = true }))
                        }
                    } else {
                        ForEach(Array(rows.enumerated()), id: \.element) { index, row in
                            HStack(alignment: .top, spacing: density.gap) {
                                ForEach(row, id: \.self) { kind in
                                    TodayWidget(kind: kind, onCustomize: { customizing = true }, onOpen: { opened = $0 })
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .modifier(PopIn(appeared: appeared, index: index))
                        }
                    }

                    Button {
                        Haptics.tap()
                        customizing = true
                    } label: {
                        Label("Customize this dashboard", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.ink2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
            .refreshable { await store.load(userID: auth.userID) }
            .navigationTitle(title)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Customize", systemImage: "paintpalette") {
                        Haptics.tap()
                        customizing = true
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Search", systemImage: "magnifyingglass") {
                        Haptics.tap()
                        searching = true
                    }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        router.open(.assistant)
                    } label: {
                        Label("Ask", systemImage: "sparkles").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.accent)
                }
            }
            .sheet(isPresented: $customizing) { CustomizeTodaySheet().modifier(LookAndFeel()) }
            .sheet(isPresented: $searching) { SearchView().presentationDetents([.large]).modifier(LookAndFeel()) }
            .sheet(item: $opened) { EntryDetailSheet(entry: $0).modifier(LookAndFeel()) }
        }
        .onAppear {
            appeared = true
            celebrateBirthday()
        }
    }

    /// A little celebration on the person's birthday, once per day.
    private func celebrateBirthday() {
        guard store.isBirthday, UserDefaults.standard.string(forKey: "birthday-shown") != DayKey.today else { return }
        UserDefaults.standard.set(DayKey.today, forKey: "birthday-shown")
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            store.celebrate()
        }
    }
}

/// An empty state: icon in a tile, a title, a line of help and an optional button.
struct EmptyCard: View {
    let icon: String
    let title: String
    let message: String
    var action: (String, () -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            IconTile(systemName: icon, tone: .neutral, size: 56)
            Text(title).font(.headline).multilineTextAlignment(.center)
            Text(message).font(.subheadline).foregroundStyle(Color.ink2).multilineTextAlignment(.center)
            if let action {
                Button {
                    Haptics.tap()
                    action.1()
                } label: {
                    Label(action.0, systemImage: "plus")
                }
                .buttonStyle(AccentButtonStyle(small: true))
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
    }
}

extension WidgetSlot.Kind {
    /// Small cards pair up side by side (web `WIDGETS[id].small`).
    var small: Bool { [.focus, .countdown, .quote].contains(self) }
}

/// One widget, by id. Same ids, content and actions as the web dashboard.
struct TodayWidget: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    let kind: WidgetSlot.Kind
    var onCustomize: () -> Void = {}
    var onOpen: (AgendaEntry) -> Void = { _ in }
    @State private var showAllPlan = false

    var body: some View {
        switch kind {
        case .upNext: upNext
        case .plan: plan
        case .brief: brief
        case .freeTime: freeTime
        case .habits: habits
        case .focus: focus
        case .comingUp: comingUp
        case .note: note
        case .countdown: countdown
        case .quote: quote
        }
    }

    // MARK: Up next

    private var upNext: some View {
        let next = store.upNext()
        let empty = store.tasks.isEmpty && store.events.isEmpty && store.courses.isEmpty && store.assignments.isEmpty && store.exams.isEmpty && store.habits.isEmpty
        let today = store.agenda(on: DayKey.today)
        let doneCount = today.filter(\.done).count
        // What comes after the next thing today, so the whole afternoon reads at a glance.
        let later: [AgendaEntry] = {
            guard let next, !next.tomorrow, let start = next.entry.start else { return [] }
            return Array(today.filter { ($0.start ?? -1) > start && !$0.done && $0.id != next.entry.id }.prefix(2))
        }()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(heroLabel(next, empty: empty))
                            .font(.caption.weight(.bold)).tracking(0.8).opacity(0.82)
                        Spacer(minLength: 0)
                        if !today.isEmpty {
                            Text("\(doneCount) of \(today.count) done")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .frame(height: 24)
                                .background(Color.black.opacity(0.18), in: .capsule)
                                .contentTransition(.numericText())
                        }
                    }
                    if let next {
                        Text(next.entry.title).font(.title.bold()).lineLimit(2).minimumScaleFactor(0.8)
                        Text([next.entry.timeText, next.entry.detail].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.body).opacity(0.88).lineLimit(1)
                    } else {
                        Text(empty ? "Tell me what's on your plate" : "Your schedule is clear").font(.title.bold())
                        Text(empty ? "Type anything in your own words. For example: \u{201C}Chem exam Friday 9am\u{201D}." : "A good time to get ahead, or to rest.")
                            .font(.body).opacity(0.88)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let next, !next.happeningNow, !next.tomorrow, next.startsIn <= 180 {
                    Ring(value: 1 - Double(next.startsIn) / 180, size: 68, stroke: 7, color: .white, trackColor: .white.opacity(0.25)) {
                        VStack(spacing: 0) {
                            Text("\(next.startsIn < 60 ? next.startsIn : next.startsIn / 60)").font(.title3.bold())
                            Text(next.startsIn < 60 ? "min" : "h \(next.startsIn % 60)m").font(.caption2).opacity(0.8)
                        }
                    }
                    .padding(.top, 22)
                }
            }

            if !later.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(later) { entry in
                        HStack(spacing: 10) {
                            Text(entry.start.map { DayKey.timeLabel($0) } ?? "")
                                .font(.subheadline.monospacedDigit())
                                .opacity(0.8)
                                .frame(width: 72, alignment: .leading)
                            Circle().fill(Color.white.opacity(0.9)).frame(width: 7, height: 7)
                            Text(entry.title).font(.subheadline.weight(.medium)).lineLimit(1)
                        }
                    }
                }
                .padding(.top, 14)
                .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.22)).frame(height: 1).offset(y: 4) }
                .padding(.top, 4)
            }

            HStack(spacing: 10) {
                if let next {
                    heroButton("Start focus", icon: "timer", solid: true) {
                        if case let .event(event) = next.entry.source { router.focusTaskID = event.linkedTaskId }
                        router.open(.focus)
                    }
                    heroButton("Calendar", icon: "calendar", solid: false) { router.tab = .calendar }
                } else {
                    heroButton("Add something", icon: "plus", solid: true) { router.showAdd = true }
                    heroButton("Start focus", icon: "timer", solid: false) { router.open(.focus) }
                }
            }
            .padding(.top, 16)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.hero, in: .rect(cornerRadius: 28, style: .continuous))
        .shadow(color: palette.heroFrom.opacity(0.28), radius: 18, y: 10)
    }

    private func heroLabel(_ next: UpNext?, empty: Bool) -> String {
        guard let next else { return empty ? "WELCOME TO DAYBOARD" : "NOTHING SCHEDULED NEXT" }
        if next.happeningNow { return "HAPPENING NOW" }
        return next.tomorrow ? "UP NEXT · TOMORROW" : "NEXT · IN \(next.countdown.uppercased())"
    }

    private func heroButton(_ title: String, icon: String?, solid: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon) }
                Text(title).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(solid ? palette.heroFrom : .white)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(solid ? Color.white : Color.clear, in: .capsule)
            .glassEffect(solid ? .identity : .regular.tint(.white.opacity(0.08)).interactive(), in: .capsule)
        }
        .buttonStyle(PressableStyle())
    }

    // MARK: Today's plan

    private var plan: some View {
        let items = store.agenda(on: DayKey.today)
        let planned = items.filter(\.planned).count
        return DBCard {
            CardHeader(title: "Today's plan") {
                HStack(spacing: 6) {
                    if !items.isEmpty { Chip(text: "\(items.count) item\(items.count == 1 ? "" : "s")") }
                    if planned > 0 { Chip(text: "\(planned) planned", tone: .accent, icon: "sparkles") }
                }
            }
            if items.isEmpty {
                EmptyCard(icon: "calendar.badge.plus", title: "Nothing planned for today",
                          message: "Add an event, a task or a class and it will show up here in order.",
                          action: ("Add something", { router.showAdd = true }))
            } else {
                let shown = showAllPlan ? items : Array(items.prefix(5))
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().overlay(Color.line) }
                        Button { onOpen(entry) } label: {
                            AgendaRow(entry: entry) { toggle(entry) }
                        }
                        .buttonStyle(.plain)
                    }
                    if items.count > 5 {
                        Divider().overlay(Color.line)
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy) { showAllPlan.toggle() }
                        } label: {
                            Label(showAllPlan ? "Show less" : "Show all \(items.count)", systemImage: showAllPlan ? "chevron.up" : "chevron.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.ink2)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func toggle(_ entry: AgendaEntry) {
        withAnimation(.snappy) {
            switch entry.source {
            case let .task(task): store.toggleTask(task)
            case let .assignment(item): store.setAssignmentDone(item, !item.isDone)
            default: break
            }
        }
    }

    // MARK: Brief

    private var brief: some View {
        let hour = Calendar.current.component(.hour, from: .now)
        return DBCard(ai: true) {
            HStack(spacing: 12) {
                IconTile(systemName: "sparkles", tone: .accent, solid: true, size: 42)
                VStack(alignment: .leading, spacing: 1) {
                    Text(hour < 12 ? "Morning brief" : hour < 17 ? "Afternoon brief" : "Evening brief").font(.headline)
                    Text("From your assistant").font(.footnote).foregroundStyle(Color.ink3)
                }
            }
            .padding(.bottom, 12)
            MarkedText(text: store.brief().joined(separator: " "))
                .font(.body)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
            FlowRow(spacing: 8) {
                askButton("What should I do next?", question: "What should I work on next?")
                askButton("What's due this week?", question: "What's due this week?")
            }
            .padding(.top, 14)
        }
    }

    private func askButton(_ title: String, question: String) -> some View {
        Button(title) {
            Haptics.tap()
            router.ask(question)
        }
        .buttonStyle(SoftButtonStyle(small: true))
    }

    // MARK: Free time

    @ViewBuilder private var freeTime: some View {
        if let free = store.freeTime() {
            DBCard(ai: true) {
                Label("Free time found", systemImage: "sparkles")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.accent)
                (Text("You're free ") + Text("\(DayKey.timeLabel(free.start)) – \(DayKey.timeLabel(free.end))").bold() + Text(". Use it for \(free.title)?"))
                    .padding(.vertical, 10)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Schedule it") { schedule(free) }
                    .buttonStyle(AccentButtonStyle(small: true))
            }
        }
    }

    private func schedule(_ free: FreeTime) {
        Haptics.success()
        var row: Backend.Row = [
            "title": .string(free.title), "event_date": .string(DayKey.today),
            "start_time": .string(Self.time(free.start)), "end_time": .string(Self.time(free.end)),
            "category": .string("study"), "priority": .string("medium"), "repeat_type": .string("never"),
            "auto_planned": .bool(true), "all_day": .bool(false)
        ]
        if let taskID = free.taskID { row["linked_task_id"] = .string(taskID) }
        Task {
            do {
                try await store.insert("events", row)
                store.show(message: "Scheduled \(free.minutes) minutes for \(free.title).")
            } catch {
                store.show(error: "Couldn't schedule that. Try again.")
            }
        }
    }

    static func time(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    // MARK: Habits

    private var habits: some View {
        let weekday = DayKey.weekday(.now)
        let due = store.habits.filter { $0.isDue(on: weekday) }
        let done = due.filter { store.isHabitDone($0) }.count
        return DBCard {
            CardHeader(title: "Habits") {
                if due.isEmpty {
                    Button("Open") { router.open(.habits) }
                        .font(.subheadline.weight(.medium)).foregroundStyle(Color.ink2)
                } else {
                    Text("\(done) of \(due.count)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2)
                        .contentTransition(.numericText())
                }
            }
            if due.isEmpty {
                Button {
                    if store.habits.isEmpty { router.showAdd = true } else { router.open(.habits) }
                } label: {
                    Label(store.habits.isEmpty ? "Add your first habit" : "None due today", systemImage: store.habits.isEmpty ? "plus" : "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.ink2)
                }
                .buttonStyle(.plain)
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(due) { habit in
                            HabitBubble(habit: habit, done: store.isHabitDone(habit), streak: store.streak(habit)) {
                                withAnimation(.snappy) { store.checkIn(habit) }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    // MARK: Focus

    private var focus: some View {
        let minutes = store.focusMinutesToday
        let goal = store.focusGoalMinutes
        return Button { router.open(.focus) } label: {
            DBCard {
                SmallLabel(text: "Focus today")
                Text(Self.duration(minutes)).font(.system(.title, weight: .bold)).padding(.top, 8)
                ToneProgress(value: Double(minutes) / Double(goal)).padding(.top, 8)
                    .accessibilityLabel("Focus goal progress")
                Text("Goal \(Self.duration(goal))").font(.footnote).foregroundStyle(Color.ink2).padding(.top, 6)
            }
        }
        .buttonStyle(PressableStyle())
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    // MARK: Coming up

    private struct Upcoming: Identifiable {
        let id: String
        let title: String
        let detail: String
        let date: String
        let label: String
        let tone: Tone
        let exam: Bool
        let icon: String
    }

    /// Deadlines in the next two weeks plus exams, soonest first (web dashboard `comingUp`).
    private var upcoming: [Upcoming] {
        let today = DayKey.today
        let horizon = DayKey.adding(14, to: today)
        let work = store.workItems().filter { !$0.done && ($0.dueDate ?? "9999") <= horizon }.map {
            Upcoming(id: "w\($0.id)", title: $0.title, detail: $0.courseLabel, date: $0.dueDate!, label: $0.dueLabel,
                     tone: $0.urgency, exam: false, icon: $0.isTask ? "checkmark.square" : "doc.text")
        }
        let exams = store.exams.filter { $0.examDate >= today && $0.examDate <= horizon && $0.score == nil }.map { exam in
            let days = DataStore.distance(exam.examDate, from: today)
            return Upcoming(id: "x\(exam.id)", title: exam.title, detail: store.course(exam.courseId)?.name ?? "Exam", date: exam.examDate,
                            label: days == 0 ? "Today" : days == 1 ? "Tomorrow" : "In \(days) days", tone: days <= 2 ? .rose : .amber,
                            exam: true, icon: "graduationcap")
        }
        return Array((work + exams).sorted { $0.date < $1.date }.prefix(5))
    }

    private var comingUp: some View {
        let items = upcoming
        return DBCard {
            CardHeader(title: "Coming up") {
                Button("View calendar") { router.tab = .calendar }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.ink2)
            }
            if items.isEmpty {
                Text("No deadlines in the next two weeks.").font(.subheadline).foregroundStyle(Color.ink2).padding(.vertical, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider().overlay(Color.line) }
                        HStack(spacing: 12) {
                            IconTile(systemName: item.icon, tone: item.exam ? .amber : .accent, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.body.weight(.semibold)).lineLimit(1)
                                Text(item.detail).font(.footnote).foregroundStyle(Color.ink2).lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Chip(text: item.label, tone: item.tone)
                        }
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    // MARK: Note

    @ViewBuilder private var note: some View {
        if let note = store.pinnedNote {
            DBCard {
                CardHeader(title: "Pinned note") {
                    Button("All notes") { router.open(.notes) }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.ink2)
                }
                Text(note.title).font(.body.weight(.semibold))
                Text(note.content?.nonEmpty ?? "Empty note").font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2).padding(.top, 2)
            }
        }
    }

    // MARK: Countdown

    private var countdown: some View {
        DBCard {
            SmallLabel(text: store.countdown?.title.nonEmpty ?? "Countdown")
            if let countdown = store.countdown, !countdown.date.isEmpty {
                let days = DataStore.distance(countdown.date, from: DayKey.today)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("\(abs(days))").font(.system(size: 38, weight: .bold)).foregroundStyle(palette.accent)
                        .contentTransition(.numericText())
                    Text("day\(abs(days) == 1 ? "" : "s")").font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2)
                }
                .padding(.top, 6)
                Label(days > 0 ? "to go" : days == 0 ? "It's today!" : "ago", systemImage: "hourglass")
                    .font(.footnote).foregroundStyle(Color.ink2)
            } else {
                Button("Set a countdown", action: onCustomize)
                    .buttonStyle(SoftButtonStyle(small: true))
                    .padding(.top, 10)
            }
        }
    }

    // MARK: Quote

    private var quote: some View {
        DBCard(ai: true) {
            Image(systemName: "quote.opening").font(.title3).foregroundStyle(palette.accent)
            Text(Quotes.today).font(.body.weight(.semibold)).padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Lays children out in rows, wrapping to the next line when they don't fit.
struct FlowRow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// One habit on Today: a circle you tap to check in, with its name and streak under it.
private struct HabitBubble: View {
    @Environment(\.palette) private var palette
    let habit: HabitItem
    let done: Bool
    let streak: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(done ? palette.color(.green) : Color.track)
                    Image(systemName: done ? "checkmark" : habit.symbol)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(done ? .white : Color.ink2)
                        .contentTransition(.symbolEffect(.replace))
                }
                .frame(width: 54, height: 54)
                .scaleEffect(done ? 1 : 0.96)
                Text(habit.name).font(.caption.weight(.semibold)).lineLimit(1).frame(maxWidth: 72)
                Text(streak > 0 ? "\(streak) day\(streak == 1 ? "" : "s")" : " ")
                    .font(.caption2).foregroundStyle(Color.ink3)
            }
        }
        .buttonStyle(PressableStyle())
        .sensoryFeedback(.success, trigger: done) { _, new in new }
        .accessibilityLabel(habit.name)
        .accessibilityValue(done ? "Done today" : "Not done")
        .accessibilityHint("Double-tap to check in")
    }
}
