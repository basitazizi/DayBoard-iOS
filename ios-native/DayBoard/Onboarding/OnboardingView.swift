import SwiftUI

// First run, built around the DayBoard "D": the curve is what fills your days, the squares are the first
// three things you add. Then what the board shows, how it looks, and sign-in with the board already made.
// The answers are kept on this phone until the person is signed in or chooses guest mode, and then saved
// to their board (see `DataStore.applyPendingSetup`).

struct OnboardingView: View {
    var onFinish: () -> Void

    enum Step: Int, Comparable {
        case welcome, about, things, board, look, calendar, remind, ready
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    @AppStorage("appearance") private var appearance = Appearance.system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var answers = SetupAnswers()
    @State private var step: Step = .welcome
    @State private var forward = true
    @State private var sectionsTouched = false

    /// Keys of the added things, in the order they were added (the first three fill the squares).
    @State private var order: [String] = []
    @State private var flights: [SetupFlight] = []
    @State private var dFrame: CGRect = .zero
    @State private var landed = 0
    @State private var demo = Demo()
    @State private var assembled = false

    private let steps: [Step] = [.about, .things, .board, .look, .calendar, .remind]
    private let spring = Animation.spring(response: 0.5, dampingFraction: 0.86)

    /// Where the sample day on the welcome screen has got to.
    private struct Demo: Equatable {
        var beads = 0
        var squares = 0
        var joined = false
    }

    private var palette: Palette { Palette.named(answers.accent, custom: nil) }

    var body: some View {
        ZStack {
            Backdrop(style: step == .look ? answers.backdrop : "plain")
                .animation(.smooth, value: answers.backdrop)
            GeometryReader { space in
                VStack(spacing: 0) {
                    if steps.contains(step) { topBar.transition(.opacity) }
                    header(height: space.size.height)
                    ZStack {
                        page
                            .id(step)
                            .transition(pageTransition)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
                .frame(width: space.size.width, height: space.size.height, alignment: .top)
                .overlay(alignment: .topLeading) {
                    ForEach(flights) { flight in
                        SetupFlightView(flight: flight) { land(flight) }
                    }
                }
                .coordinateSpace(.named("setup"))
            }
        }
        .environment(\.palette, palette)
        .fontDesign(fontDesign)
        .tint(palette.accent)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: landed)
        .sensoryFeedback(.impact(weight: .medium), trigger: assembled) { _, now in now }
        .onChange(of: answers.things.map(\.key)) { _, keys in
            withAnimation(spring) { order = SetupOrder.updated(order, with: keys) }
        }
        .task(id: step) {
            if step == .welcome { await playSampleDay() }
            if step == .ready { await assemble() }
        }
    }

    private var fontDesign: Font.Design {
        switch answers.font {
        case "friendly": .rounded
        case "classic": .serif
        case "mono": .monospaced
        default: .default
        }
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: forward ? 46 : -46).combined(with: .opacity),
            removal: .offset(x: forward ? -46 : 46).combined(with: .opacity))
    }

    // MARK: The D, then the board

