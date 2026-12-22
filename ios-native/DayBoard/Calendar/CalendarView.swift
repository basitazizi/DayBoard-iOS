import SwiftUI

/// The calendar, like the web: Month, Week and Day views, coloured by kind of thing, with the chosen
/// day's agenda below. Tap anything to open it; swipe left on a row to remove it.
/// Study sessions DayBoard planned can be removed like any event (they won't be re-planned),
/// and items imported from Canvas are hidden rather than deleted so the next sync doesn't restore them.
struct CalendarView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @Environment(\.density) private var density
    @AppStorage("calendarView") private var view = "month"
    @State private var selected = DayKey.today
    @State private var opened: AgendaEntry?
    @State private var addingEvent = false

    private var today: String { DayKey.today }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 14) {
                        header
                        Segmented(selection: $view.animation(.snappy), options: [("month", "Month"), ("week", "Week"), ("day", "Day")])
                        switch view {
                        case "week": weekGrid
                        case "day": EmptyView()
                        default: monthGrid
                        }
                    }
                    .padding(density.cardPadding)
                    .background(Color.surface, in: .rect(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.line))
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }

                if PhoneCalendars.shared.offersToConnect {
                    Section {
                        ConnectCalendarPrompt()
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                agendaSection

                if selected == today, let free = store.freeTime() {
                    Section {
                        TodayWidget(kind: .freeTime)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                            .listRowBackground(Color.clear)
                            .id(free.title)
                    }
                }
            }
            .listStyle(.plain)
            .listSectionSpacing(14)
            .scrollContentBackground(.hidden)
            .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
            .refreshable {
                await store.load(userID: auth.userID)
                await PhoneCalendars.shared.refresh(asking: true)
            }
            .navigationTitle("Calendar")
            .navigationSubtitle("Classes, tasks, exams and habits in one place")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Haptics.tap()
                        addingEvent = true
                    } label: {
                        Label("Event", systemImage: "plus").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(palette.accent)
                }
            }
            .onChange(of: router.calendarDay, initial: true) { _, day in
                guard let day else { return }
                selected = day
                router.calendarDay = nil
            }
            .sheet(item: $opened) { EntryDetailSheet(entry: $0).modifier(LookAndFeel()) }
            .sheet(isPresented: $addingEvent) {
                QuickAddSheet(startKind: .event, startDate: DayKey.date(selected))
                    .presentationDetents([.large])
                    .modifier(LookAndFeel())
            }
        }
    }

    // MARK: Header

    private var heading: String {
        guard let date = DayKey.date(selected) else { return "" }
        switch view {
        case "week":
            let first = DayKey.date(weekDays(of: selected)[0]) ?? date
            return "Week of " + first.formatted(.dateTime.month(.abbreviated).day())
        case "day": return date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        default: return date.formatted(.dateTime.month(.wide).year())
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(heading)
                .font(.title2.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Spacer(minLength: 6)
            if selected != today {
                Button("Today") { move(to: today) }
                    .buttonStyle(SoftButtonStyle(small: true))
                    .transition(.scale.combined(with: .opacity))
            }
            roundButton("chevron.left", label: "Previous") { shift(-1) }
            roundButton("chevron.right", label: "Next") { shift(1) }
        }
        .animation(.snappy, value: selected)
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.subheadline.weight(.bold))
                .frame(width: 38, height: 38)
                .background(Color.track, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func shift(_ direction: Int) {
        Haptics.select()
        switch view {
        case "month":
            guard let date = DayKey.date(selected),
                  let moved = Calendar.current.date(byAdding: .month, value: direction, to: date) else { return }
            var parts = Calendar.current.dateComponents([.year, .month], from: moved)
            parts.day = 1
            let first = DayKey.key(Calendar.current.date(from: parts) ?? moved)
            move(to: first.prefix(7) == today.prefix(7) ? today : first)
        case "week": move(to: DayKey.adding(direction * 7, to: selected))
        default: move(to: DayKey.adding(direction, to: selected))
        }
    }

    private func move(to day: String) {
        withAnimation(.snappy) { selected = day }
    }

    // MARK: Month

    private func weekDays(of day: String) -> [String] {
        guard let date = DayKey.date(day) else { return [] }
        let shift = (DayKey.weekday(date) - store.weekStart + 7) % 7
        let first = DayKey.adding(-shift, to: day)
        return (0..<7).map { DayKey.adding($0, to: first) }
    }

    private var weekdaySymbols: [String] {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        return (0..<7).map { symbols[($0 + store.weekStart) % 7] }
    }

    private var monthCells: [String] {
        let first = String(selected.prefix(8)) + "01"
        var cells: [String] = []
        var day = weekDays(of: first)[0]
        while cells.count < 42 {
            cells.append(day)
            day = DayKey.adding(1, to: day)
        }
        // Drop a last row that's entirely next month.
        if !cells[35...].contains(where: { $0.prefix(7) == selected.prefix(7) }) { cells.removeLast(7) }
        return cells
    }

    private var monthGrid: some View {
        let month = selected.prefix(7)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol).font(.caption.weight(.bold)).foregroundStyle(Color.ink3).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(monthCells, id: \.self) { day in
                    let items = store.agenda(on: day)
                    let isSelected = day == selected
                    let isToday = day == today
                    Button {
                        Haptics.select()
                        move(to: day)
                    } label: {
                        VStack(spacing: 4) {
                            Text("\(Int(day.suffix(2)) ?? 0)")
                                .font(.subheadline.weight(isToday || isSelected ? .bold : .medium))
                                .foregroundStyle(isToday ? palette.onAccent : day.prefix(7) == month ? Color.primary : Color.ink3)
                                .lineLimit(1).minimumScaleFactor(0.5)
                                .padding(.horizontal, 3)
                                .frame(width: 32, height: 32)
                                .background { if isToday { Circle().fill(palette.accent) } }
                            HStack(spacing: 3) {
                                ForEach(items.prefix(4)) { item in
                                    Group {
                                        // A ring for iPhone calendar events, a dot for DayBoard's own.
                                        if item.phoneEvent != nil { Circle().strokeBorder(palette.color(item), lineWidth: 1.5) } else { Circle().fill(palette.color(item)) }
                                    }
                                    .frame(width: 5, height: 5)
                                        .opacity(item.done ? 0.4 : 1)
                                }
                            }
                            .frame(height: 5)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background {
                            if isSelected && !isToday {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.accentSoft)
                            } else if isSelected {
                                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.accentSoft.opacity(0.6))
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(DayKey.date(day)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? day), \(items.count) items")
                }
            }
        }
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            if value.translation.width < -50 { shift(1) } else if value.translation.width > 50 { shift(-1) }
        })
    }

    // MARK: Week

    private var weekGrid: some View {
        let symbols = Calendar.current.shortWeekdaySymbols
        return VStack(spacing: 0) {
            ForEach(Array(weekDays(of: selected).enumerated()), id: \.element) { index, day in
                let items = store.agenda(on: day)
                let date = DayKey.date(day) ?? .now
                if index > 0 { Divider().overlay(Color.line) }
                HStack(alignment: .top, spacing: 12) {
                    Button { move(to: day) } label: {
                        VStack(spacing: 2) {
                            Text(symbols[DayKey.weekday(date)].uppercased()).font(.caption2.weight(.bold)).foregroundStyle(Color.ink3)
                            Text("\(Int(day.suffix(2)) ?? 0)")
                                .font(.headline)
                                .foregroundStyle(day == today ? palette.onAccent : .primary)
                                .lineLimit(1).minimumScaleFactor(0.5)
                                .padding(.horizontal, 3)
                                .frame(width: 32, height: 32)
                                .background { if day == today { Circle().fill(palette.accent) } }
                        }
                        .frame(width: 42)
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 6) {
                        if items.isEmpty {
                            Text("Free").font(.footnote).foregroundStyle(Color.ink3).padding(.top, 8)
                        }
                        ForEach(items) { item in
                            Button { opened = item } label: {
                                HStack(spacing: 8) {
                                    if item.phoneEvent != nil { EntryStripe(entry: item).frame(height: 16) }
                                    Text(item.title).font(.footnote.weight(.bold)).lineLimit(1)
                                        .strikethrough(item.done)
                                    Spacer(minLength: 4)
                                    Text(item.allDay ? "All day" : item.start.map(DayKey.timeLabel) ?? "Due")
                                        .font(.caption.weight(.medium)).opacity(0.8)
                                }
                                .foregroundStyle(item.tone == .neutral ? Color.ink2 : palette.color(item))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(palette.soft(item), in: .rect(cornerRadius: 10, style: .continuous))
                                .opacity(item.done ? 0.6 : 1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 8)
                .background(day == selected ? palette.accentSoft.opacity(0.35) : .clear, in: .rect(cornerRadius: 12))
            }
        }
    }

    // MARK: Agenda of the chosen day

    private var agendaSection: some View {
        let items = store.agenda(on: selected)
        let date = DayKey.date(selected) ?? .now
        let clashes = store.clashes(in: items)
        return Section {
            VStack(alignment: .leading, spacing: 0) {
                SmallLabel(text: selected == today ? "Today" : DayKey.relativeLabel(selected))
                Text(date.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.system(size: 28, weight: .bold))
                    .padding(.bottom, 4)
            }
            .listRowInsets(EdgeInsets(top: 16, leading: 32, bottom: 0, trailing: 32))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if items.isEmpty {
                EmptyCard(icon: "calendar.badge.plus", title: "Nothing scheduled", message: "This day is completely open.",
                          action: ("Add to this day", { addingEvent = true }))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(items) { entry in
                Button { opened = entry } label: {
                    AgendaRow(entry: entry, clash: clashes[entry.id]) { toggle(entry) }
                }
                .buttonStyle(.plain)
                .listRowInsets(EdgeInsets(top: 2, leading: 24, bottom: 2, trailing: 24))
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(Color.line)
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    if entry.canComplete {
                        Button(entry.done ? "Not done" : "Done", systemImage: entry.done ? "arrow.uturn.backward" : "checkmark") {
                            withAnimation(.snappy) { store.toggleDone(entry) }
                        }
                        .tint(palette.color(.green))
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    if let action = RemoveAction(entry: entry, store: store) {
                        Button(role: .destructive) {
                            withAnimation { action.run() }
                        } label: {
                            Label(action.title, systemImage: action.icon)
                        }
                    }
                    if entry.canMoveToNextDay && !entry.done {
                        Button("Next day", systemImage: "arrow.right") {
                            withAnimation(.snappy) { store.moveToNextDay(entry) }
                        }
                        .tint(palette.color(.blue))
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
}

/// What swiping an item does: delete, or hide for Canvas imports. Classes are managed in School.
struct RemoveAction {
    let title: String
    let icon: String
    let run: () -> Void

    init?(entry: AgendaEntry, store: DataStore) {
        switch entry.source {
        case let .event(event):
            title = event.isImported ? "Hide" : event.isPlanned ? "Remove" : "Delete"
            icon = event.isImported ? "eye.slash" : "trash"
            run = { store.remove("events", id: event.id, name: event.title) }
        case let .task(task):
            title = "Delete"; icon = "trash"
            run = { store.remove("tasks", id: task.id, name: task.title) }
        case let .assignment(item):
            title = item.isImported ? "Hide" : "Delete"
            icon = item.isImported ? "eye.slash" : "trash"
            run = { store.remove("assignments", id: item.id, name: item.title) }
        case let .exam(exam):
            title = exam.isImported ? "Hide" : "Delete"
            icon = exam.isImported ? "eye.slash" : "trash"
            run = { store.remove("exams", id: exam.id, name: exam.title) }
        case .course, .phone:
            return nil
        }
    }
}
