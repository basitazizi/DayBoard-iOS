import SwiftUI
import PhotosUI

/// Settings, with the same four sections as the web (components/pages/settings.tsx):
/// Profile, Appearance, Dashboard and General. Everything is saved to `user_settings`. Profile and
/// General follow the person to dayboard.dev and the Android app; Appearance and the Dashboard layout
/// are kept for the iPhone only (`prefs.ios`, see `DataStore.iPhoneOnlyKeys`).
struct SettingsView: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @State private var tab = "profile"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Segmented(selection: $tab, options: [("profile", "Profile"), ("appearance", "Look"), ("dashboard", "Dashboard"), ("general", "General")])
                Group {
                    switch tab {
                    case "appearance": AppearanceSettings()
                    case "dashboard": DashboardSettings()
                    case "general": GeneralSettings()
                    default: ProfileSettings()
                    }
                }
                .transition(.opacity)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Settings")
        .navigationSubtitle("Make DayBoard yours")
        .onAppear {
            if let requested = router.settingsTab { tab = requested; router.settingsTab = nil }
        }
    }
}

// MARK: - Pieces

/// A setting with a title, a line of help, and a control on the right.
struct SettingLine<Control: View>: View {
    let title: String
    var detail: String?
    var first = false
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            if !first { Divider().overlay(Color.line) }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Color.ink2) }
                }
                Spacer(minLength: 8)
                control
            }
            .padding(.vertical, 12)
        }
    }
}

