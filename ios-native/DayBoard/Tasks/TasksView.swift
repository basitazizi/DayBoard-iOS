import SwiftUI

/// Tasks and assignments together, like the web: filters with counts, sorted by what matters most,
/// grouped Overdue / Today / This week / Later / No date, with steps and progress.
struct TasksView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @State private var opened: WorkItem?
    @State private var filter = "all"
    @State private var adding = false

    private static let order = ["Overdue", "Today", "This week", "Later", "No date", "Done"]

    private func group(_ item: WorkItem, today: String) -> String {
        if item.done { return "Done" }
        if item.overdue { return "Overdue" }
        guard let due = item.dueDate else { return "No date" }
        if due == today { return "Today" }
        if due <= DayKey.adding(7, to: today) { return "This week" }
        return "Later"
    }

    var body: some View {
        let today = DayKey.today
        let work = store.workItems()
        let open = work.filter { !$0.done }
        let counts = [
            "all": open.count,
            "today": open.filter { $0.dueToday || $0.overdue }.count,
            "upcoming": open.filter { ($0.dueDate ?? "") > today }.count,
            "progress": open.filter(\.inProgress).count,
            "done": work.count - open.count
        ]
        let visible = work.filter { item in
            if filter == "done" { return item.done }
            if item.done { return false }
            switch filter {
            case "today": return item.dueToday || item.overdue
            case "upcoming": return (item.dueDate ?? "") > today
            case "progress": return item.inProgress
            default: return true
            }
        }
        let groups = Self.order.compactMap { label -> (String, [WorkItem])? in
            var items = visible.filter { group($0, today: today) == label }
            // Finished work: the most recently checked off first.
            if label == "Done" {
                items = items.enumerated().sorted { a, b in
                    switch (a.element.finishedAt, b.element.finishedAt) {
                    case let (x?, y?): x > y
                    case (_?, nil): true
                    case (nil, _?): false
                    case (nil, nil): a.offset < b.offset
                    }
                }.map(\.element)
            }
            return items.isEmpty ? nil : (label, items)
        }

        NavigationStack {
            List {
                Section {
                    filterBar(counts)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                if groups.isEmpty {
                    EmptyCard(icon: "checkmark.square", title: filter == "done" ? "Nothing finished yet" : "Nothing here",
                              message: filter == "all" ? "Add a task, or describe one in plain words: \u{201C}Finish calc problem set by Friday\u{201D}." : "Try another filter.",
                              action: filter == "all" ? ("Add a task", { adding = true }) : nil)
                        .listRowBackground(Color.surface)
                }

                ForEach(groups, id: \.0) { label, items in
                    Section {
                        ForEach(items) { row($0) }
                    } header: {
                        Text(label.uppercased())
                            .font(.caption.weight(.bold)).tracking(0.8)
                            .foregroundStyle(label == "Overdue" ? palette.color(.rose) : Color.ink3)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
            .refreshable { await store.load(userID: auth.userID) }
            .navigationTitle("Tasks")
            .navigationSubtitle("Sorted by what matters most, not by when you typed it")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        adding = true
                    } label: {
                        Label("Task", systemImage: "plus").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.accent)
                }
            }
            .sheet(item: $opened) { item in
                WorkDetail(item: item).modifier(LookAndFeel())
            }
            .sheet(isPresented: $adding) {
                QuickAddSheet(startKind: .task).presentationDetents([.large]).modifier(LookAndFeel())
            }
        }
    }

    private static let filters = [("all", "All"), ("today", "Today"), ("upcoming", "Upcoming"), ("progress", "In progress"), ("done", "Done")]

    /// All five filters always fit across the screen, no sideways scrolling: one line when there's
    /// room, otherwise each count sits under its label.
    private func filterBar(_ counts: [String: Int]) -> some View {
        ViewThatFits(in: .horizontal) {
            filterRow(counts, stacked: false)
            filterRow(counts, stacked: true)
        }
        .padding(.horizontal, 16)
    }

    private func filterRow(_ counts: [String: Int], stacked: Bool) -> some View {
        FitRow {
            ForEach(Self.filters, id: \.0) { key, label in
                let on = filter == key
                Button {
                    Haptics.select()
                    withAnimation(.snappy) { filter = key }
                } label: {
                    let count = Text("\(counts[key] ?? 0)").foregroundStyle(on ? Color.ink2 : Color.ink3).monospacedDigit()
                    Group {
                        if stacked {
                            VStack(spacing: 0) {
                                Text(label).lineLimit(1).minimumScaleFactor(0.8)
                                count.font(.caption2.weight(.semibold))
                            }
                            .font(.footnote.weight(on ? .semibold : .medium))
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                        } else {
                            HStack(spacing: 5) { Text(label); count }
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 12)
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }
                    }
                    .font(.subheadline.weight(on ? .semibold : .medium))
                    .foregroundStyle(on ? Color.primary : Color.ink2)
                    .background { if on { Capsule().fill(Color.surface).shadow(color: .black.opacity(0.08), radius: 3, y: 1) } }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(counts[key] ?? 0)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.track, in: .capsule)
    }

    private func row(_ item: WorkItem) -> some View {
        let showBar = !item.done && (!item.steps.isEmpty || item.progress > 0)
        return Button { opened = item } label: {
            HStack(spacing: 12) {
                Button { toggle(item) } label: { CheckCircle(done: item.done) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.done ? "Mark \(item.title) not done" : "Mark \(item.title) done")
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.body.weight(.semibold))
                            .strikethrough(item.done, color: .secondary)
                            .foregroundStyle(item.done ? Color.ink3 : .primary)
                            .lineLimit(1)
                        if item.imported { CanvasBadge() }
                    }
                    if showBar {
                        HStack(spacing: 8) {
                            ToneProgress(value: item.progress, tone: item.urgency == .neutral ? .accent : item.urgency, height: 6)
                                .frame(width: 90)
                            Text(item.detail).font(.footnote).foregroundStyle(Color.ink2).lineLimit(1)
                        }
                    } else {
                        Text(item.detail.isEmpty ? item.reason : item.detail).font(.footnote).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Text(item.dueLabel)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(item.done ? Color.ink3 : item.urgency == .rose ? palette.color(.rose) : .primary)
                    .lineLimit(1)
                Circle().fill(item.done ? Color.clear : palette.color(item.urgency)).frame(width: 8, height: 8)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.surface)
        .swipeActions(edge: .leading) {
            Button(item.done ? "Undo" : "Done", systemImage: item.done ? "arrow.uturn.backward" : "checkmark") { toggle(item) }
                .tint(palette.color(.green))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                withAnimation {
                    switch item.kind {
                    case let .task(task): store.remove("tasks", id: task.id, name: task.title)
                    case let .assignment(a): store.remove("assignments", id: a.id, name: a.title)
                    }
                }
            } label: {
                Label(item.imported ? "Hide" : "Delete", systemImage: item.imported ? "eye.slash" : "trash")
            }
            if !item.done {
                Button("Next day", systemImage: "arrow.right") {
                    withAnimation(.snappy) { store.moveToNextDay(item) }
                }
                .tint(palette.color(.blue))
            }
        }
    }

    private func toggle(_ item: WorkItem) {
        withAnimation(.snappy) {
            switch item.kind {
            case let .task(task): store.toggleTask(task)
            case let .assignment(a): store.setAssignmentDone(a, !a.isDone)
            }
        }
    }
}

