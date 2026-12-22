import SwiftUI
import UserNotifications
import AuthenticationServices

@main
struct DayBoardApp: App {
    @State private var auth: AuthStore
    @State private var store: DataStore

    init() {
        let auth = AuthStore(), store = DataStore()
        _auth = State(initialValue: auth)
        _store = State(initialValue: store)
        // Set up here because a Live Activity button can start the app without showing a screen.
        LiveActivities.shared.configure(auth: auth, store: store)
        // Has to be set before the app finishes starting, or iOS won't use it.
        UNUserNotificationCenter.current().delegate = NotificationPresenter.shared
        // A focus session doesn't survive the app being closed, so neither should its alert.
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Reminders.focusID])
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(store)
                .task { await auth.start() }
                .onOpenURL { auth.handle($0) }
        }
    }
}

/// Decides what to show: the launch animation, the first-run walkthrough, sign-in, or the app.
struct RootView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasOnboarded") private var hasOnboarded = false
    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var launchFinished = false

    var body: some View {
        ZStack {
            Group {
                switch auth.state {
                case .loading:
                    Color.launchBackground.ignoresSafeArea()
                case .signedOut:
                    if hasOnboarded {
                        AuthView()
                            .transition(.opacity)
                    } else {
                        OnboardingView { withAnimation(.smooth(duration: 0.5)) { hasOnboarded = true } }
                            .transition(.opacity)
                    }
                case .guest, .signedIn:
                    MainTabView()
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .opacity(launchFinished ? 1 : 0)
            .scaleEffect(launchFinished ? 1 : 0.94)

            if !launchFinished {
                LaunchView { finish() }
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(.smooth(duration: 0.45), value: auth.state)
        .preferredColorScheme(appearance.scheme)
        .onChange(of: auth.state, initial: true) { _, state in
            // Someone already in their board has used the app before, even if the walkthrough never
            // ran on this install (a reinstall keeps the sign-in but clears this flag). Without it the
            // next launch shows the first-time logo instead of the welcome.
            switch state {
            case .signedIn, .guest: if !hasOnboarded { hasOnboarded = true }
            default: break
            }
            if state == .signedOut {
                Task { await LiveActivities.shared.end() }
                WidgetSync.clear()
                Task { await Reminders.clear() }
            }
        }
        // Someone can stop using their Apple Account with DayBoard in iPhone Settings at any time.
        .task(id: auth.userID) { await auth.checkAppleAccess() }
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await auth.checkAppleAccess() } } }
        .onReceive(NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)) { _ in
            Task { await auth.checkAppleAccess() }
        }
        .alert("DayBoard", isPresented: Binding { launchFinished && auth.notice != nil } set: { if !$0 { auth.notice = nil } }) {
            Button("OK") {}
        } message: {
            Text(auth.notice ?? "")
        }
    }

    private func finish() {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { launchFinished = true }
    }
}
