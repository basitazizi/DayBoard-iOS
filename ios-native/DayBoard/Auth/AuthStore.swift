import Foundation
import AuthenticationServices
import CryptoKit
import Supabase

/// The session is saved in the app's own keychain, so people stay signed in between launches.
/// `emitLocalSessionAsInitialSession` lets returning users straight in (even offline); the token
/// refreshes in the background and a failed refresh signs them out.
let supabase = SupabaseClient(
    supabaseURL: Config.supabaseURL,
    supabaseKey: Config.supabaseKey,
    options: SupabaseClientOptions(auth: .init(redirectToURL: Config.authCallback, emitLocalSessionAsInitialSession: true))
)

/// How someone last signed in, so the sign-in screen can mark it "Last used".
enum AuthMethod: String {
    case apple, google, email
}

/// Who is using the app right now: signed in, browsing as a guest, or not decided yet.
@Observable
final class AuthStore {
    enum State: Equatable {
        case loading
        case signedOut
        case guest
        case signedIn(userID: UUID, email: String?, name: String?)
    }

    private(set) var state: State = .loading

    var userID: UUID? {
        if case let .signedIn(id, _, _) = state { return id }
        return nil
    }

    var firstName: String? {
        name?.split(separator: " ").first.map(String.init)
    }

    /// The name the person chose (web `display_name`), or the guest name saved on this phone.
    var name: String? {
        switch state {
        case let .signedIn(_, _, name): name?.nonEmpty
        case .guest: guestNameVersion >= 0 ? UserDefaults.standard.string(forKey: "guestDisplayName")?.nonEmpty : nil
        default: nil
        }
    }

    var email: String? {
        if case let .signedIn(_, email, _) = state { return email }
        return nil
    }

    /// Full name, else email; nil for guests without a name.
    var displayName: String? { name ?? email }
    var isSignedIn: Bool { if case .signedIn = state { true } else { false } }

    /// Same as the web's "Save name": saved to the account, or on this phone for guests.
    func saveDisplayName(_ value: String) async throws {
        let trimmed = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard case let .signedIn(id, email, _) = state else {
            UserDefaults.standard.set(trimmed, forKey: "guestDisplayName")
            state = .guest
            guestNameVersion += 1
            return
        }
        _ = try await supabase.auth.update(user: UserAttributes(data: ["display_name": .string(trimmed)]))
        state = .signedIn(userID: id, email: email, name: trimmed.isEmpty ? nil : trimmed)
    }

    /// Bumped when a guest renames themselves, so views showing the name refresh.
    private(set) var guestNameVersion = 0

    /// Permanently deletes the account through the same database function the web uses.
    func deleteAccount() async throws {
        try await supabase.rpc("delete_my_account").execute()
        for key in ["guest-prefs", "guest-profile", "guestDisplayName"] { UserDefaults.standard.removeObject(forKey: key) }
        await signOut()
    }

    var lastMethod: AuthMethod? {
        get { UserDefaults.standard.string(forKey: "lastAuthMethod").flatMap(AuthMethod.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: "lastAuthMethod") }
    }

    private var isGuest: Bool {
        get { UserDefaults.standard.bool(forKey: "guestMode") }
        set { UserDefaults.standard.set(newValue, forKey: "guestMode") }
    }

    /// The raw nonce for the Sign in with Apple request in progress.
    private var appleNonce: String?

    func start() async {
        for await (_, session) in supabase.auth.authStateChanges {
            apply(session)
        }
    }

    private func apply(_ session: Session?) {
        if let session {
            isGuest = false
            let name = session.user.userMetadata["display_name"]?.stringValue
                ?? session.user.userMetadata["full_name"]?.stringValue
                ?? session.user.userMetadata["name"]?.stringValue
            state = .signedIn(userID: session.user.id, email: session.user.email, name: name)
        } else {
            state = isGuest ? .guest : .signedOut
        }
    }

    // MARK: Email

    // Each email action gets a fresh CAPTCHA token (they're single-use). See Turnstile.swift.

    func signIn(email: String, password: String) async throws {
        let captcha = try await Turnstile.shared.token()
        try await supabase.auth.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password, captchaToken: captcha)
        lastMethod = .email
    }

    /// Returns true when the account needs its email confirmed before it can sign in.
    func signUp(name: String, email: String, password: String) async throws -> Bool {
        let captcha = try await Turnstile.shared.token()
        let response = try await supabase.auth.signUp(
            email: email.trimmingCharacters(in: .whitespaces),
            password: password,
            data: ["display_name": .string(name), "timezone": .string(TimeZone.current.identifier)],
            captchaToken: captcha
        )
        lastMethod = .email
        return response.session == nil
    }

    func sendPasswordReset(email: String) async throws {
        let captcha = try await Turnstile.shared.token()
        try await supabase.auth.resetPasswordForEmail(email.trimmingCharacters(in: .whitespaces), redirectTo: Config.authCallback, captchaToken: captcha)
    }

    // MARK: Google

    func signInWithGoogle() async throws {
        try await supabase.auth.signInWithOAuth(provider: .google, redirectTo: Config.authCallback)
        lastMethod = .google
    }

    // MARK: Apple

    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Self.randomNonce()
        appleNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func completeApple(_ result: Result<ASAuthorization, Error>) async throws {
        let authorization = try result.get()
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8),
              let nonce = appleNonce
        else { throw AuthError.appleFailed }
        try await supabase.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: token, nonce: nonce))
        // Apple only shares the name on the very first sign-in, so save it right away.
        if let given = credential.fullName?.givenName {
            let full = [given, credential.fullName?.familyName].compactMap { $0 }.joined(separator: " ")
            _ = try? await supabase.auth.update(user: UserAttributes(data: ["display_name": .string(full)]))
        }
        lastMethod = .apple
    }

    // MARK: Guest and sign out

    func continueAsGuest() {
        isGuest = true
        state = .guest
    }

    func signOut() async {
        try? await supabase.auth.signOut()
        isGuest = false
        state = .signedOut
    }

    func handle(_ url: URL) {
        supabase.auth.handle(url)
    }

    private static func randomNonce(length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String((0..<length).map { _ in chars.randomElement()! })
    }
}

enum AuthError: LocalizedError {
    case appleFailed

    var errorDescription: String? {
        switch self {
        case .appleFailed: "Apple didn't return a sign-in. Please try again."
        }
    }
}

/// Turns Supabase and system errors into short sentences people can act on.
func friendlyAuthMessage(_ error: Error) -> String? {
    if let asError = error as? ASAuthorizationError, asError.code == .canceled { return nil }
    if let asError = error as? ASWebAuthenticationSessionError, asError.code == .canceledLogin { return nil }
    if let captcha = error as? CaptchaError, case .cancelled = captcha { return nil }
    let text = error.localizedDescription.lowercased()
    if text.contains("captcha") { return "We couldn't check that you're a person. Update the app or try again." }
    if text.contains("invalid login credentials") { return "That email and password don't match. Check them and try again." }
    if text.contains("email not confirmed") { return "Confirm your email first. We sent you a link when you signed up." }
    if text.contains("already registered") { return "There's already an account with this email. Sign in instead." }
    if text.contains("provider is not enabled") || text.contains("unsupported provider") { return "This sign-in option isn't switched on yet. Use email for now." }
    if text.contains("network") || text.contains("offline") { return "You're offline. Connect to the internet and try again." }
    if let asError = error as? ASAuthorizationError, asError.code == .unknown {
        return "Sign in with Apple isn't available in this build yet. Use email or Google for now."
    }
    return error.localizedDescription
}