/// A round colour or gradient choice.
struct Swatch<Fill: ShapeStyle>: View {
    let selected: Bool
    let label: String
    let fill: Fill
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.select()
            action()
        } label: {
            Circle().fill(fill)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                .frame(width: 38, height: 38)
                .overlay { if selected { Image(systemName: "checkmark").font(.footnote.weight(.heavy)).foregroundStyle(.white).shadow(radius: 1) } }
                .padding(3)
                .overlay { if selected { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A bordered tile choice (theme, font, background).
struct ChoiceTile<Preview: View>: View {
    @Environment(\.palette) private var palette
    let selected: Bool
    let label: String
    let action: () -> Void
    @ViewBuilder var preview: Preview

    var body: some View {
        Button {
            Haptics.select()
            action()
        } label: {
            VStack(spacing: 8) {
                preview
                Text(label).font(.footnote.weight(.semibold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(selected ? palette.accentSoft.opacity(0.4) : Color.clear, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? palette.accent : Color.line, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Shrinks a picked photo to a small square JPEG data URL, like the web's `imageToDataUrl`.
enum ImageShrinker {
    static func image(_ data: Data, maxSide: CGFloat, square: Bool) -> UIImage? {
        guard let source = UIImage(data: data) else { return nil }
        let size = source.size
        let side = min(size.width, size.height)
        let crop = square ? CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side) : CGRect(origin: .zero, size: size)
        let scale = min(1, maxSide / max(crop.width, crop.height))
        let target = CGSize(width: (crop.width * scale).rounded(), height: (crop.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            source.draw(in: CGRect(x: -crop.minX * scale, y: -crop.minY * scale, width: size.width * scale, height: size.height * scale))
        }
    }

    static func dataURL(_ data: Data) -> String? {
        guard let image = image(data, maxSide: 160, square: true), let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
    }
}

// MARK: - Profile

struct ProfileSettings: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var name = ""
    @State private var nameStatus: String?
    @State private var savingName = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoError: String?
    @State private var confirmSignOut = false

    private static let months = Calendar.current.monthSymbols

    private var shownName: String { name.nonEmpty ?? auth.displayName ?? "Guest" }

    var body: some View {
        VStack(spacing: 16) {
            profileCard
            aboutCard
            avatarCard
            accountCard
            if auth.userID != nil { DeleteAccountCard() }
        }
        .onAppear { name = auth.name ?? "" }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                photoError = nil
                if let data = try? await item.loadTransferable(type: Data.self), let url = ImageShrinker.dataURL(data) {
                    store.setProfile(["photo": .string(url), "avatarKind": .string("photo")])
                    Haptics.success()
                } else {
                    photoError = "That image could not be used. Try a JPEG or PNG."
                }
                photoItem = nil
            }
        }
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Gradients.gradient(store.banner).frame(height: 110)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .bottom) {
                    ProfileAvatar(size: 88, ring: true)
                    Spacer()
                    if auth.userID != nil {
                        Chip(text: "Synced to your account", tone: .green, icon: "icloud")
                    } else {
                        Chip(text: "Saved on this phone", icon: "iphone")
                    }
                }
                .padding(.top, -44)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(shownName).font(.title2.bold())
                    if let pronouns = store.profileText("pronouns").nonEmpty { Text(pronouns).font(.subheadline).foregroundStyle(Color.ink3) }
                }
                .padding(.top, 8)
                if let tagline = store.profileText("tagline").nonEmpty { Text(tagline).foregroundStyle(Color.ink2) }
                if let motto = store.motto.nonEmpty { Text("\u{201C}\(motto)\u{201D}").italic().foregroundStyle(Color.ink2).padding(.top, 4) }
            }
            .padding(18)
        }
        .background(Color.surface)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.line))
    }

    private func field(_ label: String, key: String, limit: Int, placeholder: String, hint: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.footnote.weight(.semibold)).foregroundStyle(Color.ink2)
            TextField(placeholder, text: Binding(
                get: { store.profileText(key) },
                set: { store.setProfile([key: .string(String($0.prefix(limit)))]) }))
                .padding(.horizontal, 14).frame(height: 46)
                .background(Color.surface2, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
            if let hint { Text(hint).font(.caption).foregroundStyle(Color.ink3) }
        }
    }

    private var aboutCard: some View {
        let parts = store.profileText("birthday").split(separator: "-").compactMap { Int($0) }
        let month = parts.count == 2 ? parts[0] : 0
        let day = parts.count == 2 ? parts[1] : 0
        return DBCard {
            CardHeader(title: "About you")
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Display name").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink2)
                    HStack(spacing: 10) {
                        TextField("Your name", text: $name)
                            .textContentType(.name)
                            .padding(.horizontal, 14).frame(height: 46)
                            .background(Color.surface2, in: .rect(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
                            .onChange(of: name) { nameStatus = nil }
                        Button(savingName ? "Saving…" : "Save name") { saveName() }
                            .buttonStyle(AccentButtonStyle(small: false))
                            .disabled(savingName || name.trimmingCharacters(in: .whitespaces) == (auth.name ?? ""))
                            .opacity(name.trimmingCharacters(in: .whitespaces) == (auth.name ?? "") ? 0.45 : 1)
                    }
                    if let nameStatus { Text(nameStatus).font(.footnote).foregroundStyle(nameStatus == "Name saved." ? palette.color(.green) : palette.color(.rose)) }
                }
                field("Headline", key: "tagline", limit: 80, placeholder: "What you're about", hint: "Shown under your name, for example \u{201C}CS major · Class of 2028\u{201D}")
                field("Pronouns", key: "pronouns", limit: 30, placeholder: "Optional")
                field("Personal motto", key: "motto", limit: 120, placeholder: "Small steps every day", hint: "Shown at the top of your dashboard")
                VStack(alignment: .leading, spacing: 6) {
                    Text("Birthday").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink2)
                    // Field-sized boxes like the rest of the card, so the month name always fits on one line.
                    HStack(spacing: 10) {
                        choiceBox(month == 0 ? "Month" : Self.months[month - 1], empty: month == 0) {
                            Picker("Month", selection: Binding(get: { month }, set: { setBirthday($0, max(day, 1)) })) {
                                Text("Month").tag(0)
                                ForEach(1...12, id: \.self) { Text(Self.months[$0 - 1]).tag($0) }
                            }
                        }
                        .accessibilityLabel("Birthday month")
                        .accessibilityValue(month == 0 ? "Not set" : Self.months[month - 1])
                        choiceBox(day == 0 ? "Day" : "\(day)", empty: day == 0) {
                            Picker("Day", selection: Binding(get: { day }, set: { setBirthday(max(month, 1), $0) })) {
                                Text("Day").tag(0)
                                ForEach(1...31, id: \.self) { Text("\($0)").tag($0) }
                            }
                        }
                        .frame(width: 92)
                        .accessibilityLabel("Birthday day")
                        .accessibilityValue(day == 0 ? "Not set" : "\(day)")
                        if month > 0 {
                            Button("Clear birthday", systemImage: "trash") { store.setProfile(["birthday": .string("")]) }
                                .labelStyle(.iconOnly)
                                .foregroundStyle(Color.ink2)
                                .frame(width: 44, height: 46)
                                .contentShape(.rect)
                        }
                    }
                    Text("DayBoard greets you with a celebration that day. The year is never stored.").font(.caption).foregroundStyle(Color.ink3)
                }
            }
        }
    }

    /// A menu drawn like a text field: the choice on one line and an up-down chevron.
    private func choiceBox(_ text: String, empty: Bool, @ViewBuilder picker: () -> some View) -> some View {
        Menu {
            picker()
        } label: {
            HStack(spacing: 6) {
                Text(text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(empty ? Color.ink3 : .primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.ink3)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 46)
            .background(Color.surface2, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func setBirthday(_ month: Int, _ day: Int) {
        store.setProfile(["birthday": .string(month > 0 && day > 0 ? String(format: "%02d-%02d", month, day) : "")])
    }

    private func saveName() {
        savingName = true
        Task {
            do {
                try await auth.saveDisplayName(name)
                nameStatus = "Name saved."
                Haptics.success()
            } catch {
                nameStatus = "Could not save the name."
            }
            savingName = false
        }
    }

    private var avatarCard: some View {
        DBCard {
            CardHeader(title: "Avatar")
            Segmented(selection: Binding(get: { store.avatarKind }, set: { store.setProfile(["avatarKind": .string($0)]) }),
                      options: [("initials", "Initials"), ("emoji", "Emoji"), ("photo", "Photo")])
            if store.avatarKind == "emoji" {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 7), spacing: 8) {
                    ForEach(Gradients.emojis, id: \.self) { emoji in
                        let on = store.profileText("emoji") == emoji || (store.profileText("emoji").isEmpty && emoji == "🦊")
                        Button {
                            Haptics.select()
                            store.setProfile(["emoji": .string(emoji)])
                        } label: {
                            Text(emoji).font(.title2)
                                .frame(maxWidth: .infinity).aspectRatio(1, contentMode: .fit)
                                .background(on ? palette.accentSoft : Color.page, in: .rect(cornerRadius: 12))
                                .overlay { if on { RoundedRectangle(cornerRadius: 12).strokeBorder(palette.accent, lineWidth: 2) } }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 14)
            }
            if store.avatarKind == "photo" || store.avatarPhoto == nil {
                HStack(spacing: 10) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(store.avatarPhoto == nil ? "Choose a photo" : "Change photo", systemImage: "camera")
                    }
                    .buttonStyle(SoftButtonStyle(small: true))
                    if store.avatarPhoto != nil {
                        Button(role: .destructive) {
                            store.setProfile(["photo": .string(""), "avatarKind": .string("initials")])
                        } label: { Label("Remove", systemImage: "trash") }
                        .buttonStyle(SoftButtonStyle(small: true))
                        .foregroundStyle(palette.color(.rose))
                    }
                }
                .padding(.top, 14)
                Text("Your photo is shrunk to a small square on your phone before it is saved.").font(.caption).foregroundStyle(Color.ink3).padding(.top, 6)
            }
            if let photoError { Text(photoError).font(.footnote).foregroundStyle(palette.color(.rose)).padding(.top, 6) }

            if store.avatarKind != "photo" {
                SmallLabel(text: "Avatar colour").padding(.top, 18).padding(.bottom, 8)
                gradientRow(selected: store.avatarColor) { store.setProfile(["avatarColor": .string($0)]) }
            }
            SmallLabel(text: "Profile banner").padding(.top, 18).padding(.bottom, 8)
            gradientRow(selected: store.banner) { store.setProfile(["banner": .string($0)]) }
        }
    }

    private func gradientRow(selected: String, pick: @escaping (String) -> Void) -> some View {
        FlowRow(spacing: 8) {
            ForEach(Gradients.order, id: \.self) { key in
                Swatch(selected: selected == key, label: Gradients.all[key]!.label, fill: Gradients.gradient(key)) { pick(key) }
            }
        }
    }

    private var accountCard: some View {
        DBCard {
            CardHeader(title: "Account") {
                Chip(text: auth.userID != nil ? "Signed in" : "Guest", tone: auth.userID != nil ? .green : .amber)
            }
            SmallLabel(text: "Email")
            Text(auth.email ?? "Not signed in").padding(.top, 2)
            SmallLabel(text: "Timezone").padding(.top, 12)
            Text(TimeZone.current.identifier.replacingOccurrences(of: "_", with: " ")).padding(.top, 2)
            Group {
                if auth.userID != nil {
                    Button { confirmSignOut = true } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
                        .buttonStyle(SoftButtonStyle())
                } else {
                    Button("Sign in or create an account") { Task { await auth.signOut() } }
                        .buttonStyle(AccentButtonStyle())
                }
            }
            .padding(.top, 16)
            Link(destination: Config.privacyPolicy) {
                Text("Read how your information is handled in the ") + Text("privacy policy").underline().bold() + Text(".")
            }
            .font(.footnote).foregroundStyle(Color.ink3).padding(.top, 14)
        }
        .confirmationDialog("Sign out of DayBoard?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await auth.signOut() } }
        } message: {
            Text("Your data stays in your account. Sign in again any time.")
        }
    }
}

/// Permanently deletes the signed-in account and everything in it, through the same database
/// function the web uses (`delete_my_account`). The person types DELETE to confirm.
private struct DeleteAccountCard: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.palette) private var palette
    @State private var open = false
    @State private var typed = ""
    @State private var busy = false
    @State private var error: String?
    @State private var appleCancelled = false

    var body: some View {
        DBCard {
            CardHeader(title: "Delete account")
            Text("Permanently deletes your account and everything in it: tasks, calendar, classes, grades, habits, notes, focus history and profile. This can't be undone.")
                .font(.footnote).foregroundStyle(Color.ink2)
            if open {
                TextField("Type DELETE to confirm", text: $typed)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .padding(.horizontal, 14).frame(height: 46)
                    .background(Color.surface2, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
                    .padding(.top, 12)
                HStack {
                    Button(busy ? "Deleting…" : "Delete my account forever", role: .destructive) { remove() }
                        .buttonStyle(SoftButtonStyle(small: true))
                        .foregroundStyle(palette.color(.rose))
                        .disabled(typed.trimmingCharacters(in: .whitespaces) != "DELETE" || busy)
                    Button("Cancel") { open = false; typed = ""; error = nil; appleCancelled = false }
                        .buttonStyle(SoftButtonStyle(small: true))
                }
                .padding(.top, 10)
                if let error { Text(error).font(.footnote).foregroundStyle(palette.color(.rose)).padding(.top, 6) }
                if appleCancelled {
                    // Someone who can't confirm with Apple must still be able to delete their account.
                    Button("Delete without confirming with Apple", role: .destructive) { remove(skipApple: true) }
                        .buttonStyle(SoftButtonStyle(small: true))
                        .foregroundStyle(palette.color(.rose))
                        .disabled(typed.trimmingCharacters(in: .whitespaces) != "DELETE" || busy)
                        .padding(.top, 6)
                }
            } else {
                Button { open = true } label: { Label("Delete account", systemImage: "trash") }
                    .buttonStyle(SoftButtonStyle(small: true))
                    .foregroundStyle(palette.color(.rose))
                    .padding(.top, 12)
            }
        }
    }

    private func remove(skipApple: Bool = false) {
        busy = true
        error = nil
        appleCancelled = false
        Task {
            do { try await auth.deleteAccount(skipApple: skipApple) }
            catch {
                busy = false
                if case AuthError.appleCancelled = error {
                    appleCancelled = true
                    self.error = error.localizedDescription
                } else {
                    self.error = "Your account could not be deleted. Please try again."
                }
            }
        }
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var wallpaperItem: PhotosPickerItem?
    @State private var showWallpaperPicker = false
    @State private var customColor = Color.blue

    var body: some View {
        VStack(spacing: 16) {
            DBCard {
                CardHeader(title: "Theme")
                HStack(spacing: 10) {
                    ForEach([(Appearance.light, "Light"), (.dark, "Dark"), (.system, "Match device")], id: \.0) { mode, label in
                        ChoiceTile(selected: appearance == mode, label: label, action: { appearance = mode }) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(mode == .light ? AnyShapeStyle(Color(UIColor(hex: "#f4f3ee"))) : mode == .dark ? AnyShapeStyle(Color(UIColor(hex: "#14161c"))) :
                                        AnyShapeStyle(LinearGradient(stops: [.init(color: Color(UIColor(hex: "#f4f3ee")), location: 0.5), .init(color: Color(UIColor(hex: "#14161c")), location: 0.5)], startPoint: .leading, endPoint: .trailing)))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line))
                                .frame(height: 48)
                        }
                    }
                }
                SmallLabel(text: "Accent colour").padding(.top, 18).padding(.bottom, 8)
                FlowRow(spacing: 8) {
                    ForEach(Palette.choices, id: \.key) { choice in
                        Swatch(selected: store.accentKey == choice.key, label: choice.label, fill: Color(UIColor(hex: choice.swatch))) {
                            store.setPrefs(["accent": .string(choice.key)])
                        }
                    }
                    ColorPicker("Pick any colour", selection: Binding(
                        get: { store.accentKey == "custom" ? Color(UIColor(hex: store.customAccent)) : customColor },
                        set: { store.setPrefs(["accent": .string("custom"), "customAccent": .string(UIColor($0).hexString)]) }),
                                supportsOpacity: false)
                        .labelsHidden()
                        .frame(width: 44, height: 44)
                        .overlay { if store.accentKey == "custom" { Circle().strokeBorder(Color.primary, lineWidth: 2).allowsHitTesting(false) } }
                }
                Text("The last circle lets you pick any colour you like.").font(.caption).foregroundStyle(Color.ink3).padding(.top, 6)
            }

            DBCard {
                CardHeader(title: "Text")
                SmallLabel(text: "Font").padding(.bottom, 8)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach([("modern", "Modern", Font.Design.default), ("friendly", "Friendly", .rounded), ("classic", "Classic", .serif), ("mono", "Typewriter", .monospaced)], id: \.0) { key, label, design in
                        ChoiceTile(selected: store.font == key, label: label, action: { store.setPrefs(["font": .string(key)]) }) {
                            Text("Aa").font(.system(size: 28, weight: .semibold, design: design)).frame(height: 40)
                        }
                        .fontDesign(design)
                    }
                }
                SmallLabel(text: "Text size").padding(.top, 18).padding(.bottom, 8)
                Segmented(selection: Binding(get: { store.textSize }, set: { store.setPrefs(["textSize": .string($0)]) }),
                          options: [("small", "Small"), ("default", "Default"), ("large", "Large"), ("xlarge", "Extra large")])
            }

            DBCard {
                CardHeader(title: "Background")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach([("plain", "Plain"), ("dots", "Dots"), ("grid", "Grid"), ("aurora", "Aurora"), ("sunset", "Sunset"), ("ocean", "Ocean"), ("wallpaper", "My photo")], id: \.0) { key, label in
                        ChoiceTile(selected: store.backdrop == key, label: label, action: {
                            if key == "wallpaper", store.wallpaper == nil { showWallpaperPicker = true }
                            else { store.setPrefs(["backdrop": .string(key)]) }
                        }) {
                            ZStack {
                                Backdrop(style: key, wallpaper: store.wallpaper)
                                if key == "wallpaper", store.wallpaper == nil {
                                    Image(systemName: "photo.badge.plus").foregroundStyle(Color.ink3)
                                }
                            }
                            .frame(height: 56)
                            .clipShape(.rect(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.line))
                        }
                    }
                }
                if store.wallpaper != nil {
                    HStack(spacing: 10) {
                        Button { showWallpaperPicker = true } label: { Label("Change photo", systemImage: "photo") }
                            .buttonStyle(SoftButtonStyle(small: true))
                        Button("Remove photo") {
                            store.setWallpaper(nil)
                            if store.backdrop == "wallpaper" { store.setPrefs(["backdrop": .string("plain")]) }
                        }
                        .buttonStyle(SoftButtonStyle(small: true))
                        .foregroundStyle(palette.color(.rose))
                    }
                    .padding(.top, 12)
                    Text("Background photos stay on this phone.").font(.caption).foregroundStyle(Color.ink3).padding(.top, 6)
                }
            }
            .photosPicker(isPresented: $showWallpaperPicker, selection: $wallpaperItem, matching: .images)

            DBCard {
                CardHeader(title: "Layout and feel")
                SettingLine(title: "Density", detail: "Compact fits more on the screen", first: true) { EmptyView() }
                Segmented(selection: Binding(get: { store.compact ? "compact" : "comfortable" }, set: { store.setPrefs(["density": .string($0)]) }),
                          options: [("comfortable", "Comfortable"), ("compact", "Compact")])
                    .padding(.bottom, 4)
                SettingLine(title: "Celebrations", detail: "A burst of confetti when you finish something") {
                    Toggle("Celebrations", isOn: Binding(get: { store.celebrate }, set: { store.setPrefs(["celebrate": .bool($0)]) }))
                        .labelsHidden().tint(palette.toggle)
                }
            }
        }
        .onChange(of: wallpaperItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = ImageShrinker.image(data, maxSide: 1600, square: false) {
                    store.setWallpaper(image)
                    store.setPrefs(["backdrop": .string("wallpaper")])
                }
                wallpaperItem = nil
            }
        }
    }
}

