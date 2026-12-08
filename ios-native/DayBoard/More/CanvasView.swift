import SwiftUI

/// Canvas (web Canvas import): paste your Canvas Calendar Feed link and DayBoard keeps your
/// assignments and exams in sync. The link is handled by dayboard.dev and never shown again once saved.
struct CanvasView: View {
    @Environment(DataStore.self) private var store
    @Environment(AuthStore.self) private var auth
    @Environment(\.palette) private var palette
    @State private var status: [String: Any]?
    @State private var feed = ""
    @State private var busy = false
    @State private var message: String?
    @State private var failed = false
    @State private var confirmDisconnect = false

    private var connected: Bool { status?["connected"] as? Bool ?? false }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                DBCard {
                    HStack(spacing: 12) {
                        IconTile(systemName: "link", tone: connected ? .green : .accent, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(connected ? "Canvas is connected" : "Connect Canvas").font(.headline)
                            Text(connected ? "Assignments and exams sync to DayBoard on every device." : "Bring in assignments, quizzes and exams automatically.")
                                .font(.subheadline).foregroundStyle(Color.ink2)
                        }
                    }
                }
                if !auth.isSignedIn {
                    DBCard {
                        Text("Canvas sync is saved to your account, so it needs you to be signed in. Sign in from Settings → Profile, then come back here.")
                            .font(.subheadline).foregroundStyle(Color.ink2)
                    }
                } else if status == nil {
                    ProgressView().padding(40)
                } else if connected {
                    connectedCard
                } else {
                    connectCard
                }
                if let message {
                    Label(message, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .font(.subheadline).foregroundStyle(failed ? palette.color(.rose) : Color.ink2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Canvas")
        .task { if auth.isSignedIn { await call(["action": "status"]) } }
        .confirmationDialog("Disconnect Canvas?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect, keep imported items") { Task { await call(["action": "disconnect", "keepItems": true]) } }
            Button("Disconnect and remove imported items", role: .destructive) { Task { await call(["action": "disconnect", "keepItems": false]) } }
        } message: {
            Text("Items you've edited are always kept.")
        }
    }

    private var connectCard: some View {
        DBCard {
            CardHeader(title: "Your Calendar Feed link")
            VStack(alignment: .leading, spacing: 12) {
                Text("In Canvas, open **Calendar**, then tap **Calendar Feed** at the bottom and copy the link. It looks like https://school.instructure.com/feeds/calendars/user_….ics")
                    .font(.subheadline).foregroundStyle(Color.ink2)
                TextField("Paste link", text: $feed, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .padding(12).background(Color.surface2, in: .rect(cornerRadius: 12))
                HStack {
                    Button("Paste") { if let text = UIPasteboard.general.string { feed = text } }
                        .buttonStyle(SoftButtonStyle(small: true))
                    Spacer()
                    Button {
                        Task { await call(["action": "connect", "feedUrl": feed.trimmingCharacters(in: .whitespacesAndNewlines)]) }
                    } label: {
                        if busy { ProgressView().tint(palette.onAccent) } else { Text("Connect") }
                    }
                    .buttonStyle(AccentButtonStyle(small: true))
                    .disabled(feed.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                }
                Label("Treat this link like a password. DayBoard stores it securely and never shows it again.", systemImage: "lock")
                    .font(.caption).foregroundStyle(Color.ink3)
            }
        }
    }

    private var connectedCard: some View {
        DBCard {
            VStack(alignment: .leading, spacing: 10) {
                row("Feed", status?["feed"] as? String ?? "Saved")
                row("Last synced", (status?["lastSyncedAt"] as? String).flatMap { FocusHistory.parse($0) }.map { $0.formatted(.relative(presentation: .named)) } ?? "Not yet")
                row("Status", label(status?["lastStatus"] as? String))
                if let error = status?["lastError"] as? String, !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(palette.color(.rose))
                }
                HStack {
                    Button {
                        Task { await call(["action": "sync", "force": true]) }
                    } label: {
                        if busy { ProgressView().tint(palette.onAccent) } else { Label("Sync now", systemImage: "arrow.triangle.2.circlepath") }
                    }
                    .buttonStyle(AccentButtonStyle(small: true))
                    .disabled(busy)
                    Spacer()
                    Button("Disconnect", role: .destructive) { confirmDisconnect = true }
                        .buttonStyle(SoftButtonStyle(small: true))
                }
                .padding(.top, 6)
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundStyle(Color.ink2)
            Spacer()
            Text(value).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
        }
    }

    private func label(_ status: String?) -> String {
        switch status {
        case "ok", "synced": "Up to date"
        case "unchanged": "No changes"
        case "broken": "Link stopped working"
        case "error": "Will retry"
        case "never": "Waiting for first sync"
        default: status?.capitalized ?? "–"
        }
    }

    private func call(_ body: [String: Any]) async {
        busy = true
        defer { busy = false }
        var request = body
        request["timezone"] = TimeZone.current.identifier
        do {
            let json = try await WebAPI.post("api/canvas", body: request)
            status = json
            failed = false
            if let outcome = json["outcome"] as? [String: Any] {
                message = outcome["message"] as? String
                if outcome["status"] as? String == "broken" { failed = true }
                await store.load(userID: store.userID)
            } else if body["action"] as? String == "disconnect" {
                message = "Canvas disconnected."
                await store.load(userID: store.userID)
            }
            if body["action"] as? String == "connect" { feed = "" }
        } catch {
            if status == nil { status = ["connected": false] }
            message = error.localizedDescription
            failed = true
        }
    }
}
