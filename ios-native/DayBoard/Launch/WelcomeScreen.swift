import SwiftUI

/// What returning people see when the app opens: a sky for the time of day (sunrise, bright day,
/// dusk, or stars and a moon), the greeting, one line about their day, and a card about what's next.
/// About two seconds, tap to skip; a simple fade with Reduce Motion on.
struct WelcomeScreen: View {
    var onFinished: () -> Void

    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var message = WelcomeMessage(scene: WelcomeMessage.scene(at: .now), greeting: "Welcome back")
    @State private var skyIn = false
    @State private var titleIn = false
    @State private var lineIn = false
    @State private var cardIn = false
    @State private var leaving = false
    @State private var finished = false

    private var dark: Bool { message.scene == .evening || message.scene == .night }
    private var ink: Color { dark ? Color(white: 0.95) : Color(red: 0.07, green: 0.075, blue: 0.094) }
    private var ink2: Color { dark ? Color(white: 0.66) : Color(red: 0.34, green: 0.36, blue: 0.41) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            WelcomeSky(scene: message.scene, risen: skyIn)
                .opacity(skyIn ? 1 : 0)

            VStack(alignment: .leading, spacing: 10) {
                Text(Date.now.formatted(.dateTime.weekday(.wide)) + " · " + Date.now.formatted(date: .omitted, time: .shortened))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink2)
                    .opacity(titleIn ? 1 : 0)
                Text(message.greeting.replacingOccurrences(of: ", ", with: ",\n"))
                    .font(.system(size: 40, weight: .heavy))
                    .tracking(-1)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(titleIn ? 1 : 0)
                    .offset(y: titleIn ? 0 : 14)
                    .blur(radius: titleIn ? 0 : 6)
                if let line = message.line {
                    Text(line)
                        .font(.title3)
                        .foregroundStyle(ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                        .opacity(lineIn ? 1 : 0)
                        .offset(y: lineIn ? 0 : 10)
                }
            }
            .padding(.horizontal, 32)
            .frame(maxHeight: .infinity, alignment: .center)
            .offset(y: 20)

            if let label = message.cardLabel, let text = message.cardText {
                HStack(spacing: 14) {
                    Image(systemName: message.cardIcon)
                        .font(.title2)
                        .symbolRenderingMode(.multicolor)
                        .foregroundStyle(ink)
                        .frame(width: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(label).font(.footnote.weight(.semibold)).foregroundStyle(ink2)
                        Text(text).font(.headline).foregroundStyle(ink).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .glassEffect(.regular.tint(dark ? Color.white.opacity(0.04) : Color.white.opacity(0.3)), in: .rect(cornerRadius: 24))
                .padding(.horizontal, 24)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 64)
                .opacity(cardIn ? 1 : 0)
                .offset(y: cardIn ? 0 : 24)
            }
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .scaleEffect(leaving ? 1.06 : 1)
        .opacity(leaving ? 0 : 1)
        .contentShape(.rect)
        .onTapGesture { leave() }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double-tap to go to your board")
        .task { await play() }
    }

    private func refresh() {
        message = store.welcomeMessage(name: auth.firstName)
    }

    private func play() async {
        refresh()
        let spring = Animation.spring(response: 0.6, dampingFraction: 0.85)
        if reduceMotion {
            skyIn = true; titleIn = true
            await waitForDay(seconds: 1.0)
            refresh()
            lineIn = true; cardIn = true
            try? await Task.sleep(for: .milliseconds(1400))
            leave()
            return
        }
        withAnimation(.easeOut(duration: 1.1)) { skyIn = true }
        try? await Task.sleep(for: .milliseconds(200))
        withAnimation(spring) { titleIn = true }
        // The line needs the day loaded; wait a moment for it, but never long.
        await waitForDay(seconds: 1.0)
        withAnimation(.snappy) { refresh() }
        guard !finished else { return }
        Haptics.soft()
        withAnimation(spring) { lineIn = true }
        try? await Task.sleep(for: .milliseconds(220))
        withAnimation(spring) { cardIn = true }
        try? await Task.sleep(for: .milliseconds(message.line == nil ? 700 : 1700))
        leave()
    }

    private func waitForDay(seconds: Double) async {
        let deadline = Date.now.addingTimeInterval(seconds)
        while store.phase != .ready, Date.now < deadline, !finished {
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    private func leave() {
        guard !finished else { return }
        finished = true
        withAnimation(.easeIn(duration: 0.35)) { leaving = true }
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            onFinished()
        }
    }
}

/// The sky behind the welcome: its colours and the sun or moon follow the time of day.
struct WelcomeSky: View {
    let scene: WelcomeMessage.Scene
    var risen: Bool

    private var colors: [Color] {
        switch scene {
        case .morning: [Color(red: 0.99, green: 0.87, blue: 0.76), Color(red: 0.99, green: 0.94, blue: 0.89), Color(red: 0.97, green: 0.96, blue: 0.94)]
        case .afternoon: [Color(red: 0.78, green: 0.87, blue: 0.98), Color(red: 0.90, green: 0.94, blue: 0.99), Color(red: 0.97, green: 0.97, blue: 0.98)]
        case .evening: [Color(red: 0.10, green: 0.10, blue: 0.18), Color(red: 0.27, green: 0.21, blue: 0.33), Color(red: 0.72, green: 0.42, blue: 0.36)]
        case .night: [Color(red: 0.02, green: 0.02, blue: 0.04), Color(red: 0.07, green: 0.08, blue: 0.11), Color(red: 0.11, green: 0.13, blue: 0.17)]
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack {
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
                switch scene {
                case .night:
                    Stars(size: size).opacity(risen ? 1 : 0)
                    Moon()
                        .frame(width: 70, height: 70)
                        .position(x: size.width - 90, y: risen ? size.height * 0.2 : size.height * 0.26)
                case .evening:
                    Circle()
                        .fill(RadialGradient(colors: [Color(red: 1, green: 0.72, blue: 0.45), Color(red: 1, green: 0.55, blue: 0.4).opacity(0)],
                                             center: .center, startRadius: 30, endRadius: 160))
                        .frame(width: 320, height: 320)
                        .position(x: size.width * 0.7, y: risen ? size.height * 0.95 : size.height * 1.05)
                case .morning, .afternoon:
                    let morning = scene == .morning
                    ZStack {
                        Circle().fill((morning ? Color(red: 1, green: 0.78, blue: 0.5) : Color(red: 1, green: 0.95, blue: 0.75)).opacity(0.35))
                            .frame(width: 220, height: 220).blur(radius: 30)
                        Circle().fill(morning ? Color(red: 1, green: 0.8, blue: 0.55) : Color(red: 1, green: 0.96, blue: 0.8))
                            .frame(width: 86, height: 86)
                    }
                    .position(x: size.width - 100,
                              y: risen ? size.height * (morning ? 0.24 : 0.16) : size.height * (morning ? 0.34 : 0.2))
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

private struct Moon: View {
    var body: some View {
        Circle()
            .fill(Color(red: 0.91, green: 0.9, blue: 0.86))
            .mask {
                ZStack {
                    Rectangle()
                    Circle().offset(x: 18, y: -12).blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .shadow(color: .white.opacity(0.25), radius: 18)
    }
}

/// A fixed scatter of small stars that twinkle slowly.
private struct Stars: View {
    let size: CGSize
    @State private var twinkle = false

    private static let points: [(CGFloat, CGFloat, CGFloat)] = [
        (0.10, 0.08, 2), (0.31, 0.05, 1.5), (0.77, 0.11, 2), (0.64, 0.21, 1.5), (0.18, 0.27, 1.5), (0.87, 0.33, 2),
        (0.46, 0.15, 1), (0.85, 0.04, 1.5), (0.05, 0.19, 1), (0.54, 0.09, 1), (0.36, 0.36, 1.5), (0.70, 0.40, 1),
        (0.24, 0.45, 1), (0.92, 0.50, 1.5), (0.12, 0.58, 1)
    ]

    var body: some View {
        ZStack {
            ForEach(Array(Self.points.enumerated()), id: \.offset) { index, point in
                Circle()
                    .fill(.white)
                    .frame(width: point.2, height: point.2)
                    .opacity(twinkle == index.isMultiple(of: 2) ? 0.9 : 0.35)
                    .position(x: size.width * point.0, y: size.height * point.1)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { twinkle = true }
        }
    }
}
