import SwiftUI

/// Habits (web components/pages/habits.tsx): today's check-ins, a 7-day grid you can tap,
/// streaks, a consistency ring and a 5-week heatmap.
struct HabitsView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var adding = false
    @State private var confirmRemove: HabitItem?
    @State private var editing: HabitItem?

    private var week: [String] { (0..<7).reversed().map { DayKey.adding(-$0, to: DayKey.today) } }
    private var dueToday: [HabitItem] { store.habits.filter(store.dueToday) }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.habits.isEmpty {
                    EmptyCard(icon: "target", title: "No habits yet",
                              message: "Small things you want to do most days. Check them off here and watch the streak grow.", action: ("New habit", { adding = true }))
                } else {
                    summary
                    ForEach(store.habits) { habit in habitCard(habit) }
                    heatmap
                }
            }
            .padding(16)
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Habits")
        .navigationSubtitle(dueToday.isEmpty ? "Nothing due today" : "\(dueToday.filter { store.isHabitDone($0) }.count) of \(dueToday.count) done today")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { adding = true } label: { Label("New habit", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $adding) { NewHabitSheet().modifier(LookAndFeel()) }
        .sheet(item: $editing) { habit in NewHabitSheet(editing: habit).modifier(LookAndFeel()) }
        .confirmationDialog("Remove \u{201C}\(confirmRemove?.name ?? "")\u{201D}?", isPresented: .init(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), titleVisibility: .visible) {
            Button("Remove habit", role: .destructive) { if let habit = confirmRemove { store.archiveHabit(habit) } }
        } message: {
            Text("Its history is kept. It just stops showing up.")
        }
    }

    // MARK: Summary

    private var summary: some View {
        HStack(spacing: 12) {
            DBCard {
                HStack(spacing: 14) {
                    let done = dueToday.filter { store.isHabitDone($0) }.count
                    Ring(value: dueToday.isEmpty ? 0 : Double(done) / Double(dueToday.count), tone: .green, size: 64, stroke: 8) {
                        Text("\(done)/\(dueToday.count)").font(.subheadline.weight(.bold)).monospacedDigit()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        SmallLabel(text: "Today")
                        Text(done == dueToday.count && !dueToday.isEmpty ? "All done" : "Keep going").font(.headline)
                    }
                }
            }
            DBCard {
                VStack(alignment: .leading, spacing: 4) {
                    SmallLabel(text: "This week")
                    Text("\(Int(store.consistency() * 100))%").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("consistency").font(.caption).foregroundStyle(Color.ink2)
                }
            }
            .frame(maxWidth: 150)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: A habit

    private func tone(_ habit: HabitItem) -> Tone {
        switch habit.icon {
        case "dumbbell": .green
        case "book": .accent
        case "droplet": .blue
        case "leaf": .teal
        default: .amber
        }
    }

    private func habitCard(_ habit: HabitItem) -> some View {
        let tone = tone(habit)
        let done = store.isHabitDone(habit)
        let due = store.dueToday(habit)
        let streak = store.streak(habit)
        return DBCard {
            HStack(spacing: 12) {
                IconTile(systemName: habit.symbol, tone: tone, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(habit.name).font(.headline).lineLimit(1)
                    HStack(spacing: 6) {
                        if streak > 0 { Chip(text: "\(streak) day\(streak == 1 ? "" : "s")", tone: .amber, icon: "flame.fill") }
                        Text(schedule(habit)).font(.caption).foregroundStyle(Color.ink3).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Button {
                    store.checkIn(habit)
                } label: {
                    Text(done ? "Done" : due ? "Check in" : "Not today")
                }
                .buttonStyle(CheckInStyle(done: done, tone: tone))
                .disabled(!due && !done)
                Menu {
                    habitActions(habit)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.ink2)
                        .frame(width: 32, height: 36)
                        .contentShape(.rect)
                }
                .accessibilityLabel("More for \(habit.name)")
            }
            HStack(spacing: 6) {
                ForEach(week, id: \.self) { day in
                    let isDone = store.isHabitDone(habit, on: day)
                    let date = DayKey.date(day) ?? .now
                    Button { store.checkIn(habit, on: day) } label: {
                        VStack(spacing: 4) {
                            Text(date.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.semibold)).foregroundStyle(Color.ink3)
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isDone ? palette.color(tone) : Color.track)
                                .frame(height: 30)
                                .overlay {
                                    if isDone { Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(palette.on(tone)) }
                                    else if day == DayKey.today { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.color(tone), lineWidth: 1.5) }
                                }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide))), \(isDone ? "done" : "not done")")
                }
            }
            .padding(.top, 12)
        }
        .contextMenu { habitActions(habit) }
    }

    @ViewBuilder private func habitActions(_ habit: HabitItem) -> some View {
        Button("Edit habit", systemImage: "pencil") { editing = habit }
        Button("Remove habit", systemImage: "trash", role: .destructive) { confirmRemove = habit }
    }

    private func schedule(_ habit: HabitItem) -> String {
        guard habit.scheduleType == "scheduled", let days = habit.targetDays, days.count < 7 else { return "Every day" }
        return NewHabitSheet.describe(Set(days))
    }

    // MARK: Heatmap

    private var heatmap: some View {
        DBCard {
            CardHeader(title: "Last 5 weeks")
            let start = DayKey.adding(-34, to: DayKey.today)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                ForEach(0..<35, id: \.self) { offset in
                    let day = DayKey.adding(offset, to: start)
                    let due = store.habits.filter { habit in
                        guard let date = DayKey.date(day) else { return true }
                        return habit.isDue(on: DayKey.weekday(date))
                    }
                    let done = due.filter { store.isHabitDone($0, on: day) }.count
                    let share = due.isEmpty ? 0 : Double(done) / Double(due.count)
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(share == 0 ? Color.track : palette.color(.green).opacity(0.25 + share * 0.75))
                        .frame(height: 22)
                        .overlay {
                            if day == DayKey.today { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.6), lineWidth: 1.5) }
                        }
                        .accessibilityLabel("\(day): \(done) of \(due.count)")
                }
            }
            HStack(spacing: 6) {
                Text("Less").font(.caption2).foregroundStyle(Color.ink3)
                ForEach([0.0, 0.33, 0.66, 1.0], id: \.self) { share in
                    RoundedRectangle(cornerRadius: 3).fill(share == 0 ? Color.track : palette.color(.green).opacity(0.25 + share * 0.75)).frame(width: 12, height: 12)
                }
                Text("More").font(.caption2).foregroundStyle(Color.ink3)
            }
            .padding(.top, 10)
        }
    }
}

