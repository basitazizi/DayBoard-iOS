import SwiftUI

/// Plays on every cold start. First-time people see the logo tile spring in and the "D" draw,
/// then the logo lifts away into the app. Returning people get the time-of-day welcome instead.
/// About a second; shorter with Reduce Motion on.
struct LaunchView: View {
    var onFinished: () -> Void

    @Environment(AuthStore.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @State private var tileIn = false
    @State private var draw: CGFloat = 0
    @State private var lift = false
    @State private var greet = false

    /// Only for people who've used the app before and are going straight in.
    private var welcome: String? {
        guard hasOnboarded else { return nil }
        switch auth.state {
        case .signedIn: return auth.firstName.map { "Welcome back, \($0)" } ?? "Welcome back"
        case .guest: return "Welcome back"
        default: return nil
        }
    }

    /// Decided once when the app opens, so the screen doesn't switch halfway through.
    @State private var returning = UserDefaults.standard.bool(forKey: "hasOnboarded")

    var body: some View {
        if returning {
            // People who've used the app before get the time-of-day welcome (WelcomeScreen.swift).
            WelcomeScreen(onFinished: onFinished)
        } else {
            logo
        }
    }

    private var logo: some View {
        ZStack {
            Color.launchBackground.ignoresSafeArea()
            VStack(spacing: 22) {
                LogoMark(size: 104, progress: draw)
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
                    .scaleEffect(lift ? 1.6 : (tileIn ? 1 : 0.6))
                    .opacity(lift ? 0 : (tileIn ? 1 : 0))
                    .blur(radius: lift ? 8 : 0)
                Text(welcome ?? " ")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .opacity(greet && !lift && welcome != nil ? 1 : 0)
                    .offset(y: greet ? 0 : 10)
                    .blur(radius: greet ? 0 : 4)
            }
            // Keep the logo centered; the greeting hangs below it.
            .offset(y: 26)
        }
        .task { await play() }
    }

    private func play() async {
        if reduceMotion {
            draw = 1
            tileIn = true
            try? await Task.sleep(for: .milliseconds(350))
            onFinished()
            return
        }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { tileIn = true }
        withAnimation(.easeOut(duration: 0.65).delay(0.12)) { draw = 1 }
        try? await Task.sleep(for: .milliseconds(550))
        if welcome != nil {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { greet = true }
            try? await Task.sleep(for: .milliseconds(750))
        } else {
            try? await Task.sleep(for: .milliseconds(250))
        }
        Haptics.soft()
        withAnimation(.easeIn(duration: 0.3)) { lift = true }
        try? await Task.sleep(for: .milliseconds(120))
        onFinished()
    }
}

#Preview {
    LaunchView {}
        .environment(AuthStore())
}