/// A task or assignment's details (web `WorkDetail`): steps you can tick off, "Break it down",
/// planned study sessions, "Plan sessions", and the full editor.
struct WorkDetail: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let item: WorkItem
    @State private var newStep = ""
    @State private var editing = false

    /// The live copy, so ticks show at once.
    private var current: WorkItem { store.workItems().first { $0.id == item.id } ?? item }

    private var sessions: [EventItem] {
        store.events.filter { $0.linkedTaskId == item.id && $0.eventDate >= DayKey.today }
            .sorted { ($0.eventDate, $0.startTime ?? "") < ($1.eventDate, $1.startTime ?? "") }
    }

    var body: some View {
        let work = current
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Chip(text: work.courseLabel, tone: work.tone)
                            Chip(text: work.isTask ? "Task" : "Assignment")
                            if work.imported { CanvasBadge() }
                        }
                        Text(work.title).font(.title2.bold())
                        Text([work.dueDate.map { DayKey.relativeLabel($0) + (DayKey.minutes(work.dueTime).map { " at \(DayKey.timeLabel($0))" } ?? "") } ?? "No due date",
                              work.done ? "" : work.reason].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Color.ink2)
                        HStack(spacing: 10) {
                            Button {
                                toggle(work)
                            } label: {
                                Label(work.done ? "Mark not done" : "Mark done", systemImage: work.done ? "arrow.uturn.backward" : "checkmark")
                            }
                            .buttonStyle(AccentButtonStyle(small: true))
                            Button {
                                router.focusTaskID = work.isTask ? work.id : nil
                                dismiss()
                                router.open(.focus)
                            } label: {
                                Label("Focus", systemImage: "timer")
                            }
                            .buttonStyle(SoftButtonStyle(small: true))
                        }
                        .padding(.top, 4)
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    ForEach(work.steps) { step in
                        HStack(spacing: 12) {
                            Button { setSteps(work.steps.map { $0.id == step.id ? TaskStep(id: $0.id, title: $0.title, done: !$0.done, minutes: $0.minutes) : $0 }) } label: {
                                CheckCircle(done: step.done, size: 22)
                            }
                            .buttonStyle(.plain)
                            Text(step.title).strikethrough(step.done).foregroundStyle(step.done ? Color.ink3 : .primary)
                            Spacer()
                            if let minutes = step.minutes { Text("\(minutes) min").font(.footnote).foregroundStyle(Color.ink2) }
                        }
                        .swipeActions {
                            Button("Remove", systemImage: "trash", role: .destructive) { setSteps(work.steps.filter { $0.id != step.id }) }
                        }
                    }
                    HStack {
                        TextField("Add a step", text: $newStep)
                            .onSubmit(addStep)
                        if !newStep.isEmpty {
                            Button("Add", action: addStep).fontWeight(.semibold)
                        }
                    }
                } header: {
                    HStack {
                        Text("Steps")
                        Spacer()
                        if work.steps.isEmpty {
                            Button {
                                let steps = DataStore.defaultSteps(for: work.title, totalMinutes: max(work.estimatedMinutes, 90))
                                setSteps(steps)
                            } label: {
                                Label("Break it down", systemImage: "sparkles")
                            }
                            .font(.footnote.weight(.semibold))
                            .textCase(nil)
                        } else {
                            Text("\(work.steps.filter(\.done).count) of \(work.steps.count)").textCase(nil)
                        }
                    }
                }

                if work.isTask {
                    Section("Planned sessions") {
                        if sessions.isEmpty {
                            Text("No study time planned yet.").foregroundStyle(Color.ink2)
                        }
                        ForEach(sessions) { event in
                            HStack {
                                Image(systemName: "sparkles").foregroundStyle(palette.accent)
                                Text(DayKey.relativeLabel(event.eventDate))
                                Spacer()
                                Text(DayKey.minutes(event.startTime).map(DayKey.timeLabel) ?? "").foregroundStyle(Color.ink2)
                            }
                        }
                        Button {
                            planSessions(work)
                        } label: {
                            Label("Plan sessions before it's due", systemImage: "calendar.badge.plus")
                        }
                    }
                }

                Section {
                    Button { editing = true } label: { Label("Edit details", systemImage: "pencil") }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $editing) {
                Group {
                    switch work.kind {
                    case let .task(task): TaskEditor(task: task)
                    case let .assignment(assignment): AssignmentEditor(assignment: assignment)
                    }
                }
                .modifier(LookAndFeel())
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func addStep() {
        guard let title = newStep.nonEmpty else { return }
        Haptics.tap()
        setSteps(current.steps + [TaskStep(title: title)])
        newStep = ""
    }

    private func setSteps(_ steps: [TaskStep]) {
        Haptics.select()
        withAnimation(.snappy) { store.setSteps(current, steps) }
        if !steps.isEmpty, steps.allSatisfy(\.done), !current.done { store.celebrate() }
    }

    private func toggle(_ work: WorkItem) {
        withAnimation(.snappy) {
            switch work.kind {
            case let .task(task): store.toggleTask(task)
            case let .assignment(a): store.setAssignmentDone(a, !a.isDone)
            }
        }
    }

    private func planSessions(_ work: WorkItem) {
        let planned = store.planStudySessions(dueDate: work.dueDate ?? DayKey.adding(3, to: DayKey.today),
                                              totalMinutes: max(work.estimatedMinutes, 50), maxSessions: 3)
        guard !planned.isEmpty else {
            store.show(error: "No free time found before this is due.")
            return
        }
        Haptics.success()
        Task {
            for (day, start, end) in planned {
                try? await store.insert("events", [
                    "title": .string(work.title), "event_date": .string(day),
                    "start_time": .string(TodayWidget.time(start)), "end_time": .string(TodayWidget.time(end)),
                    "category": .string("study"), "priority": .string("medium"), "repeat_type": .string("never"),
                    "linked_task_id": .string(work.id), "auto_planned": .bool(true), "all_day": .bool(false)
                ])
            }
            store.show(message: "Planned \(planned.count) session\(planned.count == 1 ? "" : "s").")
        }
    }
}

/// Lays its items in one row across the full width: each gets the width its content needs and any
/// room left over is shared out evenly, so long labels ("In progress") aren't squeezed to fit a
/// short one's share.
private struct FitRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? ideal.reduce(0) { $0 + $1.width }
        return CGSize(width: width, height: ideal.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        let total = ideal.reduce(0, +)
        let extra = (bounds.width - total) / CGFloat(subviews.count)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            // Short of room: everyone gives up the same share of their width.
            let width = extra >= 0 ? ideal[index] + extra : ideal[index] * bounds.width / max(total, 1)
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }
}
