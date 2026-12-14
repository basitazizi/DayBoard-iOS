import Foundation
import UserNotifications

/// "Remind me before things start" (web Settings → Reminders): a local notification a few minutes
/// before classes, events, exams, study sessions and timed deadlines. Rescheduled whenever data loads.
enum Reminders {
    /// The "Focus round done" alert. The focus timer sets and clears it, so refreshing reminders leaves it alone.
    static let focusID = "dayboard-focus"

    enum Status { case unknown, granted, denied }

    static func status() async -> Status {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .granted
        case .denied: .denied
        default: .unknown
        }
    }

    static func requestPermission() async -> Status {
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        return granted ? .granted : .denied
    }

    /// Replaces DayBoard's pending reminders with ones for the next week (iOS keeps at most 64).
    static func reschedule(_ store: DataStore) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("dayboard-") && $0 != focusID }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard store.reminders, await status() == .granted else { return }

        let lead = store.reminderLead
        let now = Date.now
        var scheduled = 0
        for offset in 0..<7 {
            let day = DayKey.adding(offset, to: DayKey.today)
            for entry in store.agenda(on: day) where !entry.done && !entry.allDay {
                guard let minute = entry.start ?? entry.due, scheduled < 60 else { continue }
                let fire = DayKey.dateTime(day, String(format: "%02d:%02d", minute / 60, minute % 60)).addingTimeInterval(TimeInterval(-lead * 60))
                guard fire > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = entry.title
                content.body = entry.start != nil
                    ? "Starts at \(DayKey.timeLabel(minute))" + (entry.detail.isEmpty ? "" : " · \(entry.detail)")
                    : "Due at \(DayKey.timeLabel(minute))"
                content.sound = .default
                let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let request = UNNotificationRequest(identifier: "dayboard-\(entry.id)-\(day)", content: content,
                                                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                try? await center.add(request)
                scheduled += 1
            }
        }
    }
}
