import SwiftUI

/// The DayBoard "D" as something you build: four coloured pieces around the bowl for what fills your days,
/// and three squares for the first three things you add. When `joined`, the pieces meet and it is the logo.
struct LivingD: View {
    struct Piece: Equatable {
        var color: Color
        var onColor: Color
        var symbol: String
    }

    /// Around the bowl, top to bottom; nil is an empty place.
    var beads: [Piece?]
    var squares: [Piece?]
    var joined = false
    var width: CGFloat

    // The logo's 64-unit grid, cropped to the mark itself.
    private static let crop = CGRect(x: 14, y: 10.5, width: 39.5, height: 43)
    private static let gridLength: CGFloat = 60.4
    private static let stride: CGFloat = 17.45 / gridLength
    private static let bead: CGFloat = 8.05 / gridLength
    static let aspect = crop.height / crop.width

    var body: some View {
        let k = width / Self.crop.width
        ZStack(alignment: .topLeading) {
            // All the empty places first, so none of them shows along a seam once the pieces join.
            ForEach(0..<4) { index in
                let start = CGFloat(index) * Self.stride
                bowl(from: start, to: start + Self.bead, k: k, color: .track).opacity(joined ? 0 : 1)
            }
            ForEach(0..<4) { index in
                let start = CGFloat(index) * Self.stride
                let piece = beads.indices.contains(index) ? beads[index] : nil
                bowl(from: start, to: joined ? (index < 3 ? start + Self.stride : 1) : start + (piece == nil ? 0.001 : Self.bead),
                     k: k, color: joined ? .primary : piece?.color ?? .track)
                    .opacity(piece == nil && !joined ? 0 : 1)
                symbol(piece?.symbol, color: piece?.onColor, k: k, size: 3.6, at: Self.beadCentre(index))
            }
            ForEach(0..<3) { index in
                let piece = squares.indices.contains(index) ? squares[index] : nil
                let centre = Self.squareCentre(index)
                RoundedRectangle(cornerRadius: 3 * k, style: .continuous)
                    .fill(Color.track)
                    .frame(width: 9 * k, height: 9 * k)
                    .position(x: centre.x * k, y: centre.y * k)
                RoundedRectangle(cornerRadius: 3 * k, style: .continuous)
                    .fill(joined ? .primary : piece?.color ?? .track)
                    .frame(width: 9 * k, height: 9 * k)
                    .scaleEffect(piece == nil && !joined ? 0.5 : 1)
                    .opacity(piece == nil && !joined ? 0 : 1)
                    .position(x: centre.x * k, y: centre.y * k)
                symbol(piece?.symbol, color: piece?.onColor, k: k, size: 4.4, at: centre)
            }
        }
        .frame(width: width, height: width * Self.aspect)
    }

    private func bowl(from: CGFloat, to: CGFloat, k: CGFloat, color: Color) -> some View {
        LogoBowl()
            .trim(from: from, to: min(to, 1))
            .stroke(color, style: StrokeStyle(lineWidth: 8 * k, lineCap: .round))
            .frame(width: 64 * k, height: 64 * k)
            .offset(x: -Self.crop.minX * k, y: -Self.crop.minY * k)
            // The grid is bigger than the mark; only the mark takes up room.
            .frame(width: Self.crop.width * k, height: Self.crop.height * k, alignment: .topLeading)
    }

    @ViewBuilder private func symbol(_ name: String?, color: Color?, k: CGFloat, size: CGFloat, at centre: CGPoint) -> some View {
        if let name, !joined {
            Image(systemName: name)
                .resizable().scaledToFit().fontWeight(.bold)
                .foregroundStyle(color ?? .primary)
                .frame(width: size * k, height: size * k)
                .position(x: centre.x * k, y: centre.y * k)
                .transition(.scale(scale: 0.3).combined(with: .opacity))
        }
    }

    // MARK: Where the pieces are, in grid units from the mark's corner

    static func beadCentre(_ index: Int) -> CGPoint {
        let path = LogoBowl().path(in: CGRect(x: 0, y: 0, width: 64, height: 64))
        let point = path.trimmedPath(from: 0, to: CGFloat(index) * stride + bead / 2).currentPoint ?? .zero
        return CGPoint(x: point.x - crop.minX, y: point.y - crop.minY)
    }

    static func squareCentre(_ index: Int) -> CGPoint {
        CGPoint(x: 19.5 - crop.minX, y: 19.5 + CGFloat(index) * 12.5 - crop.minY)
    }

    /// The same points inside a frame on screen.
    static func point(_ grid: CGPoint, in frame: CGRect) -> CGPoint {
        let k = frame.width / crop.width
        return CGPoint(x: frame.minX + grid.x * k, y: frame.minY + grid.y * k)
    }
}

// MARK: - Something flying into the D

struct SetupFlight: Identifiable, Equatable {
    let id = UUID()
    let key: String
    let piece: LivingD.Piece
    let from: CGPoint
    let to: CGPoint
}

struct SetupFlightView: View {
    let flight: SetupFlight
    let onLand: () -> Void
    @State private var progress: CGFloat = 0

    var body: some View {
        Image(systemName: flight.piece.symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(flight.piece.onColor)
            .frame(width: 40, height: 40)
            .background(flight.piece.color, in: .circle)
            .modifier(Arc(progress: progress, from: flight.from, to: flight.to))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.42), completionCriteria: .logicallyComplete) { progress = 1 } completion: { onLand() }
            }
    }

    private struct Arc: GeometryEffect {
        var progress: CGFloat
        let from: CGPoint
        let to: CGPoint
        nonisolated var animatableData: CGFloat { get { progress } set { progress = newValue } }

        nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
            let lift = sin(progress * .pi) * 26
            let scale = 1 - 0.35 * progress
            let x = from.x + (to.x - from.x) * progress - size.width * scale / 2
            let y = from.y + (to.y - from.y) * progress - size.height * scale / 2 - lift
            return ProjectionTransform(CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale))
        }
    }
}