// MARK: - Dashboard

struct DashboardSettings: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var arranging = false

    var body: some View {
        let widgets = store.widgets
        VStack(spacing: 16) {
            DBCard {
                CardHeader(title: "Cards on Today") {
                    Chip(text: "\(widgets.filter(\.visible).count) shown")
                }
                VStack(spacing: 0) {
                    ForEach(Array(widgets.enumerated()), id: \.element.id) { index, slot in
                        SettingLine(title: slot.id.label, detail: slot.id.detail + (slot.id.small ? " · small" : ""), first: index == 0) {
                            Toggle("Show \(slot.id.label)", isOn: Binding(get: { slot.visible }, set: { on in
                                store.setWidgets(widgets.map { $0.id == slot.id ? WidgetSlot(id: $0.id, visible: on, column: $0.column) : $0 })
                            }))
                            .labelsHidden().tint(palette.toggle)
                        }
                        .opacity(slot.visible ? 1 : 0.6)
                    }
                }
                Button { arranging = true } label: { Label("Reorder cards", systemImage: "arrow.up.arrow.down") }
                    .buttonStyle(SoftButtonStyle(small: true))
                    .padding(.top, 8)
            }

            CountdownCard()

            DBCard {
                CardHeader(title: "More")
                SettingLine(title: "Try the confetti", detail: "What you'll see when you finish something", first: true) {
                    Button { store.celebrate(force: true) } label: { Label("Celebrate", systemImage: "party.popper") }
                        .buttonStyle(SoftButtonStyle(small: true))
                }
                SettingLine(title: "Reset the layout", detail: "Puts every card back where it started") {
                    Button { store.setWidgets(WidgetSlot.iPhoneDefaults) } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(SoftButtonStyle(small: true))
                }
            }
        }
        .sheet(isPresented: $arranging) { CustomizeTodaySheet().modifier(LookAndFeel()) }
    }
}

