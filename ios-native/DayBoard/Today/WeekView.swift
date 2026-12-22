import SwiftUI

// This week: opened from the expand button on Today's week strip. How full each day is, a tip
// when one day is packed, then every day with the same swipes as Today. Tapping a day's name
// goes back to Today showing that day.

extension DataStore {
    /// The seven days of the week that has today in it, starting on the person's first weekday.
    func weekDays(containing day: String = DayKey.today) -> [String] {
        let weekday = DayKey.date(day).map { DayKey.weekday($0) } ?? 0
        let back = (weekday - weekStart + 7) % 7
        let first = DayKey.adding(-back, to: day)
        return (0..<7).map { DayKey.adding($0, to: first) }
    }

    /// How long a task or assignment takes: the time set on it, else DayBoard's guess.
    func workMinutes(_ entry: AgendaEntry) -> Int {
        switch entry.source {
        case let .task(task):
            task.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil } ?? suggestedMinutes(title: task.title, excluding: task.id)
        case let .assignment(item):
            item.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil }
                ?? suggestedMinutes(title: item.title, type: item.assignmentType, excluding: item.id)
        default:
            0
        }
    }

    /// How full each day of this week is. Only open tasks can be moved: assignments and exams keep
    /// their real due dates.
    func weekLoad() -> [WeekLoad.Day] {
        weekDays().map { key in
            let entries = agenda(on: key)
            var minutes = 0
            var movable: [WeekLoad.Movable] = []
            for entry in entries {
                if entry.canComplete {
                    guard !entry.done else { continue }
                    let work = workMinutes(entry)
                    minutes += work
                    if case let .task(task) = entry.source {
                        movable.append(.init(id: task.id, title: task.title, minutes: work))
                    }
                } else if !entry.allDay, isBusy(entry), let start = entry.start, let end = entry.end, end > start {
                    minutes += end - start
                }
            }
            return .init(key: key, minutes: minutes, count: entries.count,
                         hasExam: entries.contains { $0.kind == .exam }, movable: movable)
        }
    }

    /// Moves a task to another day, with Undo.
    func moveTask(_ id: String, title: String, to day: String) {
        Haptics.tap()
        update("tasks", id: id, ["due_date": .string(day)], undo: "Moved \u{201C}\(title)\u{201D} to \(DayKey.relativeLabel(day))")
    }
}

struct WeekView: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    /// Today's selected day: tapping a day's name sets it and closes this page.
    @Binding var selection: String
    /// Opens an item's details once this page has closed.
    var onOpen: (AgendaEntry) -> Void
    @AppStorage("week-tips-kept") private var keptRaw = ""

    private var kept: Set<String> { Set(keptRaw.split(separator: ",").map(String.init)) }

    var body: some View {
        let days = store.weekLoad()
        let today = DayKey.today
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    LoadCard(days: days, today: today, selection: selection) { pick($0) }
                    if let tip = WeekLoad.suggestion(days, today: today, skipping: kept) {
                        TipCard(tip: tip, onMove: {
                            withAnimation(.snappy) { store.moveTask(tip.task.id, title: tip.task.title, to: tip.to) }
                        }, onKeep: {
                            Haptics.select()
                            withAnimation(.snappy) { keptRaw = (Array(kept) + [tip.key]).suffix(40).joined(separator: ",") }
                        })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    ForEach(days, id: \.key) { day in
                        DaySection(day: day, isToday: day.key == today, pick: { pick(day.key) }, open: open)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
                .animation(.snappy, value: days)
            }
            .background { AmbientBackground() }
            .overlay { UndoBar() }
            .navigationTitle("This week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func pick(_ day: String) {
        Haptics.select()
        selection = day
        dismiss()
    }

    private func open(_ entry: AgendaEntry) {
        dismiss()
        // Wait for this sheet to go before Today opens the item's sheet.
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            onOpen(entry)
        }
    }
}

// MARK: - Workload

/// Seven bars, one per day. The busiest day is coloured, today's label is bold.
private struct LoadCard: View {
    @Environment(\.palette) private var palette
    let days: [WeekLoad.Day]
    let today: String
    let selection: String
    let pick: (String) -> Void

