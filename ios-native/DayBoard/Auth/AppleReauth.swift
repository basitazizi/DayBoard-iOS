import AuthenticationServices
import UIKit

/// Asks for Face ID with Apple once more right before an account is deleted. Apple answers with a
/// single-use code that the server needs to end DayBoard's access. Nothing is kept afterwards.
@MainActor
final class AppleReauth: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    struct WrongAccount: Error {}

    private var continuation: CheckedContinuation<ASAuthorization, Error>?

    /// `subject` is Apple's ID for the person this DayBoard account belongs to.
    static func code(for subject: String) async throws -> String {
        let authorization = try await AppleReauth().authorize(subject)
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let data = credential.authorizationCode, let code = String(data: data, encoding: .utf8)
        else { throw AuthError.appleFailed }
        guard credential.user == subject else { throw WrongAccount() }
        return code
    }

    private func authorize(_ subject: String) async throws -> ASAuthorization {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.user = subject
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        return try await withCheckedThrowingContinuation {
            continuation = $0
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        continuation?.resume(returning: authorization)
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes[0]
        return scene.keyWindow ?? ASPresentationAnchor(windowScene: scene)
    }
}
