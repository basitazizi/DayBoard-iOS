import Foundation

/// Public settings for the app. The publishable key is designed to ship inside apps;
/// row-level security in Supabase is what protects each person's data.
enum Config {
    static let supabaseURL = URL(string: "https://htqblryncvzbnqrbthhl.supabase.co")!
    static let supabaseKey = "sb_publishable_IejQmZPWudWISlQSoiJBwA_e2hBiFab"

    /// Where Google sign-in returns to. Must also be listed in Supabase → Authentication → URL Configuration → Redirect URLs.
    static let authCallback = URL(string: "dayboard://auth-callback")!

    /// The website's API (assistant, Canvas import) that the app shares.
    static let apiBase = URL(string: "https://dayboard.dev")!
}
