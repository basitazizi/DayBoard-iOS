import SwiftUI

/// The More tab (like the Android sheet): your profile, then every tool as an outlined tile.
struct MoreView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @State private var appeared = false

    private let tools: [Router.Tool] = [.school, .focus, .habits, .insights, .notes, .assistant, .settings, .canvas]

    var body: some View {
        @Bindable var router = router
        NavigationStack(path: $router.morePath) {
            ScrollView {
                VStack(spacing: 16) {
                    Button {
                        router.settingsTab = "profile"
                        router.morePath = [.settings]
                    } label: { accountCard }
                        .buttonStyle(PressableStyle())
                        .modifier(PopIn(appeared: appeared, index: 0))

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        ForEach(Array(tools.enumerated()), id: \.element) { index, tool in
                            NavigationLink(value: tool) { ToolTile(tool: tool, detail: detail(tool)) }
                                .buttonStyle(PressableStyle())
                                .modifier(PopIn(appeared: appeared, index: index + 1))
                        }
                    }

                    Link(destination: Config.webApp) {
                        HStack {
                            Image(systemName: "desktopcomputer")
                            Text("Use on a computer: dayboard.dev")
                            Spacer()
                            Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(16)
                        .background(Color.surface, in: .rect(cornerRadius: 20, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.line))
                    }
                    .modifier(PopIn(appeared: appeared, index: tools.count + 1))
                }
                .padding(16)
            }
            .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
            .navigationTitle("More")
            .navigationDestination(for: Router.Tool.self) { tool in
                switch tool {
                case .school: SchoolView()
                case .focus: FocusView()
                case .habits: HabitsView()
                case .insights: InsightsView()
                case .notes: NotesView()
                case .assistant: AssistantView()
                case .settings: SettingsView()
                case .canvas: CanvasView()
                }
            }
        }
        .onAppear { appeared = true }
    }

    private func detail(_ tool: Router.Tool) -> String? {
        switch tool {
        case .habits:
            let due = store.habits.filter(store.dueToday)
            return due.isEmpty ? nil : "\(due.filter { store.isHabitDone($0) }.count)/\(due.count)"
        case .notes: return store.notes.isEmpty ? nil : "\(store.notes.count)"
        case .focus: return store.focusMinutesToday > 0 ? "\(store.focusMinutesToday)m" : nil
        default: return nil
        }
    }

    private var accountCard: some View {
        HStack(spacing: 14) {
            ProfileAvatar(size: 58, ring: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(auth.displayName ?? "Guest").font(.title3.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(subtitle).font(.subheadline).foregroundStyle(Color.ink2).lineLimit(2)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Color.ink3)
        }
        .padding(16)
        .background {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.surface)
                Gradients.gradient(store.banner).opacity(0.22)
                    .clipShape(.rect(cornerRadius: 22, style: .continuous))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.line))
    }

    private var subtitle: String {
        if !store.profileText("tagline").isEmpty { return store.profileText("tagline") }
        if case .signedIn = auth.state { return auth.email ?? "Synced to your account" }
        return "Saved on this phone only · Edit profile"
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: Self { self }
    var label: String { rawValue.capitalized }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Animates a block in: slides up and fades, a little later for each index.
struct PopIn: ViewModifier {
    let appeared: Bool
    let index: Int

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.9)
            .offset(y: appeared ? 0 : 18)
            .animation(.spring(response: 0.5, dampingFraction: 0.8).delay(Double(index) * 0.04), value: appeared)
    }
}

struct Avatar: View {
    let name: String?
    var size: CGFloat = 32

    private var initials: String {
        guard let name else { return "" }
        let parts = name.split(whereSeparator: { $0 == " " || $0 == "@" }).prefix(2)
        return parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    var body: some View {
        ZStack {
            Circle().fill(Color(.systemGray5))
            if initials.isEmpty {
                Image(systemName: "person.fill").font(.system(size: size * 0.42)).foregroundStyle(.secondary)
            } else {
                Text(initials).font(.system(size: size * 0.38, weight: .semibold, design: .rounded)).foregroundStyle(.primary)
            }
        }
        .frame(width: size, height: size)
    }
}

private struct ToolTile: View {
    @Environment(\.palette) private var palette
    let tool: Router.Tool
    var detail: String?

    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: tool.icon)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 54, height: 54)
                    .background(Color.surface, in: .rect(cornerRadius: 17, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Color.line, lineWidth: 1.2))
                if let detail {
                    Text(detail)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(palette.onAccent)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(palette.accent, in: .capsule)
                        .offset(x: 8, y: -6)
                }
            }
            Text(tool.rawValue)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .contentShape(.rect)
    }
}
