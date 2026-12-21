// Checks for the Sign in with Apple decisions (DayBoard/Auth/AppleRules.swift).

import Foundation

func runAppleTests() {
    typealias A = AppleRules
    check(A.nameToSave(given: "Sam", family: "Lee", existing: nil) == "Sam Lee", "first sign-in saves the name")
    check(A.nameToSave(given: " Sam ", family: nil, existing: "  ") == "Sam", "a blank name counts as none")
    check(A.nameToSave(given: nil, family: "Lee", existing: nil) == "Lee", "family name alone is kept")
    check(A.nameToSave(given: "Sam", family: "Lee", existing: "Sammy") == nil, "a chosen name is never replaced")
    check(A.nameToSave(given: nil, family: nil, existing: nil) == nil, "returning user, no name from Apple")
    check(A.nameToSave(given: String(repeating: "a", count: 200), family: nil, existing: nil)?.count == 80, "name is limited to 80")

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let relay = "abc123@privaterelay.appleid.com"
    check(A.isUnexpectedNewAccount(email: relay, createdAt: now.addingTimeInterval(-3), now: now, usedAnotherMethodBefore: true), "new hidden-email account after Google is flagged")
    check(!A.isUnexpectedNewAccount(email: relay, createdAt: now.addingTimeInterval(-3), now: now, usedAnotherMethodBefore: false), "a first-ever sign-in isn't flagged")
    check(!A.isUnexpectedNewAccount(email: relay, createdAt: now.addingTimeInterval(-86400), now: now, usedAnotherMethodBefore: true), "a returning Apple user isn't flagged")
    check(!A.isUnexpectedNewAccount(email: "sam@example.com", createdAt: now, now: now, usedAnotherMethodBefore: true), "a shared email isn't flagged")
    check(!A.isUnexpectedNewAccount(email: "x@privaterelay.appleid.com.evil.com", createdAt: now, now: now, usedAnotherMethodBefore: true), "look-alike domain isn't a relay address")
}
