import Foundation
import UserNotifications

/// "Remind me before things start" (web Settings → Reminders): a local notification a few minutes
/// before classes, events, exams, study sessions and timed deadlines. They are kept up to date
/// whenever something on the board changes. Which ones to set is worked out in ReminderPlan.swift.
enum Reminders {
    /// The "Focus round done" alert. The focus timer sets and clears it, so refreshing reminders leaves it alone.
    static let focusID = "dayboard-focus"
    static let testID = "dayboard-test"

    typealias Status = ReminderPlan.Permission

    static func status() async -> Status {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        default: .unknown
        }
    }

    @discardableResult
    static func requestPermission() async -> Status {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        return await status()
    }

    /// Asks iOS on this phone if reminders are already switched on for the account but iOS never
    /// asked here (a new install, or a switch turned on from the web or Android).
    static func askIfNeeded(_ store: DataStore) async {
        guard store.settingsReadable, ReminderPlan.shouldAsk(remindersOn: store.reminders || store.morningPlan, permission: await status()) else { return }
        if await requestPermission() == .granted { await reschedule(store) }
    }

    // MARK: Keeping them up to date

    private static var waiting: Task<Void, Never>?
    private static var running: Task<Void, Never>?

    /// Refreshes shortly after a change. Several changes in a row lead to one refresh.
    static func refreshSoon(_ store: DataStore) {
        waiting?.cancel()
        waiting = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await reschedule(store)
        }
    }

    /// Makes the waiting reminders match the board. One refresh runs at a time, so an older one can't
    /// put back something a newer one took away.
    static func reschedule(_ store: DataStore) async {
        let earlier = running
        let task = Task {
            await earlier?.value
            await apply(store)
        }
        running = task
        await task.value
    }

    private static func apply(_ store: DataStore) async {
        // Without the board and its settings (offline at launch), keep the reminders already set.
        guard store.phase == .ready, store.settingsReadable else { return }
        let center = UNUserNotificationCenter.current()
        let allowed = store.reminders || store.morningPlan ? await status() == .granted : false
        let timed = allowed ? ReminderPlan.reminders(for: entries(store), groups: store.reminderGroups, lead: store.reminderLead, now: .now) : []
        let wanted = ReminderPlan.together(timed, allowed && store.morningPlan ? ReminderPlan.mornings(mornings(store), now: .now) : [])
        let ids = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: ReminderPlan.outdated(waiting: ids, keeping: wanted, except: [focusID, testID]))
        for reminder in wanted {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body ?? (reminder.isDue
                ? "Due at \(DayKey.timeLabel(reminder.minute))"
                : "Starts at \(DayKey.timeLabel(reminder.minute))" + (reminder.detail.isEmpty ? "" : " · \(reminder.detail)"))
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fire)
            // The same id replaces the earlier version, so a changed time never leaves two behind.
            try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    private static func entries(_ store: DataStore) -> [ReminderPlan.Entry] {
        (0..<ReminderPlan.days).flatMap { offset -> [ReminderPlan.Entry] in
            let day = DayKey.adding(offset, to: DayKey.today)
            return store.ownAgenda(on: day).compactMap { entry in
                guard !entry.done, !entry.allDay, let minute = entry.start ?? entry.due else { return nil }
                return .init(id: entry.id, day: day, title: entry.title, detail: entry.detail, minute: minute, isDue: entry.start == nil,
                             group: entry.kind == .task ? .tasks : entry.kind == .exam || entry.kind == .assignment ? .exams : .classes)
            }
        }
    }

    /// "4 things today, first up Biology at 10:00 AM" for each of the next days. DayBoard's own things only:
    /// events from the iPhone's calendars never go into a notification.
    private static func mornings(_ store: DataStore) -> [(day: String, body: String)] {
        (0..<ReminderPlan.days).map { offset in
            let day = DayKey.adding(offset, to: DayKey.today)
            let entries = store.ownAgenda(on: day).filter { !$0.done }
            guard !entries.isEmpty else { return (day, "") }
            let first = entries.first { $0.start != nil && !$0.allDay }
            return (day, "\(entries.count) thing\(entries.count == 1 ? "" : "s") today"
                + (first.map { ", first up \($0.title) at \(DayKey.timeLabel($0.start!))" } ?? ": \(entries[0].title)" + (entries.count > 1 ? " and more" : "")) + ".")
        }
    }

    /// A real notification through iOS, a few seconds from now, so there's time to lock the phone.
    static func sendTest() async -> Bool {
        guard await status() == .granted else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Reminders are working"
        content.body = "This is how DayBoard will remind you."
        content.sound = .default
        do {
            try await UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: testID, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)))
            return true
        } catch { return false }
    }

    /// After signing out, the phone shouldn't keep announcing that account's plans.
    static func clear() async {
        waiting?.cancel()
        await running?.value
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier)
        center.removePendingNotificationRequests(withIdentifiers: ReminderPlan.outdated(waiting: ids, keeping: [], except: [focusID, testID]))
    }
}

/// Without this, iOS stays silent about a reminder that arrives while DayBoard is open.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // The focus screen already shows when a round is over.
        notification.request.identifier == "dayboard-focus" ? [] : [.banner, .list, .sound]
    }
}