    var body: some View {
        let heights = WeekLoad.heights(days)
        let busiest = WeekLoad.busiest(days, today: today)
        let total = days.reduce(0) { $0 + $1.minutes }
        DBCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Workload").font(.headline)
                Spacer()
                Text(total > 0 ? "\(Estimates.label(total)) this week" : "Nothing planned")
                    .font(.subheadline).foregroundStyle(Color.ink2)
            }
            .padding(.bottom, 14)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(Array(days.enumerated()), id: \.element.key) { index, day in
                    let isBusiest = day.key == busiest?.key && day.minutes >= WeekLoad.packed
                    let date = DayKey.date(day.key) ?? .now
                    Button { pick(day.key) } label: {
                        VStack(spacing: 6) {
                            Text(day.minutes > 0 ? Estimates.label(day.minutes) : " ")
                                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(isBusiest ? palette.color(.rose) : Color.ink3)
                                .lineLimit(1).minimumScaleFactor(0.7)
                            ZStack(alignment: .bottom) {
                                Capsule().fill(Color.track).frame(height: 96)
                                Capsule()
                                    .fill(isBusiest ? palette.color(.rose) : day.key < today ? Color.ink3.opacity(0.5) : palette.accent)
                                    .frame(height: max(day.minutes > 0 ? 8 : 0, 96 * heights[index]))
                            }
                            .frame(maxWidth: 22)
                            Text(date.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption.weight(day.key == today ? .heavy : .medium))
                                .foregroundStyle(day.key == selection ? .primary : Color.ink2)
                            Circle().fill(palette.color(.rose)).frame(width: 5, height: 5).opacity(day.hasExam ? 1 : 0)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(DayKey.relativeLabel(day.key))
                    .accessibilityValue("\(day.minutes > 0 ? Estimates.label(day.minutes) : "nothing planned")\(day.hasExam ? ", exam" : "")\(isBusiest ? ", busiest day" : "")")
                    .accessibilityHint("Shows this day on Today")
                }
            }
            if let busiest, busiest.minutes >= WeekLoad.packed {
                Label("\(DayKey.date(busiest.key)?.formatted(.dateTime.weekday(.wide)) ?? "") is your busiest day",
                      systemImage: "flame")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(palette.color(.rose))
                    .padding(.top, 12)
            }
        }
    }
}

/// "Thursday is packed. Move Essay draft (1h) to Saturday?"
private struct TipCard: View {
    @Environment(\.palette) private var palette
    let tip: WeekLoad.Suggestion
    let onMove: () -> Void
    let onKeep: () -> Void

    private func weekday(_ key: String) -> String {
        DayKey.date(key)?.formatted(.dateTime.weekday(.wide)) ?? key
    }

    var body: some View {
        DBCard(ai: true) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.headline).foregroundStyle(palette.accent)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(weekday(tip.from)) is packed.").font(.headline)
                    Text("Move \u{201C}\(tip.task.title)\u{201D} (\(Estimates.label(tip.task.minutes))) to \(weekday(tip.to))?")
                        .font(.subheadline).foregroundStyle(Color.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Move", action: onMove).buttonStyle(AccentButtonStyle(small: true))
                        Button("Keep it", action: onKeep).buttonStyle(SoftButtonStyle(small: true))
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Days

private struct DaySection: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    let day: WeekLoad.Day
    let isToday: Bool
    let pick: () -> Void
    let open: (AgendaEntry) -> Void

    var body: some View {
        let entries = store.agenda(on: day.key)
        DBCard {
            Button(action: pick) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.headline).foregroundStyle(isToday ? palette.accent : .primary)
                        Text(DayKey.date(day.key)?.formatted(.dateTime.month(.abbreviated).day()) ?? day.key)
                            .font(.caption).foregroundStyle(Color.ink2)
                    }
                    Spacer()
                    if day.minutes > 0 {
                        Text(Estimates.label(day.minutes)).font(.subheadline).foregroundStyle(Color.ink2).monospacedDigit()
                    }
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.ink3)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows this day on Today")

