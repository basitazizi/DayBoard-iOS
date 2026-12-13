import SwiftUI

/// One button behind a swiped row.
struct SwipeAction: Identifiable {
    let title: String
    let icon: String
    let tint: Color
    var role: ButtonRole?
    let action: () -> Void
    var id: String { title }
}

/// A row you can swipe outside a List (SwiftUI's `.swipeActions` only works inside one).
/// Swipe right past the line to run `leading` (usually Done). Swipe left to show `trailing`
/// (Tomorrow, Focus, Delete); swipe far left to run the last one. VoiceOver gets every
/// action in the rotor.
struct SwipeRow<Content: View>: View {
    var leading: SwipeAction?
    var trailing: [SwipeAction] = []
    @ViewBuilder var content: Content

    @State private var offset: CGFloat = 0
    @State private var resting: CGFloat = 0
    @State private var horizontal: Bool?
    @State private var width: CGFloat = 0

    private let buttonWidth: CGFloat = 74
    private let trigger: CGFloat = 96
    private var openWidth: CGFloat { CGFloat(trailing.count) * buttonWidth }

    var body: some View {
        ZStack {
            backgrounds
            content
                .background(Color.surface)
                .offset(x: offset)
                .overlay {
                    // While open, a tap on the row closes it instead of opening the item.
                    if resting != 0 {
                        Color.clear.contentShape(.rect).offset(x: offset).onTapGesture { close() }
                    }
                }
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(drag)
        .accessibilityElement(children: .contain)
        .accessibilityActions {
            if let leading { Button(leading.title, action: leading.action) }
            ForEach(trailing) { item in Button(item.title, action: item.action) }
        }
    }

    @ViewBuilder private var backgrounds: some View {
        if offset > 0, let leading {
            HStack {
                Label(leading.title, systemImage: leading.icon)
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .scaleEffect(offset > trigger ? 1.15 : 0.9)
                    .padding(.leading, 22)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(leading.tint)
            .animation(.snappy, value: offset > trigger)
        } else if offset < 0, !trailing.isEmpty {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                ForEach(trailing) { item in
                    Button {
                        close()
                        item.action()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.icon).font(.body.weight(.semibold))
                            Text(item.title).font(.caption2.weight(.semibold)).lineLimit(1)
                        }
                        .foregroundStyle(.white)
                        .frame(width: max(buttonWidth, -offset / CGFloat(trailing.count)))
                        .frame(maxHeight: .infinity)
                        .background(item.tint)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onChanged { value in
                // Decide once per drag whether it's a swipe or a scroll.
                if horizontal == nil {
                    horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.4
                }
                guard horizontal == true else { return }
                var next = resting + value.translation.width
                if leading == nil { next = min(next, 0) }
                if trailing.isEmpty { next = max(next, 0) }
                // Rubber band past the far edge.
                let limit = max(openWidth, width * 0.75)
                if next < -limit { next = -limit - (-next - limit) * 0.2 }
                if next > trigger * 1.6 { next = trigger * 1.6 + (next - trigger * 1.6) * 0.2 }
                if (offset > trigger) != (next > trigger) || (offset < -width * 0.6) != (next < -width * 0.6) { Haptics.select() }
                offset = next
            }
            .onEnded { value in
                defer { horizontal = nil }
                guard horizontal == true else { return }
                let predicted = resting + value.predictedEndTranslation.width
                if offset > trigger, let leading {
                    close()
                    leading.action()
                } else if width > 0, offset < -width * 0.6, let last = trailing.last {
                    close()
                    last.action()
                } else if !trailing.isEmpty, predicted < -openWidth / 2 {
                    withAnimation(.snappy) { offset = -openWidth; resting = -openWidth }
                } else {
                    close()
                }
            }
    }

    private func close() {
        withAnimation(.snappy) { offset = 0; resting = 0 }
    }
}
