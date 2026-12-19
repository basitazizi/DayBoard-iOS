import AppIntents
import SwiftUI
import WidgetKit

// The Today widget: what's next and how much of the day is done, on the Home Screen (small,
// medium, large) and the Lock Screen (circle, rectangle, one line above the clock).
// It reads what the app saved (Shared/WidgetSnapshot.swift) and never goes online itself.

struct DayBoardTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: TodayProvider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Today")
        .description("What's next, how much is done and what's due soon.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Timeline

nonisolated struct TodayEntry: TimelineEntry {
    let date: Date
    /// Nil when the app hasn't saved anything the widget can read.
    let snapshot: WidgetSnapshot?

    var minute: Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    var dayKey: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    enum Status { case ready(WidgetSnapshot), signedOut, stale, empty }

    var status: Status {
        guard let snapshot else { return .empty }
        if !snapshot.signedIn { return .signedOut }
        if snapshot.day != dayKey { return .stale }
        return .ready(snapshot)
    }
}

nonisolated struct TodayProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayEntry { TodayEntry(date: .now, snapshot: WidgetSnapshot.sample) }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        // The widget gallery shows the sample until DayBoard has saved a day.
        let saved = WidgetStore.load()
        completion(TodayEntry(date: .now, snapshot: context.isPreview && saved?.signedIn != true ? WidgetSnapshot.sample : saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let now = Date.now
        let snapshot = WidgetStore.load()
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(3600)
        let startOfDay = calendar.startOfDay(for: now)

        // Redraw by itself whenever something starts or ends, and at midnight.
        var dates = [now]
        for minute in snapshot?.changeMinutes ?? [] {
            let date = startOfDay.addingTimeInterval(TimeInterval(minute * 60))
            if date > now, date < midnight { dates.append(date) }
        }
        dates.append(midnight)
        let entries = dates.prefix(40).map { TodayEntry(date: $0, snapshot: snapshot) }
        // Check again within the hour in case the app saved something new while closed.
        completion(Timeline(entries: entries, policy: .after(min(midnight, now.addingTimeInterval(3600)))))
    }
}

// MARK: - Views

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayEntry

    var body: some View {
        switch entry.status {
        case let .ready(snapshot):
            switch family {
            case .systemSmall: SmallView(snapshot: snapshot, minute: entry.minute)
            case .systemMedium: MediumView(snapshot: snapshot, minute: entry.minute)
            case .systemLarge: LargeView(snapshot: snapshot, minute: entry.minute, date: entry.date)
            case .accessoryCircular: CircularView(snapshot: snapshot, minute: entry.minute)
            case .accessoryRectangular: RectangularView(snapshot: snapshot, minute: entry.minute)
            case .accessoryInline: InlineView(snapshot: snapshot, minute: entry.minute)
            default: SmallView(snapshot: snapshot, minute: entry.minute)
            }
        case .signedOut:
            Prompt(icon: "person.crop.circle", text: "Sign in to DayBoard")
        case .stale, .empty:
            Prompt(icon: "arrow.clockwise", text: "Open DayBoard to load your day")
        }
    }
}

/// When there's nothing to show yet.
private struct Prompt: View {
    @Environment(\.widgetFamily) private var family
    let icon: String
    let text: String

