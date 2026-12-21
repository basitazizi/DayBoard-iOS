import Foundation

/// The decisions behind Sign in with Apple, kept free of Apple and Supabase types so Tests/run.sh can check them.
enum AppleRules {
    /// The name to save after signing in, or nil to leave the account's name alone. Apple shares a name only
    /// the first time (and again after access was removed), and it must never replace one already chosen.
    static func nameToSave(given: String?, family: String?, existing: String?) -> String? {
        guard (existing ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let full = [given, family].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
        return full.isEmpty ? nil : String(full.prefix(80))
    }

    /// True when a hidden email just made a second account for someone who used Google or email here before.
    /// Hidden emails can't be matched to an earlier account, so they should hear about it right away.
    static func isUnexpectedNewAccount(email: String?, createdAt: Date, now: Date, usedAnotherMethodBefore: Bool) -> Bool {
        usedAnotherMethodBefore
            && (email ?? "").lowercased().hasSuffix("@privaterelay.appleid.com")
            && abs(now.timeIntervalSince(createdAt)) < 120
    }
}
