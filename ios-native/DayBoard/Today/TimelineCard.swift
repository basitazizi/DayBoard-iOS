import SwiftUI

/// Today as one timeline: a week strip to pick the day, how much is done and how much work is
/// left, then everything in order with a "now" line and the free time between things.
/// Swipe right to finish something; swipe left for Tomorrow, Focus and Delete; long-press for more.
struct TimelineCard: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    var onOpen: (AgendaEntry) -> Void
    @State private var day = DayKey.today
    @State private var showingWeek = false

    private var isToday: Bool { day == DayKey.today }

    var body: some View {
        // Refreshes the now line and the free time once a minute.
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
    }

    @ViewBuilder private func content(now: Date) -> some View {
        let entries = store.agenda(on: day)
        let nowMinute = DataStore.minutes(of: now)
        let clashes = store.clashes(in: entries)
        DBCard {
            weekHeader
            WeekStrip(selection: $day)
                .padding(.bottom, 14)
            summary(entries, nowMinute: nowMinute)
            if entries.isEmpty {
                EmptyCard(icon: "calendar.badge.plus",
                          title: isToday ? "Nothing planned for today" : "Nothing on \(DayKey.relativeLabel(day))",
                          message: "Add a class, an event or a task and it shows up here in order.",
                          action: ("Add something", { router.showAdd = true }))
            } else {
                VStack(spacing: 0) {
                    ForEach(lines(entries, nowMinute: nowMinute)) { line in
                        switch line {
                        case let .entry(entry, _):
                            EntryLine(entry: entry, past: isPast(entry, nowMinute), clash: clashes[entry.id], onOpen: onOpen)
                        case let .gap(start, end, suggestion):
                            GapLine(start: start, end: end, suggestion: suggestion)
                        case let .now(minute):
                            NowLine(minute: minute)
                        case .anytime:
                            Text("ANY TIME")
                                .font(.caption.weight(.bold)).tracking(0.8)
                                .foregroundStyle(Color.ink3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 14).padding(.bottom, 6)
                        }
                    }
                }
                .padding(.top, 12)
                .animation(.snappy, value: entries)
            }
        }
    }

    /// The month, and the button that opens This week.
    private var weekHeader: some View {
        HStack {
            Text((DayKey.date(day) ?? .now).formatted(.dateTime.month(.wide)))
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2)
            Spacer()
            Button {
                Haptics.select()
                showingWeek = true
            } label: {
                Label("This week", systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .frame(minHeight: 32)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows every day of this week and how full each one is")
        }
        .padding(.bottom, 6)
        .sheet(isPresented: $showingWeek) {
            WeekView(selection: $day, onOpen: onOpen)
                .modifier(LookAndFeel())
        }
    }

    // MARK: Summary

    /// "3 of 7 done · 2h 15m of work left", with a bar.
    @ViewBuilder private func summary(_ entries: [AgendaEntry], nowMinute: Int) -> some View {
        // iPhone calendar events are only shown; they aren't something to get done.
        let counted = entries.filter { !$0.allDay && $0.phoneEvent == nil }
        let finished = counted.filter { $0.done || isPast($0, nowMinute) }.count
        let workLeft = entries.filter { $0.canComplete && !$0.done }.reduce(0) { $0 + estimate($1) }
        if !counted.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("\(finished) of \(counted.count) done").font(.subheadline.weight(.semibold))
                        .contentTransition(.numericText())
                    if workLeft > 0 {
                        Text("· \(Estimates.label(workLeft)) of work left").font(.subheadline).foregroundStyle(Color.ink2)
                    }
                    Spacer(minLength: 0)
                }
                ProgressBar(value: Double(finished) / Double(counted.count))
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func estimate(_ entry: AgendaEntry) -> Int { store.workMinutes(entry) }

    /// A class or event that has already ended today.
    private func isPast(_ entry: AgendaEntry, _ nowMinute: Int) -> Bool {
        if day < DayKey.today { return !entry.canComplete }
        guard isToday, !entry.canComplete, let end = entry.end ?? entry.start else { return false }
        return end <= nowMinute
    }

    // MARK: Lines

    enum Line: Identifiable {
        case entry(AgendaEntry, Int)
        case gap(Int, Int, FreeTime?)
        case now(Int)
        case anytime

        var id: String {
            switch self {
            case let .entry(entry, _): entry.id
            case let .gap(start, _, _): "gap-\(start)"
            case .now: "now"
            case .anytime: "anytime"
            }
        }
    }

    /// Timed things in order, the free time between them and the now line (today only),
    /// then whatever has no time.
    private func lines(_ entries: [AgendaEntry], nowMinute: Int) -> [Line] {
        let timed = entries.filter { !$0.allDay && ($0.start ?? $0.due) != nil }
        let allDay = entries.filter(\.allDay)
        let anytime = entries.filter { !$0.allDay && $0.start == nil && $0.due == nil }

        var dated: [(minute: Int, order: Int, line: Line)] = []
        for entry in timed {
            let minute = entry.start ?? entry.due ?? 0
            dated.append((minute: minute, order: 1, line: Line.entry(entry, minute)))
        }
        if isToday {
            let suggestion = store.freeTime()
            let from = max(DataStore.roundUp(nowMinute + 15), 8 * 60)
            for slot in store.freeSlots(on: day, from: from, minLength: 45) {
                let fits = suggestion.flatMap { $0.start >= slot.0 && $0.start < slot.1 ? $0 : nil }
                dated.append((minute: slot.0, order: 2, line: Line.gap(slot.0, slot.1, fits)))
            }
            if !timed.isEmpty { dated.append((minute: nowMinute, order: 0, line: Line.now(nowMinute))) }
        }
        dated.sort { ($0.minute, $0.order) < ($1.minute, $1.order) }

        var result = allDay.map { Line.entry($0, -1) } + dated.map(\.line)
        if !anytime.isEmpty {
            if !result.isEmpty { result.append(.anytime) }
            result += anytime.map { Line.entry($0, 24 * 60) }
        }
        return result
    }
}

