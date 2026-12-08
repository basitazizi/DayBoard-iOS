import SwiftUI

/// The bowl of the DayBoard "D", on the same 64-unit grid as the web logo (app/icon.svg).
struct LogoBowl: Shape {
    func path(in rect: CGRect) -> Path {
        let k = rect.width / 64
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        var path = Path()
        path.move(to: p(28, 15))
        path.addLine(to: p(31.5, 15))
        path.addCurve(to: p(48.5, 32), control1: p(40.9, 15), control2: p(48.5, 22.6))
        path.addCurve(to: p(31.5, 49), control1: p(48.5, 41.4), control2: p(40.9, 49))
        path.addLine(to: p(28, 49))
        return path
    }
}

/// The DayBoard mark: three agenda rows and the bowl of a "D", on a brand-colored tile.
/// `progress` runs 0 → 1 to draw it in (rows pop in, then the bowl is drawn).
struct LogoMark: View, Animatable {
    var size: CGFloat = 64
    var progress: CGFloat = 1
    var showsTile = true

    /// Lets SwiftUI animate `progress` frame by frame, so each piece draws in its turn.
    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let k = size / 64
        // Same as the web logo: a near-black tile in light mode, a white tile in dark mode.
        let tile = scheme == .dark ? Color.white : Color(red: 0.051, green: 0.051, blue: 0.059)
        let ink = scheme == .dark ? Color(red: 0.051, green: 0.051, blue: 0.059) : Color.white
        ZStack(alignment: .topLeading) {
            if showsTile {
                RoundedRectangle(cornerRadius: 15 * k, style: .continuous)
                    .fill(tile)
                    .frame(width: size, height: size)
            }
            ForEach(0..<3) { index in
                let appear = min(max((progress - CGFloat(index) * 0.12) / 0.3, 0), 1)
                RoundedRectangle(cornerRadius: 3 * k, style: .continuous)
                    .fill(ink)
                    .frame(width: 9 * k, height: 9 * k)
                    .scaleEffect(appear)
                    .opacity(appear)
                    .offset(x: 15 * k, y: (15 + CGFloat(index) * 12.5) * k)
            }
            LogoBowl()
                .trim(from: 0, to: min(max((progress - 0.3) / 0.7, 0), 1))
                .stroke(ink, style: StrokeStyle(lineWidth: 8 * k, lineCap: .round))
                .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

#Preview {
    LogoMark(size: 160)
}
