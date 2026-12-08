import SwiftUI

/// Reorder and hide Today's widgets, set the countdown, and the time settings.
/// Everything here is the same setting as on dayboard.dev, so it syncs both ways.
struct CustomizeTodaySheet: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var slots: [WidgetSlot] = []
    @State private var countdownTitle = ""
    @State private var countdownDate = Date.now.addingTimeInterval(7 * 86_400)
    @State private var hasCountdownDate = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($slots) { $slot in
                        HStack(spacing: 12) {
                            Image(systemName: slot.id.icon)
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 30, height: 30)
                                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.id.label)
                                Text(slot.id.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            Toggle(slot.id.label, isOn: $slot.visible)
                                .labelsHidden()
                                .tint(palette.toggle)
                        }
                    }
                    .onMove { from, to in
                        slots.move(fromOffsets: from, toOffset: to)
                        Haptics.select()
                    }
                } header: {
                    Text("Widgets")
                } footer: {
                    Text("Drag to reorder. Your layout is saved to your account and matches dayboard.dev.")
                }

                if slots.first(where: { $0.id == .countdown })?.visible == true {
                    Section("Countdown") {
                        TextField("What are you counting down to?", text: $countdownTitle)
                        Toggle("Date", isOn: $hasCountdownDate.animation()).tint(palette.toggle)
                        if hasCountdownDate {
                            DatePicker("Day", selection: $countdownDate, displayedComponents: .date)
                        }
                    }
                }

                Section("Time") {
                    Toggle("24-hour clock", isOn: Binding(
                        get: { store.clock24 },
                        set: { store.setPrefs(["clock24": .bool($0)]) }
                    ))
                    .tint(palette.toggle)
                    Picker("Week starts on", selection: Binding(
                        get: { store.weekStart },
                        set: { store.setPrefs(["weekStart": .integer($0)]) }
                    )) {
                        Text("Sunday").tag(0)
                        Text("Monday").tag(1)
                    }
                    Stepper("Focus goal: \(TodayWidget.duration(store.focusGoalMinutes))", value: Binding(
                        get: { store.focusGoalMinutes },
                        set: { store.setPrefs(["focusGoalMinutes": .integer($0)]) }
                    ), in: 15...600, step: 15)
                }

                Section {
                    Button("Reset to default layout") {
                        withAnimation { slots = WidgetSlot.defaults }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Customize Today")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { save() }
                }
            }
        }
        .onAppear {
            slots = store.widgets
            if let countdown = store.countdown {
                countdownTitle = countdown.title
                if let date = DayKey.date(countdown.date) {
                    countdownDate = date
                    hasCountdownDate = true
                }
            }
        }
    }

    private func save() {
        Haptics.success()
        if slots != store.widgets { store.setWidgets(slots) }
        let countdownVisible = slots.first(where: { $0.id == .countdown })?.visible == true
        let newDate = hasCountdownDate ? DayKey.key(countdownDate) : ""
        if countdownVisible, store.countdown?.title != countdownTitle || store.countdown?.date != newDate {
            store.setCountdown(title: countdownTitle, date: hasCountdownDate ? countdownDate : nil)
        }
        dismiss()
    }
}
