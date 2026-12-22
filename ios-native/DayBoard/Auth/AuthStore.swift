import Foundation
import AuthenticationServices
import CryptoKit
import UserNotifications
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

    /// Something to tell the person that outlives the screen it happened on. RootView shows it.
    var notice: String?

    /// While deleting, Apple's "access revoked" message is expected and mustn't sign anyone out early.
    private var deleting = false

    /// Permanently deletes the account through the same database function the web uses. People who use
    /// Sign in with Apple confirm with Apple first, so DayBoard's access to their Apple Account ends too.
    /// Trouble with Apple never blocks the deletion; they're told how to remove the access themselves.
    func deleteAccount(skipApple: Bool = false) async throws {
        guard let id = userID else { return }
        deleting = true
        defer { deleting = false }
        var removeByHand = false
        // Ask the server, because the saved session may be older than a newly linked Apple Account.
        let user = await (try? supabase.auth.user()) ?? supabase.auth.currentUser
        if let subject = Self.appleSubject(user) {
            removeByHand = true
            if !skipApple {
                do {
                    let code = try await AppleReauth.code(for: subject)
                    try await supabase.functions.invoke("revoke-apple", options: .init(body: ["code": code]))
                    removeByHand = false
                } catch let error as ASAuthorizationError where error.code == .canceled {
                    throw AuthError.appleCancelled
                } catch {
                    // Carry on: removeByHand stays true.
                }
            }
        }
        try await supabase.rpc("delete_my_account").execute()
        await signOut()
        await clearDeviceData(of: id)
        notice = removeByHand
            ? "Your account and everything in it is gone. To finish, open Settings on your iPhone, tap your name, then Sign in with Apple, and remove DayBoard."
            : "Your account and everything in it is gone."
    }

    /// Removes what this phone kept about a deleted account.
    private func clearDeviceData(of id: UUID) async {
        for key in ["guest-prefs", "guest-profile", "guestDisplayName", "lastAuthMethod", "assignment-done-times",
                    "live-activity-skipped", "live-activity-shown", "birthday-shown", "assistant-consent-\(id.uuidString.lowercased())"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        ScanAliases.clear(id)
        PhoneCalendars.shared.forget()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    /// Apple's ID for this person, when Sign in with Apple is linked to the account.
    private static func appleSubject(_ user: User?) -> String? {
        user?.identities?.first { $0.provider == "apple" }?.identityData?["sub"]?.stringValue
    }

    /// Signs out someone who came in with Apple and has since removed DayBoard from their Apple Account.
    func checkAppleAccess() async {
        guard isSignedIn, !deleting, lastMethod == .apple, let subject = Self.appleSubject(supabase.auth.currentUser),
              let access = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: subject),
              access == .revoked, isSignedIn, !deleting else { return }
        await signOut()
        notice = "DayBoard was removed from your Apple Account, so you've been signed out. Your data is still in your DayBoard account."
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
            state = .signedIn(userID: session.user.id, email: session.user.email, name: Self.savedName(session.user))
        } else {
            state = isGuest ? .guest : .signedOut
        }
    }

    private static func savedName(_ user: User) -> String? {
        user.userMetadata["display_name"]?.stringValue
            ?? user.userMetadata["full_name"]?.stringValue
            ?? user.userMetadata["name"]?.stringValue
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
        // Each nonce answers one request only.
        let nonce = appleNonce
        appleNonce = nil
        let authorization = try result.get()
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8),
              let nonce
        else { throw AuthError.appleFailed }
        let earlierMethod = lastMethod
        let session = try await supabase.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: token, nonce: nonce))
        lastMethod = .apple
        if AppleRules.isUnexpectedNewAccount(email: session.user.email, createdAt: session.user.createdAt, now: .now,
                                             usedAnotherMethodBefore: earlierMethod == .google || earlierMethod == .email) {
            notice = "This is a new, separate DayBoard account. You hid your email, so it can't be matched to the account you used here before. To get back to that one, sign out and sign in the way you did then."
        }
        // Apple only shares the name on the very first sign-in, so save it right away, and try again if that fails.
        if let name = AppleRules.nameToSave(given: credential.fullName?.givenName, family: credential.fullName?.familyName,
                                            existing: Self.savedName(session.user)) {
            for attempt in 1...3 {
                if (try? await supabase.auth.update(user: UserAttributes(data: ["display_name": .string(name)]))) != nil { break }
                try? await Task.sleep(for: .seconds(attempt))
            }
        }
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
    case appleFailed, appleCancelled

    var errorDescription: String? {
        switch self {
        case .appleFailed: "Apple didn't return a sign-in. Please try again."
        case .appleCancelled: "Nothing was deleted, because you closed Apple's confirmation."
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
    if text.contains("nonce") || text.contains("id_token") || text.contains("id token") { return "That Apple sign-in expired. Please try again." }
    if error is ASAuthorizationError {
        return "Apple couldn't finish signing you in. Check that you're signed in to your Apple Account in Settings, then try again."
    }
    return error.localizedDescription
}