// MARK: - Week strip

/// The seven days of this week. Busy days get a dot, days with an exam a red one.
private struct WeekStrip: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @Binding var selection: String

    private var days: [String] { store.weekDays() }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { key in
                let date = DayKey.date(key) ?? .now
                let selected = key == selection
                let items = store.agenda(on: key)
                let exam = items.contains { $0.kind == .exam }
                Button {
                    Haptics.select()
                    withAnimation(.snappy) { selection = key }
                } label: {
                    VStack(spacing: 4) {
                        Text(date.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(selected ? Color.onBrand.opacity(0.8) : Color.ink3)
                        Text(date.formatted(.dateTime.day()))
                            .font(.callout.weight(key == DayKey.today ? .heavy : .semibold))
                            .foregroundStyle(selected ? Color.onBrand : .primary)
                        Circle()
                            .fill(exam ? palette.color(.rose) : selected ? Color.onBrand : Color.ink3)
                            .frame(width: 5, height: 5)
                            .opacity(items.isEmpty ? 0 : items.count >= 5 || exam ? 1 : 0.5)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(selected ? Color.primary : Color.clear, in: .rect(cornerRadius: 14, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(DayKey.relativeLabel(key))
                .accessibilityValue(items.isEmpty ? "Nothing planned" : "\(items.count) item\(items.count == 1 ? "" : "s")\(exam ? ", exam" : "")")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

// MARK: - Rows

private let timeColumn: CGFloat = 58

/// One thing on the timeline: its time, a dot on the rail and the row you can swipe.
private struct EntryLine: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    let entry: AgendaEntry
    let past: Bool
    var clash: String?
    let onOpen: (AgendaEntry) -> Void

    private var time: String {
        if entry.allDay { return "All day" }
        if let start = entry.start { return DayKey.timeLabel(start) }
        if let due = entry.due { return DayKey.timeLabel(due) }
        return ""
    }

    private var subtitle: String {
        var parts: [String] = []
        if entry.start != nil, let end = entry.end {
            parts.append("until \(DayKey.timeLabel(end))")
        } else if entry.start == nil, entry.due != nil {
            parts.append("due")
        }
        if !entry.detail.isEmpty { parts.append(entry.detail) }
        if let minutes = estimate { parts.append(Estimates.label(minutes)) }
        return parts.joined(separator: " · ")
    }

    private var estimate: Int? {
        switch entry.source {
        case let .task(task): task.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil }
        case let .assignment(item): item.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil }
        default: nil
        }
    }

    private var faded: Bool { entry.done || past }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(time)
                .font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(faded ? Color.ink3 : Color.ink2)
                .timeWidth(timeColumn)
                .padding(.top, 17)
            rail
            SwipeRow(leading: leading, trailing: trailing) {
                Button { onOpen(entry) } label: { row }
                    .buttonStyle(.plain)
            }
            .contextMenu { menu }
            .padding(.vertical, 3)
        }
        // The rail runs the full height of the row, so the line joins up from one row to the next.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var rail: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Color.line).frame(width: 2).frame(maxHeight: .infinity)
            Circle()
                .fill(faded ? Color.track : palette.color(entry))
                .overlay(Circle().strokeBorder(Color.surface, lineWidth: 2))
                .frame(width: 12, height: 12)
                .padding(.top, 19)
        }
        .frame(width: 12)
        .accessibilityHidden(true)
    }

    private var row: some View {
        HStack(spacing: 10) {
            EntryStripe(entry: entry, faded: faded).frame(height: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .font(.body.weight(.semibold))
                        .strikethrough(entry.done, color: .secondary)
                        .foregroundStyle(faded ? Color.ink3 : .primary)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    if entry.imported { CanvasBadge() }
                    if entry.phoneEvent != nil { PhoneBadge() }
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.footnote).foregroundStyle(Color.ink2).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
                if let clash, !past { ClashLabel(text: clash) }
            }
            Spacer(minLength: 4)
            if entry.planned {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
                    .accessibilityLabel("Planned for you")
            }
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
        .frame(minHeight: 56)
        .background(faded ? Color.clear : palette.color(entry).opacity(0.07))
        .contentShape(.rect)
    }

    // MARK: Actions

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
        if let remove = RemoveAction(entry: entry, store: store) {
            actions.append(SwipeAction(title: remove.title, icon: remove.icon, tint: .red, role: .destructive) {
                withAnimation(.snappy) { remove.run() }
            })
        }
        return actions
    }

    private var canFocus: Bool { !entry.done && (entry.canComplete || entry.kind == .study) }

    private func focus() {
        Haptics.tap()
        router.focusTaskID = entry.focusTaskID
        router.open(.focus)
    }

    @ViewBuilder private var menu: some View {
        Button(entry.phoneEvent == nil ? "Edit" : "Details", systemImage: entry.phoneEvent == nil ? "pencil" : "info.circle") { onOpen(entry) }
        if entry.canComplete {
            Button(entry.done ? "Mark not done" : "Mark done", systemImage: entry.done ? "arrow.uturn.backward" : "checkmark") {
                withAnimation(.snappy) { store.toggleDone(entry) }
            }
        }
        if entry.canMoveToNextDay && !entry.done {
            Button("Move to tomorrow", systemImage: "arrow.right") { withAnimation(.snappy) { store.moveToNextDay(entry) } }
        }
        if canFocus {
            Button("Start focus", systemImage: "timer") { focus() }
        }
        if let remove = RemoveAction(entry: entry, store: store) {
            Divider()
            Button(remove.title, systemImage: remove.icon, role: .destructive) { withAnimation(.snappy) { remove.run() } }
        }
    }
}

