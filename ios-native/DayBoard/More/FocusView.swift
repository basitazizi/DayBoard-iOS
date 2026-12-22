import SwiftUI
import UserNotifications

/// Focus (web /focus): pick what to work on, choose lengths, then a full-screen timer with
/// breaks between rounds. Finished sessions are saved to `focus_sessions` like on the web.
struct FocusView: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(AuthStore.self) private var auth
    @Environment(\.palette) private var palette
    @AppStorage("focus-minutes") private var focusMinutes = 25
    @AppStorage("focus-break") private var breakMinutes = 5
    @AppStorage("focus-rounds") private var rounds = 1
    @AppStorage("focus-autostart") private var autoStart = true
    @State private var reason = ""
    @State private var taskID: String?
    @State private var running: FocusTimer?
    @State private var history: [FocusRecord] = []

    private var open: [WorkItem] { store.workItems().filter { !$0.done }.prefix(12).map { $0 } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                today
                setup
                if !history.isEmpty { recent }
            }
            .padding(16)
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Focus")
        .fullScreenCover(item: $running) { timer in
            FocusSessionView(timer: timer) { record in
                running = nil
                if let record { history.insert(record, at: 0) }
                Task { await store.load(userID: store.userID) }
            }
            .modifier(LookAndFeel())
        }
        .task {
            if let id = router.focusTaskID { taskID = id; router.focusTaskID = nil }
            history = await FocusHistory.load(userID: store.userID, days: 14)
        }
        .onChange(of: router.focusTaskID) {
            if let id = router.focusTaskID { taskID = id; router.focusTaskID = nil }
        }
    }

    private var today: some View {
        DBCard {
            HStack(spacing: 16) {
                Ring(value: Double(store.focusMinutesToday) / Double(store.focusGoalMinutes), size: 74, stroke: 9) {
                    Image(systemName: "timer").font(.title3.weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 3) {
                    SmallLabel(text: "Focus today")
                    Text(TodayWidget.duration(store.focusMinutesToday)).font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("of \(TodayWidget.duration(store.focusGoalMinutes)) goal").font(.subheadline).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var setup: some View {
        DBCard {
            CardHeader(title: "New session")
            VStack(alignment: .leading, spacing: 14) {
                TextField("What are you focusing on?", text: $reason)
                    .padding(12)
                    .background(Color.surface2, in: .rect(cornerRadius: 12))
                if !open.isEmpty {
                    Menu {
                        Button("Nothing in particular") { taskID = nil }
                        ForEach(open) { item in
                            Button(item.title) { taskID = item.id; if reason.isEmpty { reason = item.title } }
                        }
                    } label: {
                        HStack {
                            Image(systemName: "checklist")
                            Text(open.first { $0.id == taskID }?.title ?? "Link a task (optional)").lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.caption)
                        }
                        .foregroundStyle(taskID == nil ? Color.ink2 : .primary)
                        .padding(12)
                        .background(Color.surface2, in: .rect(cornerRadius: 12))
                    }
                }
                SmallLabel(text: "Focus")
                choices([15, 25, 45, 50, 60, 90], selection: $focusMinutes, suffix: "m")
                SmallLabel(text: "Break")
                choices([5, 10, 15], selection: $breakMinutes, suffix: "m")
                SmallLabel(text: "Rounds")
                choices([1, 2, 3, 4], selection: $rounds, suffix: "")
                Toggle("Start the next round on its own", isOn: $autoStart).tint(palette.toggle)
                    .font(.subheadline)
                Button {
                    Haptics.success()
                    running = FocusTimer(reason: reason.isEmpty ? nil : reason, taskID: taskID, focus: focusMinutes, rest: breakMinutes, rounds: rounds, autoStart: autoStart)
                } label: {
                    Label("Start \(focusMinutes) min", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentButtonStyle())
                .padding(.top, 4)
            }
        }
    }

    private func choices(_ values: [Int], selection: Binding<Int>, suffix: String) -> some View {
        HStack(spacing: 8) {
            ForEach(values, id: \.self) { value in
                let on = selection.wrappedValue == value
                Button { Haptics.select(); selection.wrappedValue = value } label: {
                    Text("\(value)\(suffix)")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(on ? palette.onAccent : .primary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background(on ? palette.accent : Color.track, in: .capsule)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var recent: some View {
        DBCard {
            CardHeader(title: "Recent sessions")
            ForEach(history.prefix(6)) { record in
                HStack {
                    IconTile(systemName: "timer", tone: .accent, size: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.reason ?? store.tasks.first { $0.id == record.taskID }?.title ?? "Focus session").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(record.startedAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Color.ink3)
                    }
                    Spacer()
                    Text(TodayWidget.duration(record.focusedSeconds / 60)).font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                .padding(.vertical, 4)
            }
        }
    }
}

/// The settings for one run of the timer.
struct FocusTimer: Identifiable {
    let id = UUID().uuidString.lowercased()
    let reason: String?
    let taskID: String?
    let focus: Int
    let rest: Int
    let rounds: Int
    let autoStart: Bool
}

/// The full-screen timer. Time is kept as an end date, so it stays right if the app is in the background.
struct FocusSessionView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    let timer: FocusTimer
    let done: (FocusRecord?) -> Void

    @State private var startedAt = Date.now
    @State private var round = 1
    @State private var onBreak = false
    @State private var endsAt = Date.now
    @State private var pausedRemaining: TimeInterval?
    @State private var focusedSeconds: TimeInterval = 0
    @State private var segmentStart = Date.now
    @State private var waiting = false
    @State private var confirmEnd = false
    @State private var finished = false

    private var length: TimeInterval { TimeInterval((onBreak ? timer.rest : timer.focus) * 60) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = pausedRemaining ?? max(0, endsAt.timeIntervalSince(context.date))
            VStack(spacing: 28) {
                HStack {
                    Chip(text: onBreak ? "Break" : "Round \(round) of \(timer.rounds)", tone: onBreak ? .green : .accent, icon: onBreak ? "cup.and.saucer.fill" : "timer")
                    Spacer()
                    Button("End") { confirmEnd = true }.buttonStyle(SoftButtonStyle(small: true))
                }
                Spacer()
                if let reason = timer.reason {
                    Text(reason).font(.title3.weight(.semibold)).multilineTextAlignment(.center).lineLimit(3)
                }
                Ring(value: waiting ? 1 : 1 - remaining / length, tone: onBreak ? .green : .accent, size: 280, stroke: 16) {
                    VStack(spacing: 6) {
                        Text(waiting ? "0:00" : clock(remaining))
                            .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                        Text(waiting ? (onBreak ? "Break's over" : "Round done") : pausedRemaining != nil ? "Paused" : onBreak ? "Rest your eyes" : "Stay with it")
                            .font(.subheadline).foregroundStyle(Color.ink2)
                    }
                }
                Spacer()
                HStack(spacing: 14) {
                    if waiting {
                        Button { next() } label: { Label(onBreak ? "Take a break" : "Start round \(round)", systemImage: "play.fill").frame(maxWidth: .infinity) }
                            .buttonStyle(AccentButtonStyle())
                    } else {
                        Button { togglePause() } label: {
                            Label(pausedRemaining == nil ? "Pause" : "Resume", systemImage: pausedRemaining == nil ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AccentButtonStyle())
                        Button { skip() } label: { Label("Skip", systemImage: "forward.end.fill") }
                            .buttonStyle(SoftButtonStyle())
                    }
                }
            }
            .padding(24)
            .onChange(of: remaining <= 0) { _, over in if over, pausedRemaining == nil, !waiting { phaseEnded() } }
        }
        .background(Color.page.ignoresSafeArea())
        .onAppear { begin() }
        .onDisappear {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Reminders.focusID])
            LiveActivities.shared.setFocus(nil)
        }
        .confirmationDialog("End this session?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Save and end") { finish() }
            Button("Discard", role: .destructive) { done(nil) }
        } message: {
            Text("You've focused for \(Int(totalFocused() / 60)) min.")
        }
        .persistentSystemOverlays(.hidden)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func begin() {
        startedAt = .now
        startSegment()
    }

    private func startSegment() {
        waiting = false
        pausedRemaining = nil
        segmentStart = .now
        endsAt = .now.addingTimeInterval(length)
        notify(at: endsAt)
        showLive()
    }

    /// Puts this round on the Lock Screen and in the Dynamic Island.
    private func showLive() {
        let tint = store.liveTint(onBreak ? .green : .accent)
        let title = timer.reason ?? store.tasks.first { $0.id == timer.taskID }?.title ?? "Focus session"
        var item = DayBoardActivity.Item(
            id: "focus-\(timer.id)", title: onBreak ? "Break" : title, detail: onBreak ? title : "Focus",
            label: "Focus", icon: onBreak ? "cup.and.saucer.fill" : "timer", time: "Round \(round) of \(timer.rounds)",
            start: segmentStart, end: endsAt, tintLight: tint.light, tintDark: tint.dark)
        item.pausedSeconds = waiting ? Int(length) : pausedRemaining.map { Int($0.rounded(.up)) }
        LiveActivities.shared.setFocus(.init(item: item, done: { await finish()?.value }, skip: { waiting ? next() : skip() }))
    }

    private func notify(at date: Date) {
        let content = UNMutableNotificationContent()
        content.title = onBreak ? "Break's over" : "Focus round done"
        content.body = onBreak ? "Ready for the next round?" : "Nice work. Take a break."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        let request = UNNotificationRequest(identifier: Reminders.focusID, content: content, trigger: trigger)
        Task {
            // iOS drops the alert without a word if it never asked for permission.
            if await Reminders.status() == .unknown { await Reminders.requestPermission() }
            // Paused, ended or moved on while the question was open: this alert is out of date.
            guard !finished, pausedRemaining == nil, !waiting, date == endsAt, date > .now else { return }
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    private func totalFocused() -> TimeInterval {
        guard !onBreak, !waiting else { return focusedSeconds }
        let running = pausedRemaining.map { length - $0 } ?? Date.now.timeIntervalSince(segmentStart)
        return focusedSeconds + max(0, min(running, length))
    }

    private func togglePause() {
        Haptics.tap()
        if let left = pausedRemaining {
            pausedRemaining = nil
            endsAt = .now.addingTimeInterval(left)
            segmentStart = .now.addingTimeInterval(-(length - left))
            notify(at: endsAt)
        } else {
            pausedRemaining = max(0, endsAt.timeIntervalSinceNow)
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Reminders.focusID])
        }
        showLive()
    }

    private func phaseEnded() {
        guard !finished else { return }
        Haptics.success()
        if !onBreak {
            focusedSeconds += length
            if round >= timer.rounds { finish(); return }
            onBreak = true
        } else {
            onBreak = false
            round += 1
        }
        if timer.autoStart { startSegment() } else { waiting = true; showLive() }
    }

    private func next() { startSegment() }

    private func skip() {
        Haptics.tap()
        if onBreak {
            onBreak = false
            round += 1
            startSegment()
        } else {
            focusedSeconds = totalFocused()
            if round >= timer.rounds { finish(); return }
            onBreak = true
            pausedRemaining = nil
            startSegment()
        }
    }

    /// Saves the session. Returns the save, so the Live Activity's Done can wait for it.
    @discardableResult private func finish() -> Task<Void, Never>? {
        guard !finished else { return nil }
        finished = true
        let seconds = Int(totalFocused())
        LiveActivities.shared.setFocus(nil)
        guard seconds >= 60 else { done(nil); return nil }
        let record = FocusRecord(id: timer.id, startedAt: startedAt, focusedSeconds: seconds, taskID: timer.taskID, reason: timer.reason)
        store.celebrate()
        return Task {
            do {
                try await FocusHistory.save(record, ended: .now, plannedMinutes: timer.focus, breakMinutes: timer.rest, rounds: timer.rounds, sound: "none", userID: store.userID)
                store.show(message: "Saved \(seconds / 60) min of focus")
            } catch {
                store.show(error: "Couldn't save this session.")
            }
            done(record)
        }
    }
}
