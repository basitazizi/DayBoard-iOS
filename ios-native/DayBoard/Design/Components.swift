import SwiftUI

/// A rounded card on the grouped background, used by every Today widget.
struct Card<Content: View>: View {
    var title: String?
    var icon: String?
    var trailing: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 6) {
                    if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)) }
                    Text(title).font(.footnote.weight(.semibold))
                    Spacer(minLength: 8)
                    if let trailing { Text(trailing).font(.footnote).foregroundStyle(.secondary) }
                }
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
    }
}

/// One line of an agenda, like the web's AgendaRow: time, a coloured stripe, title and detail, and a
/// checkbox for things that can be finished.
struct AgendaRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let entry: AgendaEntry
    var showsTime = true
    var clash: String?
    var onToggle: (() -> Void)?

    private var timeText: String {
        if entry.allDay { return "All day" }
        if let start = entry.start { return DayKey.timeLabel(start) }
        if let due = entry.due { return DayKey.timeLabel(due) }
        return "Any time"
    }

    private var subtitle: String {
        var parts: [String] = []
        if let start = entry.start, let end = entry.end { parts.append("\(DayKey.timeLabel(start)) – \(DayKey.timeLabel(end))") }
        if !entry.detail.isEmpty { parts.append(entry.detail) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsTime {
                VStack(alignment: .leading, spacing: 0) {
                    Text(timeText).font(.footnote.weight(.semibold)).monospacedDigit()
                    if entry.start == nil, entry.due != nil {
                        Text("due").font(.caption2.weight(.medium)).foregroundStyle(Color.ink3)
                    }
                }
                .timeWidth(66)
            }
            EntryStripe(entry: entry).frame(height: 38)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.title)
                        .font(.body.weight(.semibold))
                        .strikethrough(entry.done, color: .secondary)
                        .foregroundStyle(entry.done ? Color.ink3 : .primary)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    if entry.imported { CanvasBadge() }
                    if entry.phoneEvent != nil { PhoneBadge() }
                }
                if !subtitle.isEmpty {
                    Text(subtitle).font(.footnote).foregroundStyle(Color.ink2).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                }
                if let clash { ClashLabel(text: clash) }
            }
            Spacer(minLength: 4)
            if entry.planned {
                Image(systemName: "sparkles").font(.caption.weight(.semibold)).foregroundStyle(palette.accent)
                    .accessibilityLabel("Planned for you")
            }
            if let onToggle, entry.kind == .task || entry.kind == .assignment {
                Button(action: onToggle) { CheckCircle(done: entry.done) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(entry.done ? "Mark \(entry.title) not done" : "Mark \(entry.title) done")
            }
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}

/// Marks things that came from Canvas.
struct CanvasBadge: View {
    var body: some View {
        Text("CANVAS")
            .font(.system(size: 10, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Color.ink2)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .overlay(Capsule().strokeBorder(Color.line))
            .fixedSize()
    }
}

extension AgendaEntry.Kind {
    var symbol: String {
        switch self {
        case .event: "calendar"
        case .study: "book"
        case .classTime: "building.columns"
        case .task: "checkmark.square"
        case .assignment: "doc.text"
        case .exam: "graduationcap"
        }
    }
}

/// The bar that appears after removing or changing something, with a few seconds to undo.
struct UndoBar: View {
    @Environment(DataStore.self) private var store

    var body: some View {
        VStack {
            Spacer()
            if let removal = store.pendingRemoval {
                HStack(spacing: 12) {
                    Image(systemName: removal.hides ? "eye.slash" : "trash")
                    Text(removal.message).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Undo") {
                        Haptics.tap()
                        withAnimation(.snappy) { store.undoRemoval() }
                    }
                    .fontWeight(.semibold)
                }
                .font(.subheadline)
                .padding(.horizontal, 18)
                .frame(height: 50)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(removal.id)
            } else if let change = store.undoable {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.uturn.backward.circle")
                    Text(change.message).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Undo") {
                        withAnimation(.snappy) { store.undoChange() }
                    }
                    .fontWeight(.semibold)
                }
                .font(.subheadline)
                .padding(.horizontal, 18)
                .frame(height: 50)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(change.id)
            } else if let message = store.toast {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 120)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let message = store.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 50)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 120)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.pendingRemoval)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.errorMessage)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.undoable)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: store.toast)
    }
}

/// Text where **double asterisks** mark bold parts (used by the daily brief).
struct MarkedText: View {
    let text: String

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        var result = AttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() {
            var piece = AttributedString(part)
            if index % 2 == 1 { piece.font = .body.weight(.semibold) }
            result += piece
        }
        return result
    }
}

/// The person's avatar as set in Profile: a photo, an emoji, or initials on their chosen gradient.
struct ProfileAvatar: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    var size: CGFloat
    var ring = false

    private var initials: String {
        let name = auth.displayName ?? "Guest"
        let parts = name.split(whereSeparator: { $0 == " " || $0 == "@" }).prefix(2)
        return parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    var body: some View {
        Group {
            if let data = store.avatarPhoto, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let emoji = store.avatarEmoji {
                Text(emoji).font(.system(size: size * 0.52))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Gradients.gradient(store.avatarColor))
            } else {
                Text(initials).font(.system(size: size * 0.36, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Gradients.gradient(store.avatarColor))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .overlay { if ring { Circle().strokeBorder(Color.surface, lineWidth: size * 0.05) } }
        .accessibilityLabel("Profile picture")
    }
}

/// A fixed column for a time like "11:30 PM". It widens with the text size, up to half as wide again, then the text shrinks to fit.
private struct TimeColumn: ViewModifier {
    @ScaledMetric(relativeTo: .caption) private var scale: CGFloat = 1
    let width: CGFloat

    func body(content: Content) -> some View {
        content.lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: width * min(max(scale, 1), 1.5), alignment: .leading)
    }
}

extension View {
    func timeWidth(_ width: CGFloat) -> some View { modifier(TimeColumn(width: width)) }
}
