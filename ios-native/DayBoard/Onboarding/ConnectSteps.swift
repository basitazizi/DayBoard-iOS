import SwiftUI

// The last two setup steps: the iPhone's own calendars, and reminders. Both can be skipped, and iOS is
// only asked for permission after the person presses the button that needs it.

struct CalendarStep: View {
    @Environment(\.palette) private var palette
    let onNext: () -> Void
    @State private var asking = false

    private var phone: PhoneCalendars { .shared }
    private var blocked: Bool { phone.access == .blocked }

    var body: some View {
        if phone.connected || blocked {
            SetupPage(button: "Continue", action: onNext) { content }
        } else {
            SetupPage(button: "Connect Apple Calendar", action: connect, later: ("Maybe later", onNext)) { content }
        }
    }

    private func connect() {
        guard !asking else { return }
        Haptics.tap()
        asking = true
        Task {
            if await phone.connect() { Haptics.success() }
            asking = false
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            if phone.connected {
                SetupHeading(title: "Which calendars?", detail: "Pick the ones to show beside your day. Change it any time in Settings.")
                DBCard { PhoneCalendarList() }
            } else {
                SetupHeading(title: "See your whole day together", detail: "Your iPhone calendars beside your classes and tasks.")
                DBCard {
                    CardHeader(title: "Tuesday")
                    VStack(alignment: .leading, spacing: 14) {
                        row("Data Structures", "Class · \(DayKey.timeLabel(600))", tone: .blue, phone: false)
                        row("Dentist", "Personal calendar · \(DayKey.timeLabel(810))", tone: .rose, phone: true)
                        row("Lab 3 report", "Task · due \(DayKey.timeLabel(1020))", tone: .amber, phone: false)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Example: a class, a dentist visit from your own calendar and a task, in one day")
                if blocked {
                    Label("Calendars are off for DayBoard. You can allow them later in Settings, under Calendars.", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(Color.ink2)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        line("checkmark", "Warns about clashes and finds real free time")
                        line("checkmark", "Works with iCloud, Google and Outlook calendars on this iPhone")
                        line("lock.fill", "Look only. Events stay on this iPhone")
                    }
                }
            }
        }
        .animation(.smooth, value: phone.connected)
    }

    private func row(_ title: String, _ detail: String, tone: Tone, phone: Bool) -> some View {
        HStack(spacing: 12) {
            Group {
                if phone {
                    VStack(spacing: 3) { ForEach(0..<4, id: \.self) { _ in Capsule().fill(palette.color(tone)) } }.frame(width: 4)
                } else { Stripe(tone: tone) }
            }
            .frame(height: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.body.weight(.semibold))
                    if phone { PhoneBadge() }
                }
                Text(detail).font(.footnote).foregroundStyle(Color.ink2)
            }
        }
    }

    private func line(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(palette.accent).frame(width: 18).accessibilityHidden(true)
            Text(text).font(.subheadline)
        }
    }
}

struct RemindStep: View {
    @Environment(\.palette) private var palette
    /// Nil until the person turns reminders on.
    @Binding var kinds: Set<String>?
    let onNext: () -> Void
    @State private var chosen = Set(ReminderPlan.Group.allCases)
    @State private var asking = false

    var body: some View {
        SetupPage(button: "Turn on reminders", action: turnOn, later: ("Not now", { kinds = nil; onNext() })) {
            VStack(alignment: .leading, spacing: 20) {
                SetupHeading(title: "A nudge before things start", detail: "Pick what's worth a reminder. Change it any time.")
                HStack(spacing: 12) {
                    LogoMark(size: 24).frame(width: 40, height: 40).background(Color.surface, in: .rect(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Data Structures").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("now").font(.caption).foregroundStyle(Color.ink2)
                        }
                        Text("Starts at \(DayKey.timeLabel(600)) · Hall B").font(.subheadline)
                    }
                }
                .padding(14)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Example reminder: Data Structures starts at \(DayKey.timeLabel(600)), Hall B")
                DBCard {
                    VStack(spacing: 0) {
                        toggle(.classes, "Classes and events", first: true)
                        toggle(.exams, "Exams and assignments")
                        toggle(.tasks, "Tasks with a time")
                    }
                }
            }
        }
    }

    private func toggle(_ group: ReminderPlan.Group, _ title: String, first: Bool = false) -> some View {
        SettingLine(title: title, first: first) {
            Toggle(title, isOn: Binding(get: { chosen.contains(group) }, set: { on in
                if on { chosen.insert(group) } else { chosen.remove(group) }
            }))
            .labelsHidden().tint(palette.toggle)
        }
    }

    private func turnOn() {
        guard !asking else { return }
        Haptics.tap()
        guard !chosen.isEmpty else { kinds = nil; return onNext() }
        asking = true
        kinds = Set(chosen.map(\.rawValue))
        Task {
            await Reminders.requestPermission()
            asking = false
            onNext()
        }
    }
}