            if entries.isEmpty {
                Text("Nothing planned").font(.subheadline).foregroundStyle(Color.ink3).padding(.top, 8)
            } else {
                VStack(spacing: 4) {
                    ForEach(entries) { WeekRow(entry: $0, open: open) }
                }
                .padding(.top, 10)
            }
        }
    }

    private var title: String {
        let name = DayKey.date(day.key)?.formatted(.dateTime.weekday(.wide)) ?? day.key
        return isToday ? "Today · \(name)" : name
    }
}

/// One thing on a day. Swipe right for Done; left for Tomorrow and Focus.
private struct WeekRow: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let entry: AgendaEntry
    let open: (AgendaEntry) -> Void

    var body: some View {
        SwipeRow(leading: leading, trailing: trailing) {
            Button { open(entry) } label: { row }.buttonStyle(.plain)
        }
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .contextMenu { menu }
    }

    private var row: some View {
        HStack(spacing: 10) {
            EntryStripe(entry: entry, faded: entry.done).frame(height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .font(.subheadline.weight(.semibold))
                        .strikethrough(entry.done, color: .secondary)
                        .foregroundStyle(entry.done ? Color.ink3 : .primary)
                        .lineLimit(1)
                    if entry.kind == .exam {
                        Text("EXAM").font(.system(size: 10, weight: .heavy)).tracking(0.4)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(palette.color(.rose).opacity(0.15), in: .capsule)
                            .foregroundStyle(palette.color(.rose))
                    }
                    if entry.imported { CanvasBadge() }
                    if entry.phoneEvent != nil { PhoneBadge() }
                }
                Text(subtitle).font(.footnote).foregroundStyle(Color.ink2).lineLimit(1)
            }
            Spacer(minLength: 4)
            if entry.canComplete {
                Button {
                    withAnimation(.snappy) { store.toggleDone(entry) }
                } label: {
                    CheckCircle(done: entry.done, tone: entry.tone)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.done ? "Mark \(entry.title) not done" : "Mark \(entry.title) done")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, entry.canComplete ? 0 : 12)
        .frame(minHeight: 50)
        .background(entry.done ? Color.clear : palette.color(entry).opacity(0.07))
        .contentShape(.rect)
    }

    private var subtitle: String {
        var parts = [entry.timeText]
        if !entry.detail.isEmpty { parts.append(entry.detail) }
        if entry.canComplete, !entry.done { parts.append(Estimates.label(store.workMinutes(entry))) }
        return parts.joined(separator: " · ")
    }

    private var canFocus: Bool { !entry.done && (entry.canComplete || entry.kind == .study) }

    private var leading: SwipeAction? {
        guard entry.canComplete else { return nil }
        return SwipeAction(title: entry.done ? "Not done" : "Done", icon: entry.done ? "arrow.uturn.backward" : "checkmark",
                           tint: palette.color(.green)) {
            withAnimation(.snappy) { store.toggleDone(entry) }
        }
    }

    private var trailing: [SwipeAction] {
        var actions: [SwipeAction] = []
        if entry.canMoveToNextDay && !entry.done {
            actions.append(SwipeAction(title: "Tomorrow", icon: "arrow.right", tint: palette.color(.blue)) {
                withAnimation(.snappy) { store.moveToNextDay(entry) }
            })
        }
        if canFocus {
            actions.append(SwipeAction(title: "Focus", icon: "timer", tint: palette.color(.amber)) { focus() })
        }
        return actions
    }

    @ViewBuilder private var menu: some View {
        Button("Open", systemImage: "arrow.up.forward.app") { open(entry) }
        if entry.canComplete {
            Button(entry.done ? "Mark not done" : "Mark done", systemImage: entry.done ? "arrow.uturn.backward" : "checkmark") {
                withAnimation(.snappy) { store.toggleDone(entry) }
            }
        }
        if entry.canMoveToNextDay && !entry.done {
            Button("Move to next day", systemImage: "arrow.right") { withAnimation(.snappy) { store.moveToNextDay(entry) } }
        }
        if canFocus {
            Button("Start focus", systemImage: "timer") { focus() }
        }
    }

    private func focus() {
        Haptics.tap()
        router.focusTaskID = entry.focusTaskID
        dismiss()
        router.open(.focus)
    }
}
