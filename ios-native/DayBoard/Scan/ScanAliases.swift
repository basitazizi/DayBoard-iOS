import Foundation

/// Course names the person confirmed in Smart Scan ("Comp Org" is CS 250), so the next scan knows them.
/// Kept only on this phone, in a file per account (and one for guest mode). Never uploaded, never shared,
/// and never used for anything but matching that person's own scans. Settings → Smart Scan lists them.
enum ScanAliases {
    struct Entry: Codable, Hashable, Identifiable {
        /// The name as the page wrote it, for showing.
        var name: String
        /// The same name, normalised for matching.
        var key: String
        var courseID: String
        var id: String { key }
    }

    private static func url(_ userID: UUID?) -> URL {
        URL.applicationSupportDirectory.appending(path: "scan-aliases-\(userID?.uuidString.lowercased() ?? "guest").json")
    }

    static func load(_ userID: UUID?) -> [Entry] {
        guard let data = try? Data(contentsOf: url(userID)) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private static func save(_ entries: [Entry], _ userID: UUID?) {
        let target = url(userID)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Normalised name → course id, for the matcher.
    static func table(_ userID: UUID?) -> [String: String] {
        Dictionary(load(userID).map { ($0.key, $0.courseID) }, uniquingKeysWith: { _, new in new })
    }

    /// Remembers that `name` means `courseID`. Names too short or too long to be a course aren't kept.
    static func remember(_ name: String, courseID: String, userID: UUID?) {
        let display = ScanText.clean(name, limit: 120)
        let key = MatchText.normalize(display)
        guard key.count >= 2, key.count <= 120 else { return }
        var entries = load(userID).filter { $0.key != key }
        entries.append(Entry(name: display, key: key, courseID: courseID))
        save(Array(entries.suffix(500)), userID)
    }

    static func relink(_ key: String, to courseID: String, userID: UUID?) {
        var entries = load(userID)
        guard let i = entries.firstIndex(where: { $0.key == key }) else { return }
        entries[i].courseID = courseID
        save(entries, userID)
    }

    /// Forgets everything for one account, when it's deleted.
    static func clear(_ userID: UUID) {
        try? FileManager.default.removeItem(at: url(userID))
    }

    static func remove(_ key: String, userID: UUID?) {
        save(load(userID).filter { $0.key != key }, userID)
    }
}
