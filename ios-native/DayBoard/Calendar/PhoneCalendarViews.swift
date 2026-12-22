import SwiftUI

// The parts of the app that show or set up the calendars on this iPhone.

/// An event from an iPhone calendar: what it is and where to change it. DayBoard itself can't.
struct PhoneEventSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    let entry: AgendaEntry

    var body: some View {
        NavigationStack {
            if let event = entry.phoneEvent {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(event.title).font(.title2.bold()).textSelection(.enabled)
                            Text(when(event)).font(.subheadline).foregroundStyle(Color.ink2)
                        }
                        .padding(.vertical, 4)
                        LabeledContent("Calendar") {
                            HStack(spacing: 7) {
                                Circle().fill(palette.color(entry)).frame(width: 10, height: 10).accessibilityHidden(true)
                                Text(event.calendarName)
                            }
                        }
                        if !event.location.isEmpty { LabeledContent("Place") { Text(event.location).textSelection(.enabled) } }
                    }
                    if !event.notes.isEmpty {
                        Section("Notes") { Text(event.notes).font(.subheadline).textSelection(.enabled) }
                    }
                    Section {
                        Button {
                            Haptics.tap()
                            PhoneCalendars.openInCalendar(event)
                        } label: { Label("Open in Apple Calendar", systemImage: "arrow.up.forward.app") }
                    } footer: {
                        Text("DayBoard only shows this event. To change it, use the calendar it comes from.")
                    }
                }
                .contentMargins(.top, 8, for: .scrollContent)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func when(_ event: PhoneEvent) -> String {
        let day = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        let last = event.end > event.start ? event.end.addingTimeInterval(-1) : event.end
        let oneDay = Calendar.current.isDate(event.start, inSameDayAs: last)
        func time(_ date: Date) -> String { DayKey.timeLabel(DataStore.minutes(of: date)) }
        if event.allDay {
            return event.start.formatted(day) + (oneDay ? ", all day" : " – " + last.formatted(day))
        }
        if oneDay { return event.start.formatted(day) + "\n" + time(event.start) + (event.end > event.start ? " – " + time(event.end) : "") }
        return "\(event.start.formatted(day)), \(time(event.start)) –\n\(event.end.formatted(day)), \(time(event.end))"
    }
}

/// Which calendars to show, as tickable rows.
struct PhoneCalendarList: View {
    @Environment(\.palette) private var palette
    private var phone: PhoneCalendars { .shared }

    var body: some View {
        VStack(spacing: 0) {
            if phone.calendars.isEmpty {
                Text(phone.refreshing ? "Looking for calendars…" : "No calendars on this iPhone yet.")
                    .font(.subheadline).foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            ForEach(phone.calendars) { calendar in
                let shown = phone.chosen.contains(calendar.id)
                if calendar.id != phone.calendars.first?.id { Divider().overlay(Color.line) }
                Button {
                    Haptics.select()
                    phone.toggle(calendar)
                } label: {
                    HStack(spacing: 12) {
                        Circle().fill(Color.dynamic(calendar.color, calendar.color)).frame(width: 12, height: 12)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(calendar.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                            if !calendar.account.isEmpty { Text(calendar.account).font(.footnote).foregroundStyle(Color.ink2) }
                        }
                        Spacer(minLength: 8)
                        Image(systemName: shown ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(shown ? palette.accent : Color.ink3)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 50)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(shown ? .isSelected : [])
                .accessibilityHint(shown ? "Hides this calendar" : "Shows this calendar")
            }
        }
    }
}

/// The small card in the Calendar tab. Closing it is remembered.
struct ConnectCalendarPrompt: View {
    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 12) {
            IconTile(systemName: "calendar.badge.plus", size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("Add your iPhone calendars").font(.subheadline.weight(.semibold))
                Button("Connect") {
                    Haptics.tap()
                    Task { if await PhoneCalendars.shared.connect() { Haptics.success() } }
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                .buttonStyle(.plain)
                .frame(minHeight: 28)
            }
            Spacer(minLength: 4)
            Button("Hide this", systemImage: "xmark") {
                Haptics.select()
                withAnimation(.snappy) { PhoneCalendars.shared.promptDismissed = true }
            }
            .labelStyle(.iconOnly)
            .font(.footnote.weight(.bold)).foregroundStyle(Color.ink3)
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .padding(.leading, 14).padding(.vertical, 10).padding(.trailing, 4)
        .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.line))
    }
}

// MARK: - Settings

struct CalendarsCard: View {
    @Environment(\.palette) private var palette
    @State private var confirmDisconnect = false
    private var phone: PhoneCalendars { .shared }

    private var statusText: String {
        if phone.connected { return "Connected · \(phone.calendars.filter { phone.chosen.contains($0.id) }.count) of \(phone.calendars.count) shown" }
        if phone.access == .blocked { return "DayBoard isn't allowed to see your calendars" }
        return "iCloud, Google, Outlook and any other calendar on this iPhone"
    }

    var body: some View {
        @Bindable var phone = phone
        DBCard {
            CardHeader(title: "Calendars") { Chip(text: "Only on this iPhone", icon: "lock") }
            SettingLine(title: "Apple Calendar", detail: statusText, first: true) {
                if phone.connected {
                    if phone.refreshing { ProgressView() } else {
                        Button("Refresh") {
                            Haptics.tap()
                            Task { await phone.refresh(asking: true) }
                        }
                        .buttonStyle(SoftButtonStyle(small: true))
                    }
                } else if phone.access != .blocked {
                    Button("Connect") {
                        Haptics.tap()
                        Task { if await phone.connect() { Haptics.success() } }
                    }
                    .buttonStyle(AccentButtonStyle(small: true))
                }
            }
            if phone.connected {
                Divider().overlay(Color.line)
                PhoneCalendarList().padding(.vertical, 4)
                SettingLine(title: "Count as busy time", detail: "Used for free time and clash warnings") {
                    Toggle("Count as busy time", isOn: $phone.countsAsBusy).labelsHidden().tint(palette.toggle)
                }
                SettingLine(title: "Show in widgets and Live Activities", detail: "Others may see these on your Lock Screen") {
                    Toggle("Show in widgets and Live Activities", isOn: $phone.showsInWidgets).labelsHidden().tint(palette.toggle)
                }
            }
            if phone.access != .notAsked {
                SettingLine(title: "Access", detail: phone.access == .blocked ? "Turn on Calendars for DayBoard, choosing Full Access. DayBoard only reads." : "Managed in iPhone Settings") {
                    Button("Open Settings") { PhoneCalendars.openPhoneSettings() }.buttonStyle(SoftButtonStyle(small: true))
                }
            }
            if phone.on {
                Divider().overlay(Color.line)
                Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                    .font(.body.weight(.semibold)).foregroundStyle(palette.color(.rose))
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(.rect)
                    .confirmationDialog("Disconnect Apple Calendar?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
                        Button("Disconnect", role: .destructive) { withAnimation(.snappy) { phone.disconnect() } }
                    } message: { Text("DayBoard stops showing these events. Nothing in your calendars changes.") }
            }
        }
        .task { await phone.refresh() }
    }
}
