import SwiftUI
import WidgetKit

// Keeps the Home Screen and Lock Screen widgets up to date. The app writes a small summary of
// today to the App Group (Shared/WidgetSnapshot.swift) and asks iOS to redraw the widgets, but
// only when something the widgets show has changed.

extension DataStore {
    /// Today in the form the widgets read.
    func widgetSnapshot(now: Date = .now) -> WidgetSnapshot {
        let day = DayKey.key(now)
        let nowMinute = Self.minutes(of: now)
        let items = glanceAgenda(on: day).map { widgetItem($0, on: day) }

        // Work due in the next week, soonest first.
        var dueSoon: [WidgetSnapshot.Item] = []
        for offset in 1...7 where dueSoon.count < 5 {
            let key = DayKey.adding(offset, to: day)
            let label = offset == 1 ? "Tomorrow" : (DayKey.date(key)?.formatted(.dateTime.weekday(.abbreviated)) ?? key)
            for entry in ownAgenda(on: key) where entry.canComplete && !entry.done && dueSoon.count < 5 {
                var item = widgetItem(entry, on: key)
                item.dayLabel = label
                dueSoon.append(item)
            }
        }

        let free = freeSlots(on: day, from: max(Self.roundUp(nowMinute + 15), 8 * 60), minLength: 30, agenda: glanceAgenda(on: day)).first
        let accent = liveTint(.accent)
        return WidgetSnapshot(day: day, items: items, dueSoon: dueSoon,
                              freeStart: free?.0, freeEnd: free?.1,
                              freeLabel: free.map { Estimates.label($0.1 - $0.0) },
                              accentLight: accent.light, accentDark: accent.dark, signedIn: true)
    }

    private func widgetItem(_ entry: AgendaEntry, on day: String) -> WidgetSnapshot.Item {
        let tint = liveTint(entry)
        let start = entry.allDay ? nil : (entry.start ?? entry.due)
        return .init(id: liveID(entry, on: day), title: entry.title, time: entry.timeText, detail: entry.detail,
                     icon: entry.kind == .task ? "checklist" : entry.icon,
                     start: start, end: entry.allDay ? nil : entry.end,
                     allDay: entry.allDay, done: entry.done, canComplete: entry.canComplete,
                     isExam: entry.kind == .exam, tintLight: tint.light, tintDark: tint.dark)
    }
}

enum WidgetSync {
    /// Writes today's summary and redraws the widgets if it changed. Cheap to call often.
    @MainActor static func write(_ store: DataStore) {
        guard store.phase == .ready else { return }
        if WidgetStore.save(store.widgetSnapshot()) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        }
    }

    /// After signing out the widgets shouldn't keep showing your day.
    static func clear() {
        WidgetStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
    }
}