/// Open time between things, with something that fits in it.
private struct GapLine: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    let start: Int
    let end: Int
    let suggestion: FreeTime?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(DayKey.timeLabel(start))
                .font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(Color.ink3)
                .timeWidth(timeColumn)
                .padding(.top, 15)
            Rectangle().fill(Color.line).frame(width: 2).frame(maxHeight: .infinity).frame(width: 12)
            VStack(alignment: .leading, spacing: 8) {
                Label("\(Estimates.label(end - start)) free", systemImage: "cup.and.saucer")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink2)
                if let suggestion {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(suggestion.title) fits here").font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text("\(Estimates.label(suggestion.minutes)) · \(DayKey.timeLabel(suggestion.start))")
                                .font(.footnote).foregroundStyle(Color.ink2)
                        }
                        Spacer(minLength: 6)
                        Button("Add") {
                            withAnimation(.snappy) { store.schedule(suggestion) }
                        }
                        .buttonStyle(AccentButtonStyle(small: true))
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.ink3.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            }
            .padding(.vertical, 3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }
}

/// A red line at the current time.
private struct NowLine: View {
    let minute: Int

    var body: some View {
        HStack(spacing: 8) {
            Text(DayKey.timeLabel(minute))
                .font(.caption.weight(.bold)).monospacedDigit()
                .foregroundStyle(.red)
                .timeWidth(timeColumn)
            ZStack {
                Rectangle().fill(Color.line).frame(width: 2).frame(maxHeight: .infinity)
                Circle().fill(.red).frame(width: 10, height: 10)
            }
            .frame(width: 12)
            Rectangle().fill(.red).frame(height: 1.5)
        }
        .frame(height: 22)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now, \(DayKey.timeLabel(minute))")
    }
}

/// A thin rounded bar in the person's colour.
private struct ProgressBar: View {
    @Environment(\.palette) private var palette
    let value: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.track)
                Capsule().fill(palette.accent).frame(width: max(6, proxy.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 6)
        .animation(.snappy, value: value)
    }
}
