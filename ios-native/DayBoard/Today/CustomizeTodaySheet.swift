import SwiftUI

/// The look (theme, colour, background, font), then reorder and hide Today's widgets, the countdown and time settings.
/// The look and the card layout are for the iPhone only (`prefs.ios`); the clock, week start, focus goal
/// and countdown are shared with dayboard.dev and Android.
struct CustomizeTodaySheet: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var slots: [WidgetSlot] = []
    @State private var countdownTitle = ""
    @State private var countdownDate = Date.now.addingTimeInterval(7 * 86_400)
    @State private var hasCountdownDate = false
    @AppStorage("appearance") private var appearance = Appearance.system

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Theme", selection: $appearance) {
                        ForEach(Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowSeparator(.hidden)

                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(Palette.choices, id: \.key) { choice in
                                let on = store.accentKey == choice.key
                                Button {
                                    Haptics.select()
                                    withAnimation(.smooth) { store.setPrefs(["accent": .string(choice.key)]) }
                                } label: {
                                    Group {
                                        if choice.key == "mono" {
                                            Circle().fill(AngularGradient(colors: [.black, .white, .gray, .black], center: .center))
                                        } else {
                                            Circle().fill(Palette.named(choice.key, custom: nil).accent)
                                        }
                                    }
                                    .frame(width: 36, height: 36)
                                    .padding(4)
                                    .overlay { Circle().strokeBorder(on ? Color.primary : Color.clear, lineWidth: 2.5) }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(choice.label)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                    .scrollIndicators(.hidden)

                    Picker("Background", selection: Binding(
                        get: { store.backdrop },
                        set: { store.setPrefs(["backdrop": .string($0)]) }
                    )) {
                        ForEach([("plain", "Plain"), ("dots", "Dots"), ("grid", "Grid"), ("aurora", "Aurora"), ("sunset", "Sunset"), ("ocean", "Ocean")], id: \.0) {
                            Text($0.1).tag($0.0)
                        }
                        if store.wallpaper != nil { Text("My photo").tag("wallpaper") }
                    }
                    Picker("Font", selection: Binding(
                        get: { store.font },
                        set: { store.setPrefs(["font": .string($0)]) }
                    )) {
                        Text("Modern").tag("modern")
                        Text("Friendly").tag("friendly")
                        Text("Classic").tag("classic")
                        Text("Mono").tag("mono")
                    }
                } header: {
                    Text("Look")
                } footer: {
                    Text("Changes show straight away. More options, like text size and your own photo, are in Settings.")
                }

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
                    Text("Drag to reorder. This layout is for your iPhone, so it won't change dayboard.dev or your other devices.")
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
                        withAnimation { slots = WidgetSlot.iPhoneDefaults }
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
