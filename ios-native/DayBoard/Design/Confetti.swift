import SwiftUI

/// A burst of confetti across the screen when something is finished (web: the `celebrate()` burst).
/// Shown when `DataStore.celebration` changes and "Celebrations" is on. Respects Reduce Motion.
struct ConfettiOverlay: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burst: Burst?

    struct Piece {
        let x: CGFloat
        let drift: CGFloat
        let delay: Double
        let duration: Double
        let spin: Double
        let size: CGSize
        let color: Color
        let round: Bool
    }

    struct Burst: Identifiable {
        let id: UUID
        let start: Date
        let pieces: [Piece]
    }

    var body: some View {
        GeometryReader { proxy in
            if let burst {
                TimelineView(.animation) { timeline in
                    Canvas { context, size in
                        let elapsed = timeline.date.timeIntervalSince(burst.start)
                        for piece in burst.pieces {
                            let t = (elapsed - piece.delay) / piece.duration
                            guard t > 0, t < 1 else { continue }
                            let eased = 1 - pow(1 - t, 1.6)
                            let x = piece.x * size.width + piece.drift * CGFloat(eased) + sin(CGFloat(t) * 9 + piece.x * 20) * 12
                            let y = -20 + (size.height + 60) * CGFloat(eased)
                            var copy = context
                            copy.opacity = t > 0.85 ? (1 - t) / 0.15 : 1
                            copy.translateBy(x: x, y: y)
                            copy.rotate(by: .degrees(piece.spin * t))
                            copy.scaleBy(x: 1, y: CGFloat(abs(cos(t * 8 + Double(piece.x) * 10))) * 0.8 + 0.2)
                            let rect = CGRect(x: -piece.size.width / 2, y: -piece.size.height / 2, width: piece.size.width, height: piece.size.height)
                            copy.fill(piece.round ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 2), with: .color(piece.color))
                        }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onChange(of: store.celebration) { _, id in
            guard let id, !reduceMotion else { return }
            fire(id)
        }
    }

    private func fire(_ id: UUID) {
        let colors = [palette.accent, palette.color(.teal), palette.color(.amber), palette.color(.rose), palette.color(.blue), palette.color(.green)]
        let pieces = (0..<90).map { _ in
            Piece(x: .random(in: 0...1), drift: .random(in: -80...80), delay: .random(in: 0...0.35), duration: .random(in: 1.6...2.6),
                  spin: .random(in: -720...720), size: CGSize(width: .random(in: 7...10), height: .random(in: 10...15)),
                  color: colors.randomElement()!, round: Int.random(in: 0..<5) == 0)
        }
        burst = Burst(id: id, start: .now, pieces: pieces)
        Task {
            try? await Task.sleep(for: .seconds(3.2))
            if burst?.id == id { burst = nil }
        }
    }
}