private struct CheckInStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    let done: Bool
    let tone: Tone

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(done ? palette.on(tone) : enabled ? .primary : Color.ink3)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(done ? palette.color(tone) : Color.surface2, in: .capsule)
            .overlay(Capsule().strokeBorder(done ? .clear : Color.line))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: done)
    }
}

/// A new habit, or changes to one: name, icon and which days. The icon follows the name
/// ("Gym" gets a dumbbell) until you pick one yourself.
struct NewHabitSheet: View {
    var editing: HabitItem? = nil

    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var name = ""
    @State private var icon = "target"
    @State private var pickedIcon = false
    @State private var days = Set(0...6)
    @State private var saving = false
    @State private var loaded = false

    private let icons = [("target", "target"), ("dumbbell", "dumbbell.fill"), ("book", "book.fill"), ("droplet", "drop.fill"), ("leaf", "leaf.fill")]
    private static let presets: [(String, Set<Int>)] = [("Every day", Set(0...6)), ("Weekdays", [1, 2, 3, 4, 5]), ("Weekends", [0, 6])]

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Read 20 pages", text: $name)
                    .onChange(of: name) { _, new in if !pickedIcon { icon = Self.guessIcon(new) } }
                Section("Icon") {
                    HStack {
                        ForEach(icons, id: \.0) { key, symbol in
                            Button { icon = key; pickedIcon = true } label: {
                                Image(systemName: symbol).font(.title3)
                                    .frame(width: 46, height: 46)
                                    .background(icon == key ? palette.accentSoft : Color.track, in: .rect(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(icon == key ? palette.accent : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(key)
                            .accessibilityAddTraits(icon == key ? .isSelected : [])
                        }
                    }
                }
                Section {
                    HStack(spacing: 8) {
                        ForEach(Self.presets, id: \.0) { label, set in
                            Button(label) { withAnimation(.snappy) { days = set } }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(days == set ? palette.onAccent : .primary)
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(days == set ? palette.accent : Color.track, in: .capsule)
                                .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(0..<7, id: \.self) { day in
                            let on = days.contains(day)
                            Button {
                                if on, days.count > 1 { days.remove(day) } else { days.insert(day) }
                            } label: {
                                Text(Calendar.current.veryShortWeekdaySymbols[day])
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(on ? palette.onAccent : .primary)
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(on ? palette.accent : Color.track, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("Days")
                } footer: {
                    Text(days.count == 7 ? "Every day." : "\(Self.describe(days)). Other days don't count against your streak.")
                }
                if editing != nil {
                    Section {
                        Text("Changing the days keeps your check-ins. Your streak only counts the days you pick.")
                            .font(.footnote).foregroundStyle(Color.ink2)
                    }
                }
            }
            .navigationTitle(editing == nil ? "New habit" : "Edit habit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Add" : "Save") { save() }
                        .disabled(trimmed.isEmpty || saving)
                }
            }
            .onAppear(perform: load)
        }
        .presentationDetents([.medium, .large])
    }

    private func load() {
        guard !loaded, let habit = editing else { return }
        loaded = true
        name = habit.name
        icon = habit.icon ?? "target"
        pickedIcon = true
        days = habit.scheduleType == "scheduled" ? Set(habit.targetDays ?? Array(0...6)) : Set(0...6)
        if days.isEmpty { days = Set(0...6) }
    }

    private func save() {
        let row = NewItem.habit(name: String(trimmed.prefix(120)), icon: icon, days: days).row
        if let habit = editing {
            // Same columns the web writes; is_active and history are left alone.
            var patch = row
            patch["is_active"] = nil
            store.update("habits", id: habit.id, patch)
            Haptics.success()
            dismiss()
            return
        }
        saving = true
        Task {
            do {
                try await store.insert("habits", row)
                Haptics.success()
                dismiss()
            } catch {
                store.show(error: "Couldn't add that habit.")
                saving = false
            }
        }
    }

    /// Picks an icon from the name, the same way the web does.
    static func guessIcon(_ name: String) -> String {
        let text = name.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { word in text.range(of: "\\b" + word, options: .regularExpression) != nil } }
        if has(["gym", "workout", "run", "lift", "exercise", "stretch", "walk", "pushup", "yoga", "swim"]) { return "dumbbell" }
        if has(["read", "study", "flashcard", "review", "journal", "write", "practice"]) { return "book" }
        if has(["water", "drink", "hydrate"]) { return "droplet" }
        if has(["meditat", "sleep", "breath", "outside", "vegetable", "eat"]) { return "leaf" }
        return "target"
    }

    /// "Weekdays", "Weekends", or "Mon Wed Fri".
    static func describe(_ days: Set<Int>) -> String {
        switch days {
        case Set(0...6): return "Every day"
        case [1, 2, 3, 4, 5]: return "Weekdays"
        case [0, 6]: return "Weekends"
        default:
            let symbols = Calendar.current.shortWeekdaySymbols
            if days.count >= 5 {
                // Shorter to name what's left out: "Every day but Sun".
                return "Every day but " + Set(0...6).subtracting(days).sorted().map { symbols[$0] }.joined(separator: ", ")
            }
            return days.sorted().map { symbols[$0] }.joined(separator: " ")
        }
    }
}