private struct CountdownCard: View {
    @Environment(DataStore.self) private var store
    @State private var title = ""
    @State private var date = Date.now
    @State private var hasDate = false

    var body: some View {
        DBCard {
            CardHeader(title: "Countdown")
            Text("Count the days to something you're looking forward to: a trip, a break, a big game.")
                .font(.footnote).foregroundStyle(Color.ink2).padding(.bottom, 10)
            TextField("Spring break", text: $title)
                .padding(.horizontal, 14).frame(height: 46)
                .background(Color.surface2, in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.line))
                .onChange(of: title) { save() }
            HStack {
                Text("Date").font(.body.weight(.semibold))
                Spacer()
                if hasDate {
                    DatePicker("Date", selection: $date, displayedComponents: .date).labelsHidden()
                        .onChange(of: date) { save() }
                } else {
                    Button("Pick a date") { hasDate = true; save() }.buttonStyle(SoftButtonStyle(small: true))
                }
            }
            .padding(.top, 12)
            if store.countdown != nil {
                Button("Clear countdown") {
                    store.setPrefs(["countdown": .null])
                    title = ""; hasDate = false
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2).padding(.top, 10)
            }
        }
        .onAppear {
            title = store.countdown?.title ?? ""
            if let saved = store.countdown?.date, let day = DayKey.date(saved) { date = day; hasDate = true }
        }
    }

    private func save() {
        store.setCountdown(title: title, date: hasDate ? date : nil)
        // Picking a date turns the countdown card on, like the web.
        if hasDate, let slot = store.widgets.first(where: { $0.id == .countdown }), !slot.visible {
            store.setWidgets(store.widgets.map { $0.id == .countdown ? WidgetSlot(id: $0.id, visible: true, column: $0.column) : $0 })
        }
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var confirmLook = false

    var body: some View {
        VStack(spacing: 16) {
            DBCard {
                CardHeader(title: "Date and time")
                SettingLine(title: "24-hour clock", detail: "Show 14:30 instead of 2:30 PM", first: true) {
                    Toggle("24-hour clock", isOn: Binding(get: { store.clock24 }, set: { store.setPrefs(["clock24": .bool($0)]) }))
                        .labelsHidden().tint(palette.toggle)
                }
                SettingLine(title: "Week starts on", detail: "Used by the calendar and the habits grid") { EmptyView() }
                Segmented(selection: Binding(get: { store.weekStart }, set: { store.setPrefs(["weekStart": .integer($0)]) }),
                          options: [(0, "Sunday"), (1, "Monday")])
            }

            DBCard {
                CardHeader(title: "Assistant") { Chip(text: "On-device", icon: "lock") }
                SettingLine(title: "Plan study sessions automatically", detail: "When an exam is added, set aside time before it", first: true) {
                    Toggle("Plan study sessions automatically", isOn: Binding(get: { store.autoPlanStudy }, set: { store.setPrefs(["autoPlanStudy": .bool($0)]) }))
                        .labelsHidden().tint(palette.toggle)
                }
                SettingLine(title: "Daily focus goal", detail: "Used on Today and in Insights") { EmptyView() }
                Segmented(selection: Binding(get: { store.focusGoalMinutes }, set: { store.setPrefs(["focusGoalMinutes": .integer($0)]) }),
                          options: [(60, "1h"), (120, "2h"), (180, "3h"), (240, "4h")])
            }

            CalendarsCard()

            NotificationsCard()

            SmartScanCard()

            AboutCard()

            DBCard {
                CardHeader(title: "Start over")
                SettingLine(title: "Reset appearance and layout", detail: "Colours, font, background and Today's cards go back to the defaults. Your profile and data stay.", first: true) {
                    Button { confirmLook = true } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                        .buttonStyle(SoftButtonStyle(small: true))
                }
            }
            .confirmationDialog("Reset appearance and layout?", isPresented: $confirmLook, titleVisibility: .visible) {
                Button("Reset", role: .destructive) { store.resetAppearance() }
            }
        }
    }
}

