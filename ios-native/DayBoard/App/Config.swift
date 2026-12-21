import Foundation

/// Public settings for the app. The publishable key is designed to ship inside apps;
/// row-level security in Supabase is what protects each person's data.
enum Config {
    static let supabaseURL = URL(string: "https://htqblryncvzbnqrbthhl.supabase.co")!
    static let supabaseKey = "sb_publishable_IejQmZPWudWISlQSoiJBwA_e2hBiFab"

    /// Where Google sign-in returns to. Must also be listed in Supabase → Authentication → URL Configuration → Redirect URLs.
    static let authCallback = URL(string: "dayboard://auth-callback")!

    /// Cloudflare Turnstile site key (public) for the CAPTCHA on email sign-up, sign-in and password reset.
    /// Paste the site key from dash.cloudflare.com → Turnstile here. Never the secret key: that one only
    /// goes in Supabase → Authentication → Attack Protection. Empty = no CAPTCHA.
    static let turnstileSiteKey = "0x4AAAAAAGtFC4aXWLSg5ofx"

    /// The website's API (assistant, Canvas import) that the app shares.
    static let apiBase = URL(string: "https://dayboard.dev")!

    /// DayBoard in a browser, for using it on a computer.
    static let webApp = URL(string: "https://dayboard.dev")!

    /// The public website: what DayBoard is, help, and the legal pages.
    static let website = URL(string: "https://getdayboard.app")!
    static let support = website.appending(path: "support")
    static let privacyPolicy = website.appending(path: "privacy")
    static let terms = website.appending(path: "terms")
}
