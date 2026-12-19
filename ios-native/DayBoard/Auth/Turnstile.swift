import UIKit
import WebKit

/// Cloudflare Turnstile, the CAPTCHA that Supabase checks on email sign-up, sign-in and password reset.
///
/// The widget runs in a hidden web view. Most people pass without seeing anything. If Cloudflare wants a
/// tap, a small sheet slides up with the check, and closes by itself once it passes.
/// With no site key in `Config.turnstileSiteKey`, `token()` returns nil and sign-in works as before.
final class Turnstile: NSObject, WKScriptMessageHandler, UIAdaptivePresentationControllerDelegate {
    static let shared = Turnstile()

    private static let handlerName = "turnstile"

    private var webView: WKWebView?
    private var sheet: UIViewController?
    private var continuation: CheckedContinuation<String, Error>?
    private var timeout: Task<Void, Never>?

    /// A fresh single-use token, or nil when CAPTCHA isn't set up in this build.
    func token() async throws -> String? {
        let siteKey = Config.turnstileSiteKey.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
        guard !siteKey.isEmpty else { return nil }
        finish(.failure(CaptchaError.cancelled)) // A check still running from an earlier tap.
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            start(siteKey: siteKey)
        }
    }

    // MARK: Running the check

    private func start(siteKey: String) {
        guard let window = Self.keyWindow else { return finish(.failure(CaptchaError.failed)) }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(self, name: Self.handlerName)

        // Inside the window (so it renders) but invisible and untouchable until a tap is needed.
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 80), configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        window.addSubview(view)
        webView = view

        // The page must look like it comes from dayboard.dev: that's the hostname the widget allows.
        view.loadHTMLString(Self.page(siteKey: siteKey), baseURL: URL(string: "https://dayboard.dev/"))
        startTimeout(seconds: 30)
    }

    private func startTimeout(seconds: Double) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finish(.failure(CaptchaError.timedOut))
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "token":
            if let token = body["token"] as? String, !token.isEmpty { finish(.success(token)) }
        case "interactive":
            showSheet()
        case "error", "unsupported":
            finish(.failure(CaptchaError.failed))
        default:
            break
        }
    }

    /// Cloudflare wants a tap: move the widget into a small sheet.
    private func showSheet() {
        guard sheet == nil, let webView, let presenter = Self.topController else { return }
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground

        let title = UILabel()
        title.text = "Quick check"
        title.font = .preferredFont(forTextStyle: .headline)
        let subtitle = UILabel()
        subtitle.text = "Tap the box so we know you're a person."
        subtitle.font = .preferredFont(forTextStyle: .subheadline)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        subtitle.textAlignment = .center

        var cancelStyle = UIButton.Configuration.plain()
        cancelStyle.title = "Cancel"
        let cancel = UIButton(configuration: cancelStyle, primaryAction: UIAction { [weak self] _ in
            self?.finish(.failure(CaptchaError.cancelled))
        })

        webView.removeFromSuperview()
        webView.alpha = 1
        webView.isUserInteractionEnabled = true

        let stack = UIStackView(arrangedSubviews: [title, subtitle, webView, cancel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: controller.view.safeAreaLayoutGuide.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -20),
            webView.widthAnchor.constraint(equalToConstant: 320),
            webView.heightAnchor.constraint(equalToConstant: 80)
        ])

        controller.sheetPresentationController?.detents = [.medium()]
        controller.sheetPresentationController?.prefersGrabberVisible = true
        controller.presentationController?.delegate = self
        sheet = controller
        presenter.present(controller, animated: true)
        startTimeout(seconds: 180) // Give people time to tap.
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        sheet = nil
        finish(.failure(CaptchaError.cancelled))
    }

    /// Hands back the result once and tears everything down.
    private func finish(_ result: Result<String, Error>) {
        let waiting = continuation
        continuation = nil
        timeout?.cancel()
        timeout = nil
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: Self.handlerName)
        webView?.removeFromSuperview()
        webView = nil
        if let sheet {
            self.sheet = nil
            sheet.dismiss(animated: true)
        }
        waiting?.resume(with: result)
    }

    // MARK: Helpers

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    private static var topController: UIViewController? {
        var controller = keyWindow?.rootViewController
        while let presented = controller?.presentedViewController { controller = presented }
        return controller
    }

    private static func page(siteKey: String) -> String {
        """
        <!doctype html>
        <html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>html,body{margin:0;background:transparent;display:flex;justify-content:center}</style>
        <script>
          function post(message) { window.webkit.messageHandlers.\(handlerName).postMessage(message); }
          function start() {
            turnstile.render('#check', {
              sitekey: '\(siteKey)',
              appearance: 'interaction-only',
              theme: 'auto',
              callback: function (token) { post({ type: 'token', token: token }); },
              'error-callback': function () { post({ type: 'error' }); return true; },
              'unsupported-callback': function () { post({ type: 'unsupported' }); },
              'before-interactive-callback': function () { post({ type: 'interactive' }); }
            });
          }
        </script>
        <script src="https://challenges.cloudflare.com/turnstile/v0/api.js?onload=start&render=explicit" async defer onerror="post({ type: 'error' })"></script>
        </head><body><div id="check"></div></body></html>
        """
    }
}

enum CaptchaError: LocalizedError {
    case failed, timedOut, cancelled

    var errorDescription: String? {
        switch self {
        case .failed: "We couldn't check that you're a person. Check your connection and try again."
        case .timedOut: "The security check took too long. Try again."
        case .cancelled: "The security check was cancelled."
        }
    }
}
