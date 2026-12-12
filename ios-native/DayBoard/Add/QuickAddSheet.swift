import SwiftUI

/// The + sheet: pick what you're adding, type it, set a time, done.
/// Kinds pop in one after another when it opens, and the form morphs between kinds.
struct QuickAddSheet: View {
    @Environment(\.palette) private var palette
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    enum Kind: String, CaseIterable, Identifiable {
        case task, event, habit, note
        var id: Self { self }

        var label: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .task: "checkmark.circle.fill"
            case .event: "calendar"
            case .habit: "flame.fill"
            case .note: "note.text"
            }
        }
        var tint: Color { .primary }
        var placeholder: String {
            switch self {
            case .task: "e.g. Finish lab report Friday 5pm"
            case .event: "e.g. Dentist tomorrow 3pm for 1 hour"
            case .habit: "e.g. Read 20 minutes"
            case .note: "Title"
            }
        }
    }

    @State private var kind: Kind = .task
    @State private var title = ""
    @State private var appeared = false
    @State private var saving = false
    @State private var saved = false
    @State private var errorText: String?
    @FocusState private var titleFocused: Bool
    /// What was understood from the typed text (day, time, length, class).
    @State private var parsed: QuickParse?
    /// Once the person picks a kind themselves, typing doesn't switch it.
    @State private var kindPicked = false
    @Namespace private var kindSelection

    // Task
    @State private var dueChoice: DueChoice = .today
    @State private var dueDate = Date.now
    @State private var hasTime = false
    @State private var priority = "medium"
    // Event
    @State private var start = Self.nextHalfHour()
    @State private var end = Self.nextHalfHour().addingTimeInterval(3600)
    @State private var category = "personal"
    // Habit
    @State private var habitIcon = "target"
    @State private var habitDays: Set<Int> = Set(0...6)
    // Note
    @State private var noteBody = ""

    enum DueChoice: String, CaseIterable { case none = "None", today = "Today", tomorrow = "Tomorrow", pick = "Date…" }

    init(startKind: Kind = .task, startDate: Date? = nil) {
        _kind = State(initialValue: startKind)
        if let startDate, !Calendar.current.isDateInToday(startDate) {
            let calendar = Calendar.current
            let hour = Self.nextHalfHour()
            let parts = calendar.dateComponents([.hour, .minute], from: hour)
            let begin = calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: startDate) ?? startDate
            _start = State(initialValue: begin)
            _end = State(initialValue: begin.addingTimeInterval(3600))
            _dueChoice = State(initialValue: .pick)
            _dueDate = State(initialValue: startDate)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    kindPicker
                    titleField
                    if let parsed, kind == .task || kind == .event {
                        understoodRow(parsed)
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                    Group {
                        switch kind {
                        case .task: taskOptions
                        case .event: eventOptions
                        case .habit: habitOptions
                        case .note: noteOptions
                        }
                    }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                    .id(kind)

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { addButton }
            .navigationTitle("Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .overlay { if saved { SavedBadge(tint: kind.tint) } }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: kind)
        .animation(.snappy, value: parsed)
        .onChange(of: title) { understand() }
        .onAppear {
            appeared = true
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                titleFocused = true
            }
        }
    }

    // MARK: Kind picker

    private var kindPicker: some View {
        HStack(spacing: 10) {
            ForEach(Array(Kind.allCases.enumerated()), id: \.element) { index, item in
                Button {
                    guard kind != item else { return }
                    Haptics.select()
                    kind = item
                    kindPicked = true
                    errorText = nil
                    understand()
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.title3.weight(.semibold))
                            .symbolEffect(.bounce, value: kind == item)
                        Text(item.label).font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(kind == item ? palette.onAccent : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background {
                        if kind == item {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(palette.accent)
                                .matchedGeometryEffect(id: "selected", in: kindSelection)
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(.tertiarySystemFill))
                        }
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(kind == item ? .isSelected : [])
                .scaleEffect(appeared ? 1 : 0.5)
                .opacity(appeared ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.65).delay(0.05 + Double(index) * 0.05), value: appeared)
            }
        }
    }

    private var titleField: some View {
        TextField(kind.placeholder, text: $title, axis: .vertical)
            .font(.title3.weight(.semibold))
            .focused($titleFocused)
            .submitLabel(.done)
            .lineLimit(1...3)
            .padding(16)
            .background(.background.secondary, in: .rect(cornerRadius: 18))
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
            .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(0.22), value: appeared)
    }

    // MARK: Understanding what was typed

    /// Reads the typed line and fills in the day, time and length, so "Dentist tomorrow 3pm" needs no pickers.
    private func understand() {
        guard kind == .task || kind == .event else { parsed = nil; return }
        let result = QuickParse.parse(title, courses: store.courses)
        parsed = result.found ? result : nil
        guard result.found else { return }
        if result.looksLikeEvent, kind == .task, !kindPicked { kind = .event }
        let calendar = Calendar.current
        switch kind {
        case .task:
            if let date = result.date {
                dueChoice = calendar.isDateInToday(date) ? .today : calendar.isDateInTomorrow(date) ? .tomorrow : .pick
                dueDate = date
                hasTime = result.hasTime
            }
        case .event:
            if let date = result.date {
                start = result.hasTime ? date : Self.combine(day: date, time: start)
            }
            if result.date != nil || result.minutes != nil {
                end = start.addingTimeInterval(TimeInterval((result.minutes ?? 60) * 60))
            }
            if result.courseCode != nil { category = "school" }
        default:
            break
        }
    }

    private func understoodRow(_ result: QuickParse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Understood", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            FlowRow(spacing: 8) {
                understoodChip(kind.label, icon: kind == .event ? "calendar" : "checkmark.circle")
                if let date = result.date { understoodChip(Self.dayText(date), icon: nil) }
                if result.hasTime, let date = result.date {
                    let end = date.addingTimeInterval(TimeInterval((result.minutes ?? 0) * 60))
                    understoodChip(result.minutes != nil && kind == .event
                                   ? "\(date.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
                                   : date.formatted(date: .omitted, time: .shortened), icon: "clock")
                }
                if let minutes = result.minutes, !(result.hasTime && kind == .event) { understoodChip(TodayWidget.duration(minutes), icon: "hourglass") }
                if let code = result.courseCode { understoodChip(code, icon: "graduationcap") }
            }
            if !result.title.isEmpty, result.title != trimmedTitle {
                Text("Saved as \u{201C}\(result.title)\u{201D}")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func understoodChip(_ text: String, icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.caption.weight(.bold)) }
            Text(text).lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(palette.accentSoft, in: .capsule)
    }

    private static func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    // MARK: Per-kind options

    private var taskOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionSection("Due") {
                ChipRow(options: DueChoice.allCases, selection: $dueChoice, tint: kind.tint) { $0.rawValue }
                if dueChoice == .pick {
                    DatePicker("Date", selection: $dueDate, in: Date.now..., displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
                if dueChoice != .none {
                    Toggle("Set a time", isOn: $hasTime.animation()).tint(palette.toggle)
                    if hasTime {
                        DatePicker("Time", selection: $dueDate, displayedComponents: .hourAndMinute)
                    }
                }
            }
            OptionSection("Priority") {
                ChipRow(options: ["low", "medium", "high"], selection: $priority, tint: kind.tint) { $0.capitalized }
            }
        }
    }

    private var eventOptions: some View {
        OptionSection("When") {
            DatePicker("Starts", selection: $start)
                .onChange(of: start) { _, new in if end <= new { end = new.addingTimeInterval(3600) } }
            DatePicker("Ends", selection: $end, in: start...)
            Picker("Type", selection: $category) {
                ForEach(["personal", "school", "work", "study", "gym", "appointment", "social", "other"], id: \.self) {
                    Text($0.capitalized).tag($0)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private var habitOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionSection("Icon") {
                HStack(spacing: 10) {
                    ForEach([("target", "target"), ("dumbbell", "dumbbell.fill"), ("book", "book.fill"), ("droplet", "drop.fill"), ("leaf", "leaf.fill")], id: \.0) { value, symbol in
                        Button {
                            Haptics.select()
                            habitIcon = value
                        } label: {
                            Image(systemName: symbol)
                                .font(.title3)
                                .frame(width: 48, height: 48)
                                .foregroundStyle(habitIcon == value ? palette.onAccent : Color.primary)
                                .background(habitIcon == value ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(value)
                    }
                }
            }
            OptionSection("Repeat on") {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { day in
                        let on = habitDays.contains(day)
                        Button {
                            Haptics.select()
                            if on, habitDays.count > 1 { habitDays.remove(day) } else { habitDays.insert(day) }
                        } label: {
                            Text(Calendar.current.veryShortWeekdaySymbols[day])
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle(on ? palette.onAccent : .primary)
                                .background(on ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                Text(habitDays.count == 7 ? "Every day" : "\(habitDays.count) days a week")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var noteOptions: some View {
        TextField("Write something…", text: $noteBody, axis: .vertical)
            .lineLimit(6...14)
            .padding(16)
            .background(.background.secondary, in: .rect(cornerRadius: 18))
    }

    // MARK: Save

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The title to save: without the day and time words when they were understood.
    private var savedTitle: String {
        guard kind == .task || kind == .event, let cleaned = parsed?.title, !cleaned.isEmpty, parsed?.date != nil || parsed?.minutes != nil else { return trimmedTitle }
        return cleaned
    }

    private var addButton: some View {
        VStack(spacing: 10) {
            if auth.userID == nil {
                Label("Not signed in, so this is saved on this phone only.", systemImage: "iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            saveButton
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private var saveButton: some View {
        Button {
            Task { await save() }
        } label: {
            if saving {
                ProgressView()
            } else {
                Text("Add \(kind.label.lowercased())")
            }
        }
        .buttonStyle(PrimaryButtonStyle(tint: trimmedTitle.isEmpty ? Color(.systemGray4) : palette.accent, foreground: trimmedTitle.isEmpty ? .secondary : palette.onAccent))
        .disabled(trimmedTitle.isEmpty || saving || saved)
        .animation(.smooth(duration: 0.2), value: trimmedTitle.isEmpty)
    }

    private var newItem: NewItem {
        switch kind {
        case .task:
            let due: Date? = switch dueChoice {
            case .none: nil
            case .today: Self.combine(day: .now, time: dueDate)
            case .tomorrow: Self.combine(day: Calendar.current.date(byAdding: .day, value: 1, to: .now)!, time: dueDate)
            case .pick: dueDate
            }
            return .task(title: savedTitle, due: due, hasTime: hasTime, priority: priority)
        case .event:
            return .event(title: savedTitle, start: start, end: end, category: category)
        case .habit:
            return .habit(name: trimmedTitle, icon: habitIcon, days: habitDays)
        case .note:
            return .note(title: trimmedTitle, content: noteBody)
        }
    }

    private func save() async {
        errorText = nil
        saving = true
        defer { saving = false }
        do {
            try await store.insert(newItem.table, newItem.row)
            Haptics.success()
            titleFocused = false
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { saved = true }
            try? await Task.sleep(for: .milliseconds(750))
            dismiss()
        } catch {
            Haptics.error()
            errorText = "Couldn't save that. Check your connection and try again."
        }
    }

    private static func nextHalfHour() -> Date {
        let cal = Calendar.current
        let minute = cal.component(.minute, from: .now)
        let add = minute < 30 ? 30 - minute : 60 - minute
        return cal.date(byAdding: .minute, value: add, to: cal.date(bySetting: .second, value: 0, of: .now) ?? .now) ?? .now
    }

    /// The calendar day of `day` with the clock time of `time`.
    private static func combine(day: Date, time: Date) -> Date {
        let cal = Calendar.current
        var parts = cal.dateComponents([.year, .month, .day], from: day)
        let clock = cal.dateComponents([.hour, .minute], from: time)
        parts.hour = clock.hour
        parts.minute = clock.minute
        return cal.date(from: parts) ?? day
    }
}

/// A labelled group of options in the + sheet.
private struct OptionSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: .rect(cornerRadius: 18))
        }
    }
}

/// A row of pill buttons where one is selected.
private struct ChipRow<Option: Hashable>: View {
    @Environment(\.palette) private var palette
    let options: [Option]
    @Binding var selection: Option
    let tint: Color
    let label: (Option) -> String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    Haptics.select()
                    withAnimation(.snappy) { selection = option }
                } label: {
                    Text(label(option))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(on ? palette.onAccent : .primary)
                        .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The check that pops in after saving.
private struct SavedBadge: View {
    @Environment(\.palette) private var palette
    let tint: Color
    @State private var pop = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark")
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(palette.onAccent)
                .frame(width: 84, height: 84)
                .background(tint, in: .circle)
                .scaleEffect(pop ? 1 : 0.3)
            Text("Added").font(.headline)
        }
        .padding(28)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .onAppear { withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { pop = true } }
    }
}