    var body: some View {
        switch family {
        case .accessoryInline:
            Label(text, systemImage: icon)
        case .accessoryCircular:
            Image(systemName: icon).font(.title2.weight(.semibold)).widgetAccentable()
                .accessibilityLabel(text)
        default:
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                Text(text).font(.subheadline.weight(.semibold)).lineLimit(3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}

/// Home Screen, small: the progress ring and the next thing.
private struct SmallView: View {
    @Environment(\.colorScheme) private var scheme
    let snapshot: WidgetSnapshot
    let minute: Int

    var body: some View {
        let next = snapshot.upcoming(at: minute).first
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                ProgressRing(snapshot: snapshot, minute: minute, size: 40)
                Spacer(minLength: 0)
                Text("Today").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let next {
                Text(next.start != nil && (next.start ?? 0) <= minute && !next.canComplete ? "NOW" : "NEXT")
                    .font(.caption2.weight(.bold)).tracking(0.6)
                    .foregroundStyle(Color(hex: next.tint(scheme)))
                Text(next.title).font(.headline).lineLimit(2)
                Text(next.time).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else {
                AllClear(snapshot: snapshot)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Home Screen, medium: the next three things with checkboxes, and the next free time.
private struct MediumView: View {
    let snapshot: WidgetSnapshot
    let minute: Int

    var body: some View {
        let upcoming = snapshot.upcoming(at: minute)
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                ProgressRing(snapshot: snapshot, minute: minute, size: 52)
                Text("\(snapshot.finished(at: minute)) of \(snapshot.counted.count)")
                    .font(.caption.weight(.semibold))
                Text("done").font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 60, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                if upcoming.isEmpty {
                    AllClear(snapshot: snapshot)
                } else {
                    ForEach(upcoming.prefix(3)) { ItemRow(item: $0) }
                }
                Spacer(minLength: 0)
                if upcoming.count < 3, let free = snapshot.freeLabel, let start = snapshot.freeStart {
                    FreeLine(label: free, start: start)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Home Screen, large: the rest of today, free time and what's due soon.
private struct LargeView: View {
    let snapshot: WidgetSnapshot
    let minute: Int
    let date: Date

    var body: some View {
        let upcoming = snapshot.upcoming(at: minute)
        let room = snapshot.dueSoon.isEmpty ? 7 : 5
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Today").font(.headline)
                    Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(snapshot.finished(at: minute))/\(snapshot.counted.count)").font(.caption.weight(.semibold)).monospacedDigit()
                ProgressRing(snapshot: snapshot, minute: minute, size: 30)
            }
            if upcoming.isEmpty {
                AllClear(snapshot: snapshot)
            } else {
                ForEach(upcoming.prefix(room)) { ItemRow(item: $0) }
                if upcoming.count > room {
                    Text("+\(upcoming.count - room) more").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let free = snapshot.freeLabel, let start = snapshot.freeStart {
                FreeLine(label: free, start: start)
            }
            Spacer(minLength: 0)
            if !snapshot.dueSoon.isEmpty {
                Text("DUE SOON").font(.caption2.weight(.bold)).tracking(0.6).foregroundStyle(.secondary)
                ForEach(snapshot.dueSoon.prefix(3)) { ItemRow(item: $0, showDay: true) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Lock Screen circle: how much of today is done.
private struct CircularView: View {
    let snapshot: WidgetSnapshot
    let minute: Int

    var body: some View {
        Gauge(value: snapshot.progress(at: minute)) {
            Image(systemName: "checklist")
        } currentValueLabel: {
            Text("\(snapshot.finished(at: minute))/\(snapshot.counted.count)").monospacedDigit()
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .widgetAccentable()
        .accessibilityLabel("\(snapshot.finished(at: minute)) of \(snapshot.counted.count) done today")
    }
}

/// Lock Screen rectangle: the next thing and when.
private struct RectangularView: View {
    let snapshot: WidgetSnapshot
    let minute: Int

    var body: some View {
        let upcoming = snapshot.upcoming(at: minute)
        VStack(alignment: .leading, spacing: 1) {
            if let next = upcoming.first {
                Label(next.title, systemImage: next.icon).font(.headline).widgetAccentable().lineLimit(1)
                Text([next.time, next.detail].filter { !$0.isEmpty }.joined(separator: " · ")).lineLimit(1)
                if upcoming.count > 1 {
                    Text("Then \(upcoming[1].title)").foregroundStyle(.secondary).lineLimit(1)
                }
            } else {
                Label("All clear", systemImage: "checkmark.circle").font(.headline).widgetAccentable()
                Text("\(snapshot.finished(at: minute)) of \(snapshot.counted.count) done").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Lock Screen, the line above the clock.
private struct InlineView: View {
    let snapshot: WidgetSnapshot
    let minute: Int

    var body: some View {
        if let next = snapshot.upcoming(at: minute).first {
            Label("\(next.title) · \(next.start.map { _ in next.time } ?? "Today")", systemImage: next.icon)
        } else {
            Label("All clear today", systemImage: "checkmark.circle")
        }
    }
}

// MARK: - Pieces

/// One line: a checkbox for work (ticks it in DayBoard), else a coloured bar.
private struct ItemRow: View {
    @Environment(\.colorScheme) private var scheme
    let item: WidgetSnapshot.Item
    var showDay = false

    var body: some View {
        let tint = Color(hex: item.tint(scheme))
        HStack(spacing: 8) {
            if item.canComplete {
                Button(intent: WidgetToggleIntent(itemID: item.id)) {
                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(tint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.done ? "Mark \(item.title) not done" : "Mark \(item.title) done")
            } else {
                Capsule().fill(tint).frame(width: 4, height: 26)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .strikethrough(item.done)
                    if item.isExam {
                        Text("EXAM").font(.system(size: 9, weight: .heavy))
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(tint.opacity(0.18), in: .capsule)
                            .foregroundStyle(tint)
                    }
                }
                Text(showDay ? "\(item.dayLabel ?? "") · \(item.time)" : item.time)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

private struct ProgressRing: View {
    @Environment(\.colorScheme) private var scheme
    let snapshot: WidgetSnapshot
    let minute: Int
    let size: CGFloat

    var body: some View {
        let accent = Color(hex: scheme == .dark ? snapshot.accentDark : snapshot.accentLight)
        ZStack {
            Circle().stroke(accent.opacity(0.18), lineWidth: size * 0.13)
            Circle().trim(from: 0, to: snapshot.progress(at: minute))
                .stroke(accent, style: StrokeStyle(lineWidth: size * 0.13, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((snapshot.progress(at: minute) * 100).rounded()))%")
                .font(.system(size: size * 0.24, weight: .bold)).monospacedDigit()
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(snapshot.finished(at: minute)) of \(snapshot.counted.count) done")
    }
}

private struct FreeLine: View {
    let label: String
    let start: Int

    var body: some View {
        Label("\(label) free at \(WidgetTime.label(start))", systemImage: "cup.and.saucer")
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
    }
}

private struct AllClear: View {
    let snapshot: WidgetSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("All clear", systemImage: "checkmark.circle.fill").font(.headline)
            Text(snapshot.counted.isEmpty ? "Nothing planned today" : "Nothing left for today")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Times for the free line. The app already formatted every other time in the person's style;
/// this follows the phone's own 12/24-hour setting.
nonisolated enum WidgetTime {
    static func label(_ minutes: Int) -> String {
        let date = Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(minutes * 60))
        return date.formatted(date: .omitted, time: .shortened)
    }
}

nonisolated extension WidgetSnapshot.Item {
    func tint(_ scheme: ColorScheme) -> String { scheme == .dark ? tintDark : tintLight }
}

// MARK: - Sample

nonisolated extension WidgetSnapshot {
    /// What the widget gallery shows before DayBoard has saved a day.
    static var sample: WidgetSnapshot {
        func item(_ id: String, _ title: String, _ time: String, _ icon: String, start: Int?, end: Int? = nil,
                  done: Bool = false, work: Bool = false, exam: Bool = false, tint: String = "6D5EF5", day: String? = nil) -> Item {
            Item(id: id, title: title, time: time, detail: "", icon: icon, start: start, end: end, allDay: false,
                 done: done, canComplete: work, isExam: exam, tintLight: tint, tintDark: tint, dayLabel: day)
        }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: .now)
        let today = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return WidgetSnapshot(
            day: today,
            items: [
                item("a", "Morning run", "7 AM – 7:30 AM", "calendar", start: 420, end: 450, tint: "1FA971"),
                item("b", "Biology", "9 AM – 10:15 AM", "graduationcap", start: 540, end: 615, tint: "1E9BB0"),
                item("c", "Read chapter 5", "Due 2 PM", "checklist", start: 840, work: true),
                item("d", "Calculus quiz", "4 PM – 5 PM", "pencil.and.list.clipboard", start: 960, end: 1020, exam: true, tint: "E0457B"),
                item("e", "Email Ms. Lee", "Any time", "checklist", start: nil, done: true, work: true)
            ],
            dueSoon: [item("f", "Lab report", "Due 11:59 PM", "doc.text", start: 1439, work: true, tint: "D9861C", day: "Tomorrow")],
            freeStart: 630, freeEnd: 840, freeLabel: "3h 30m",
            accentLight: "6D5EF5", accentDark: "8B7FFF", signedIn: true)
    }
}
