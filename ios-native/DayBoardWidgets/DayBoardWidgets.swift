import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct DayBoardWidgets: WidgetBundle {
    var body: some Widget {
        DayBoardTodayWidget()
        DayBoardLiveActivity()
    }
}

/// The current or next item on the Lock Screen and in the Dynamic Island.
struct DayBoardLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DayBoardActivity.self) { context in
            LockScreenView(shown: context.state.current(isStale: context.isStale))
        } dynamicIsland: { context in
            let shown = context.state.current(isStale: context.isStale)
            let tint = Color(hex: shown.item.tintDark)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: shown.item.icon)
                        .font(.title2.weight(.semibold)).foregroundStyle(tint)
                        .padding(.leading, 6).padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        Countdown(shown: shown)
                            .font(.title2.weight(.semibold)).foregroundStyle(tint)
                            .frame(maxWidth: 92, alignment: .trailing)
                        Text(shown.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.trailing, 6).padding(.top, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(shown.item.title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 10) {
                        Text(shown.item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        Actions(item: shown.item, tint: tint, onTint: Color.readable(on: shown.item.tintDark))
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: shown.item.icon).foregroundStyle(tint)
            } compactTrailing: {
                Countdown(shown: shown).foregroundStyle(tint).frame(maxWidth: 54, alignment: .trailing)
            } minimal: {
                Image(systemName: shown.item.icon).foregroundStyle(tint)
            }
            .keylineTint(tint)
        }
    }
}

private struct LockScreenView: View {
    @Environment(\.colorScheme) private var scheme
    let shown: DayBoardActivity.Shown

    var body: some View {
        let hex = scheme == .dark ? shown.item.tintDark : shown.item.tintLight
        let tint = Color(hex: hex)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: shown.item.icon)
                    .font(.title3.weight(.semibold)).foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.15), in: .rect(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shown.item.title).font(.headline).lineLimit(1)
                    Text(shown.item.subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Countdown(shown: shown).font(.title2.weight(.semibold)).foregroundStyle(tint)
                        .frame(maxWidth: 100, alignment: .trailing)
                    Text(shown.status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if shown.phase == .running, shown.item.pausedSeconds == nil, let end = shown.item.end, shown.item.start < end {
                ProgressView(timerInterval: shown.item.start...end, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(tint)
            }
            Actions(item: shown.item, tint: tint, onTint: Color.readable(on: hex))
            if shown.phase == .running, let next = shown.next {
                Text("Next: \(next.title) · \(next.time)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(16)
    }
}

private struct Actions: View {
    let item: DayBoardActivity.Item
    let tint: Color
    let onTint: Color

    var body: some View {
        HStack(spacing: 10) {
            Button(intent: LiveActivityDoneIntent(itemID: item.id)) {
                Label("Done", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 36)
                    .foregroundStyle(onTint).background(tint, in: .capsule)
            }
            .accessibilityLabel("Done with \(item.title)")
            Button(intent: LiveActivitySkipIntent(itemID: item.id)) {
                Label("Skip", systemImage: "forward.end.fill").frame(maxWidth: .infinity, minHeight: 36)
                    .background(.primary.opacity(0.14), in: .capsule)
            }
            .accessibilityLabel("Skip \(item.title)")
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.plain)
    }
}

/// Counts down by itself, without the app running.
private struct Countdown: View {
    let shown: DayBoardActivity.Shown

    var body: some View {
        Group {
            if let seconds = shown.item.pausedSeconds {
                Text(String(format: "%d:%02d", seconds / 60, seconds % 60))
            } else if let target, shown.phase != .over {
                // The lower bound only has to be in the past; the text stops at 0:00.
                Text(timerInterval: min(target, .now)...target, countsDown: true)
            } else {
                Image(systemName: shown.item.isDeadline ? "exclamationmark" : "checkmark")
            }
        }
        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        .multilineTextAlignment(.trailing)
    }

    private var target: Date? { shown.phase == .running ? shown.item.end : shown.item.start }
}

private extension DayBoardActivity.Shown {
    var status: String {
        if item.pausedSeconds != nil { return "Paused" }
        switch phase {
        case .upcoming: return item.isDeadline ? "due in" : "starts in"
        case .running: return "left"
        case .over: return item.isDeadline ? "Due now" : item.end == nil ? "Started" : "Finished"
        }
    }
}

private extension DayBoardActivity.Item {
    var subtitle: String { [time, detail.isEmpty ? label : detail].filter { !$0.isEmpty }.joined(separator: " · ") }
}

extension Color {
    private static func parts(_ hex: String) -> (Double, Double, Double) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        return (Double((value >> 16) & 0xff) / 255, Double((value >> 8) & 0xff) / 255, Double(value & 0xff) / 255)
    }

    init(hex: String) {
        let (r, g, b) = Self.parts(hex)
        self.init(red: r, green: g, blue: b)
    }

    /// Black or white text, whichever shows up on the colour.
    static func readable(on hex: String) -> Color {
        let (r, g, b) = parts(hex)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.5 ? .black : .white
    }
}