    /// One picture stays on screen from start to finish: the D while things are being added, then the board
    /// they became (it stays put between choosing what's on it and choosing how it looks), then the logo.
    @ViewBuilder private func header(height: CGFloat) -> some View {
        switch step {
        case .board, .look:
            BoardPreview(answers: answers)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.35, anchor: .top).combined(with: .opacity))
        // These two show their own picture of what they add.
        case .calendar, .remind:
            EmptyView()
        default:
            LivingD(beads: beads, squares: squares, joined: step == .welcome ? demo.joined : step == .ready && assembled,
                    width: dWidth(height))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("setup")) } action: { dFrame = $0 }
                .padding(.top, step == .welcome ? height * (typeSize.isAccessibilitySize ? 0.03 : 0.1) : step == .ready ? height * 0.28 : 16)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(step == .welcome ? "DayBoard" : "Your board, filling up")
                .accessibilityValue(step == .things ? "\(min(order.count, 3)) of 3 added" : "")
                .accessibilityHidden(step == .about)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .top).combined(with: .opacity))
        }
    }

    private func dWidth(_ height: CGFloat) -> CGFloat {
        // Very large text needs the room more than the picture does.
        if typeSize.isAccessibilitySize, step != .ready { return min(150, height * (step == .welcome ? 0.2 : 0.13)) }
        return switch step {
        case .welcome: min(290, height * 0.36)
        case .ready: min(230, height * 0.3)
        // The space shrinks when the keyboard opens, and the D with it.
        case .about: min(168, height * 0.2)
        default: min(136, height * 0.165)
        }
    }

    private static func piece(_ focus: SetupFocus, symbol: String? = nil) -> LivingD.Piece {
        .init(color: focus.color, onColor: focus.onColor, symbol: symbol ?? focus.symbol)
    }

    private var beads: [LivingD.Piece?] {
        SetupFocus.allCases.enumerated().map { index, focus in
            let on = switch step {
            case .welcome: index < demo.beads
            case .ready: true
            default: answers.focus.contains(focus.rawValue) && !flights.contains { $0.key == focus.rawValue }
            }
            return on ? Self.piece(focus) : nil
        }
    }

    private var squares: [LivingD.Piece?] {
        if step == .welcome {
            let tick = LivingD.Piece(color: .primary, onColor: .dynamic("#ffffff", "#0f1116"), symbol: "checkmark")
            return (0..<3).map { $0 < demo.squares ? tick : nil }
        }
        let things = Dictionary(answers.things.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return (0..<3).map { index in
            guard index < order.count, let thing = things[order[index]], !flights.contains(where: { $0.key == thing.key }) else { return nil }
            return Self.piece(thing.focus, symbol: thing.symbol)
        }
    }

    // MARK: Motion

    private func playSampleDay() async {
        guard !reduceMotion else { demo = Demo(beads: 4, squares: 3); return }
        demo = Demo()
        try? await Task.sleep(for: .milliseconds(500))
        while !Task.isCancelled {
            for index in 1...4 {
                withAnimation(spring) { demo.beads = index }
                try? await Task.sleep(for: .milliseconds(750))
                guard !Task.isCancelled else { return }
                if index > 1 { withAnimation(spring) { demo.squares = index - 1 } }
                try? await Task.sleep(for: .milliseconds(850))
                guard !Task.isCancelled else { return }
            }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { demo.joined = true }
            try? await Task.sleep(for: .seconds(3.2))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth(duration: 0.5)) { demo = Demo() }
            try? await Task.sleep(for: .milliseconds(900))
        }
    }

    /// Something was picked: send it into its place in the D.
    private func fly(_ key: String, piece: LivingD.Piece, from: CGRect, to place: CGPoint) {
        guard !reduceMotion, from != .zero, dFrame != .zero else { landed += 1; return }
        flights.append(.init(key: key, piece: piece, from: CGPoint(x: from.midX, y: from.midY), to: LivingD.point(place, in: dFrame)))
    }

    private func land(_ flight: SetupFlight) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { flights.removeAll { $0.id == flight.id } }
        landed += 1
    }

    private func toggle(_ focus: SetupFocus, from frame: CGRect) {
        if answers.focus.contains(focus.rawValue) {
            withAnimation(spring) { _ = answers.focus.remove(focus.rawValue) }
            Haptics.select()
        } else {
            fly(focus.rawValue, piece: Self.piece(focus), from: frame, to: LivingD.beadCentre(SetupFocus.allCases.firstIndex(of: focus) ?? 0))
            withAnimation(spring) { _ = answers.focus.insert(focus.rawValue) }
        }
    }

    /// Called just before a thing is added, so its square waits for it to arrive.
    private func added(_ key: String, focus: SetupFocus, symbol: String, from frame: CGRect) {
        guard order.count < 3 else { return Haptics.select() }
        fly(key, piece: Self.piece(focus, symbol: symbol), from: frame, to: LivingD.squareCentre(order.count))
    }

    // MARK: Pages

    @ViewBuilder private var page: some View {
        switch step {
        case .welcome:
            WelcomePage(caption: demo.joined ? 4 : demo.beads - 1, onStart: { Haptics.tap(); go(to: .about) }, onSignIn: finishWithoutSetup)
        case .about:
            SetupPage(button: "Continue", action: next) {
                AboutStep(name: $answers.name, focus: answers.focus, onPick: toggle)
            }
        case .things:
            ThingsStep(answers: $answers, order: order, onAdd: added, onContinue: next)
        case .board:
            SetupPage(button: "Continue", action: next) { BoardStep(answers: $answers) }
        case .look:
            SetupPage(button: "Continue", action: next) {
                VStack(alignment: .leading, spacing: 18) {
                    SetupHeading(title: "Make it yours")
                    LookStep(answers: $answers, appearance: $appearance)
                }
            }
        case .calendar:
            CalendarStep(onNext: next)
        case .remind:
            RemindStep(kinds: $answers.reminders, onNext: next)
        case .ready:
            Color.clear.accessibilityElement().accessibilityLabel("Building your board")
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                Haptics.tap()
                back()
            } label: {
                Image(systemName: "chevron.left").font(.headline)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Back")

            HStack(spacing: 6) {
                ForEach(steps, id: \.self) { item in
                    Capsule()
                        .fill(item <= step ? palette.accent : Color.track)
                        .frame(height: 5)
                }
            }
            .animation(.smooth, value: step)
            .accessibilityElement()
            .accessibilityLabel("Step \((steps.firstIndex(of: step) ?? 0) + 1) of \(steps.count)")

            Button("Skip") {
                Haptics.tap()
                finish()
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.ink2)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: Moving between steps

    private func next() {
        Haptics.tap()
        if step == .about || step == .things { suggestSections() }
        if step == .board { sectionsTouched = true }
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return go(to: .ready) }
        go(to: steps[index + 1])
    }

    /// The cards that suit their days, until they have chosen for themselves.
    private func suggestSections() {
        guard !sectionsTouched else { return }
        answers.sections = SetupAnswers.suggestedSections(for: answers.focus)
        if !answers.habits.isEmpty { answers.sections[WidgetSlot.Kind.habits.rawValue] = true }
    }

    private func back() {
        guard let index = steps.firstIndex(of: step) else { return }
        go(to: index == 0 ? .welcome : steps[index - 1], forward: false)
    }

    private func go(to target: Step, forward: Bool = true) {
        self.forward = forward
        flights = []
        withAnimation(reduceMotion ? .smooth(duration: 0.25) : spring) { step = target }
    }

    /// The last moment: every piece joins into the logo, then sign-in shows "Your board is ready".
    private func assemble() async {
        answers.save()
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 100 : 750))
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.8)) { assembled = true }
        try? await Task.sleep(for: .milliseconds(reduceMotion ? 500 : 1100))
        guard !Task.isCancelled else { return }
        finish()
    }

    private func finish() {
        if answers.sections.isEmpty { suggestSections() }
        answers.save()
        Haptics.success()
        onFinish()
    }

    private func finishWithoutSetup() {
        Haptics.tap()
        SetupAnswers.clear()
        onFinish()
    }
}