/// DayBoard outside the app: the web app for a computer, the public website, help and the legal pages.
private struct AboutCard: View {
    var body: some View {
        DBCard {
            CardHeader(title: "About DayBoard")
            VStack(spacing: 0) {
                row("Use DayBoard on a computer", detail: "dayboard.dev", icon: "desktopcomputer", to: Config.webApp)
                row("Website", detail: "getdayboard.app", icon: "globe", to: Config.website)
                row("Help and support", icon: "questionmark.circle", to: Config.support)
                row("Privacy Policy", icon: "hand.raised", to: Config.privacyPolicy)
                row("Terms of Service", icon: "doc.text", to: Config.terms)
            }
        }
    }

    private func row(_ title: String, detail: String? = nil, icon: String, to url: URL) -> some View {
        VStack(spacing: 0) {
            if url != Config.webApp { Divider().overlay(Color.line) }
            Link(destination: url) {
                HStack(spacing: 12) {
                    Image(systemName: icon).foregroundStyle(Color.ink2).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.body.weight(.semibold))
                        if let detail { Text(detail).font(.footnote).foregroundStyle(Color.ink2) }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
                }
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .padding(.vertical, 5)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Smart Scan's remembered course names ("Comp Org" is CS 250), kept only on this phone.
private struct SmartScanCard: View {
    @Environment(DataStore.self) private var store
    @State private var showNames = false
    @State private var count = 0

    var body: some View {
        DBCard {
            CardHeader(title: "Smart Scan") { Chip(text: "On this iPhone", icon: "lock") }
            SettingLine(title: "Course names", detail: count == 0 ? "None yet. When you pick a course for a name on a scan, it's remembered here."
                                                                : "\(count) name\(count == 1 ? "" : "s") remembered from your scans", first: true) {
                Button("Manage") { showNames = true }
                    .buttonStyle(SoftButtonStyle(small: true))
                    .disabled(count == 0)
            }
        }
        .onAppear { count = ScanAliases.load(store.userID).count }
        .sheet(isPresented: $showNames, onDismiss: { count = ScanAliases.load(store.userID).count }) {
            ScanAliasesView().modifier(LookAndFeel())
        }
    }
}

private struct NotificationsCard: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: Reminders.Status?
    @State private var testing = false
    @State private var testFailed = false

    var body: some View {
        DBCard {
            CardHeader(title: "Notifications") { Image(systemName: "bell").foregroundStyle(Color.ink3).accessibilityHidden(true) }
            switch status {
            case .granted:
                SettingLine(title: "Allowed on this iPhone", detail: "Reminders arrive even when DayBoard is closed", first: true) {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(palette.color(.green)).accessibilityHidden(true)
                }
            case .denied:
                SettingLine(title: "Notifications are off", detail: "Turn on Allow Notifications for DayBoard in iPhone Settings", first: true) {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(AccentButtonStyle(small: true))
                }
            case .unknown:
                SettingLine(title: "Get reminders on this iPhone", detail: "A nudge before things start", first: true) {
                    Button("Turn on") {
                        Haptics.tap()
                        if store.reminderGroups.isEmpty { store.setReminderGroups(Set(ReminderPlan.Group.allCases)) }
                        ask()
                    }
                    .buttonStyle(AccentButtonStyle(small: true))
                }
            case nil: EmptyView()
            }
            // Nothing below could work while iOS blocks notifications.
            Group {
                kind(.classes, "Classes and events", detail: "Before they start")
                kind(.exams, "Exams and assignments", detail: "Before they start or are due")
                kind(.tasks, "Tasks", detail: "Before the time you set")
                SettingLine(title: "Morning plan", detail: "Your day at \(DayKey.timeLabel(ReminderPlan.morningMinute)), when something is planned") {
                    Toggle("Morning plan", isOn: Binding(get: { store.morningPlan }, set: { on in
                        store.setPrefs(["morningPlan": .bool(on)])
                        if on, status == .unknown { ask() } else { Reminders.refreshSoon(store) }
                    }))
                    .labelsHidden().tint(palette.toggle)
                }
                SettingLine(title: "How early", detail: "Minutes before the start or due time") { EmptyView() }
                Segmented(selection: Binding(get: { store.reminderLead }, set: { lead in
                    store.setPrefs(["reminderLead": .integer(lead)])
                    Reminders.refreshSoon(store)
                }), options: [(5, "5"), (10, "10"), (15, "15"), (30, "30")])
            }
            .disabled(status == .denied)
            .opacity(status == .denied ? 0.5 : 1)
            if status == .granted {
                Button(testing ? "Arriving in 5 seconds. Lock your iPhone to see it there." : "Send test notification", systemImage: "bell.badge") {
                    Haptics.tap()
                    Task {
                        testing = await Reminders.sendTest()
                        testFailed = !testing
                        try? await Task.sleep(for: .seconds(6))
                        testing = false
                    }
                }
                .buttonStyle(SoftButtonStyle(small: true))
                .disabled(testing)
                .padding(.top, 14)
                if testFailed {
                    Text("iOS didn't accept the test. Check Notifications in iPhone Settings.").font(.footnote).foregroundStyle(.orange).padding(.top, 6)
                }
            }
        }
        .task { status = await Reminders.status() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // Coming back from iPhone Settings, where this may have changed.
            Task { status = await Reminders.status(); await Reminders.reschedule(store) }
        }
    }

    private func ask() {
        Task {
            status = await Reminders.requestPermission()
            await Reminders.reschedule(store)
        }
    }

    private func kind(_ group: ReminderPlan.Group, _ title: String, detail: String) -> some View {
        SettingLine(title: title, detail: detail) {
            Toggle(title, isOn: Binding(get: { store.reminderGroups.contains(group) }, set: { on in
                var groups = store.reminderGroups
                if on { groups.insert(group) } else { groups.remove(group) }
                store.setReminderGroups(groups)
                if on, status == .unknown { ask() }
            }))
            .labelsHidden().tint(palette.toggle)
        }
    }
}
