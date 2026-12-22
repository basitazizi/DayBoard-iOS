import SwiftUI
import UIKit

// The same design tokens as the web app (app/globals.css): a warm page background, white cards,
// an accent colour the person picks (black and white by default), and five tones for kinds of things.

extension UIColor {
    convenience init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(clean, radix: 16) ?? 0
        self.init(red: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// Mixes this colour with another: `amount` 0 keeps self, 1 is all `other`.
    func mixed(with other: UIColor, _ amount: CGFloat) -> UIColor {
        var (r1, g1, b1, a1, r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0, 0, 0, 0, 0)
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount, blue: b1 + (b2 - b1) * amount, alpha: a1 + (a2 - a1) * amount)
    }

    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(round(max(0, min(1, r)) * 255)), Int(round(max(0, min(1, g)) * 255)), Int(round(max(0, min(1, b)) * 255)))
    }

    var isLight: Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.62
    }
}

extension Color {
    /// A colour with a light-mode and a dark-mode value.
    static func dynamic(_ light: String, _ dark: String) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    static func dynamic(_ light: UIColor, _ dark: UIColor) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    // Page and card colours (web `--bg`, `--surface`, `--line`, `--track`).
    static let page = Color.dynamic("#f4f3ee", "#0f1116")
    static let surface = Color.dynamic("#ffffff", "#181b22")
    static let surface2 = Color.dynamic("#fbfaf7", "#13161c")
    static let line = Color.dynamic("#e7e5de", "#2a2e38")
    static let track = Color.dynamic("#eceae3", "#272b35")
    static let ink2 = Color.dynamic("#565b69", "#a9aebb")
    static let ink3 = Color.dynamic("#8a8f9c", "#7a8090")
}

/// What kind of thing something is, shown as a colour. Same names as the web.
enum Tone: String, CaseIterable, Hashable {
    case accent, teal, blue, amber, rose, green, neutral

    /// The colours a class can have, in the order the web gives them out.
    static let courseTones: [Tone] = [.teal, .blue, .amber, .rose, .green, .accent]

    init(_ raw: String?, fallback: Tone) { self = raw.flatMap(Tone.init(rawValue:)) ?? fallback }
}

/// The accent colour and everything worked out from it. Read it with `@Environment(\.palette)`.
struct Palette: Equatable {
    var accent: Color
    var accentSoft: Color
    var accentLine: Color
    var onAccent: Color
    var heroFrom: Color
    var heroTo: Color
    var key: String

    static let mono = Palette.named("mono", custom: nil)

    static let choices: [(key: String, label: String, swatch: String)] = [
        ("mono", "Black and white", "#14161c"), ("violet", "Violet", "#5b4bf5"), ("blue", "Blue", "#2470d8"),
        ("teal", "Teal", "#0b8f80"), ("green", "Green", "#25874a"), ("amber", "Amber", "#b8730a"),
        ("orange", "Orange", "#e2620f"), ("rose", "Rose", "#d13a60"), ("pink", "Pink", "#d03c9b")
    ]

    /// `key` is the web's `prefs.accent`; `custom` its `prefs.customAccent` hex.
    static func named(_ key: String, custom: String?) -> Palette {
        func make(_ a: (String, String), _ soft: (String, String), _ line: (String, String), _ on: (String, String), _ from: (String, String), _ to: (String, String)) -> Palette {
            Palette(accent: .dynamic(a.0, a.1), accentSoft: .dynamic(soft.0, soft.1), accentLine: .dynamic(line.0, line.1),
                    onAccent: .dynamic(on.0, on.1), heroFrom: .dynamic(from.0, from.1), heroTo: .dynamic(to.0, to.1), key: key)
        }
        switch key {
        case "violet": return make(("#5b4bf5", "#8f7cff"), ("#eceaff", "#26224a"), ("#ddd8ff", "#3a3470"), ("#ffffff", "#ffffff"), ("#4b3be8", "#4b3be8"), ("#a268f5", "#8a5cf6"))
        case "teal": return make(("#0b8f80", "#3fc7b6"), ("#ddf5f1", "#123330"), ("#b9e8e1", "#1d4d48"), ("#ffffff", "#06211e"), ("#087567", "#087567"), ("#2bb6a3", "#2bb6a3"))
        case "blue": return make(("#2470d8", "#6aa5f5"), ("#e0edfd", "#152a45"), ("#bcd6fa", "#214068"), ("#ffffff", "#07182c"), ("#1b5cb8", "#1b5cb8"), ("#4f9bf5", "#4f9bf5"))
        case "green": return make(("#25874a", "#5dd48a"), ("#e0f4e7", "#13321f"), ("#bfe6cc", "#1f4d31"), ("#ffffff", "#062012"), ("#1d6e3c", "#1d6e3c"), ("#4cb875", "#4cb875"))
        case "amber": return make(("#b8730a", "#f0b146"), ("#fcefd3", "#3a2c10"), ("#f3dba6", "#57431a"), ("#ffffff", "#241803"), ("#975e05", "#975e05"), ("#dc9a2c", "#dc9a2c"))
        case "orange": return make(("#e2620f", "#ff9a52"), ("#fdeadb", "#3d2312"), ("#f8cba8", "#5c351b"), ("#ffffff", "#2a1405"), ("#c2520a", "#c2520a"), ("#f59a4c", "#f59a4c"))
        case "rose": return make(("#d13a60", "#ff7a9a"), ("#fce3ea", "#40161f"), ("#f6c2cf", "#5e2330"), ("#ffffff", "#2b0810"), ("#b52c50", "#b52c50"), ("#f0708f", "#f0708f"))
        case "pink": return make(("#d03c9b", "#f584cd"), ("#fbe3f2", "#3d1530"), ("#f3c0e1", "#5c2148"), ("#ffffff", "#2b0820"), ("#b02f82", "#b02f82"), ("#ec7fc4", "#ec7fc4"))
        case "custom":
            let base = UIColor(hex: custom ?? "#5b4bf5")
            let lightSurface = UIColor(hex: "#ffffff"), darkSurface = UIColor(hex: "#181b22")
            let on = base.isLight ? UIColor(hex: "#14161c") : .white
            return Palette(accent: Color(base),
                           accentSoft: .dynamic(lightSurface.mixed(with: base, 0.14), darkSurface.mixed(with: base, 0.22)),
                           accentLine: .dynamic(lightSurface.mixed(with: base, 0.32), darkSurface.mixed(with: base, 0.4)),
                           onAccent: Color(on),
                           heroFrom: Color(base.mixed(with: .black, 0.15)), heroTo: Color(base.mixed(with: .white, 0.3)), key: key)
        default:
            return make(("#14161c", "#f2f3f5"), ("#ebeae4", "#272b35"), ("#d6d4cc", "#3a3f4b"), ("#ffffff", "#0f1116"), ("#14161c", "#2a2e38"), ("#4a4d57", "#4a4f5c"))
        }
    }

    /// Switch colour: the accent, except black-and-white uses grey in dark mode so the knob stays visible.
    var toggle: Color { key == "mono" ? .switchOn : accent }

    func color(_ tone: Tone) -> Color {
        switch tone {
        case .accent: accent
        case .teal: .dynamic("#0b8f80", "#3fc7b6")
        case .blue: .dynamic("#2470d8", "#6aa5f5")
        case .amber: .dynamic("#b8730a", "#f0b146")
        case .rose: .dynamic("#d13a60", "#ff7a9a")
        case .green: .dynamic("#25874a", "#5dd48a")
        case .neutral: .ink2
        }
    }

    func soft(_ tone: Tone) -> Color {
        switch tone {
        case .accent: accentSoft
        case .teal: .dynamic("#ddf5f1", "#123330")
        case .blue: .dynamic("#e0edfd", "#152a45")
        case .amber: .dynamic("#fcefd3", "#3a2c10")
        case .rose: .dynamic("#fce3ea", "#40161f")
        case .green: .dynamic("#e0f4e7", "#13321f")
        case .neutral: .track
        }
    }

    /// An iPhone calendar event keeps the colour it has in Apple Calendar.
    func color(_ entry: AgendaEntry) -> Color { entry.phoneEvent.map { .dynamic($0.color, $0.color) } ?? color(entry.tone) }
    func soft(_ entry: AgendaEntry) -> Color { entry.phoneEvent == nil ? soft(entry.tone) : color(entry).opacity(0.14) }

    /// Text on a solid tone.
    func on(_ tone: Tone) -> Color { tone == .accent ? onAccent : .white }

    var hero: LinearGradient {
        LinearGradient(colors: [heroFrom, heroTo], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The look-and-feel settings that change spacing (web `prefs.density`).
struct Density: Equatable {
    var compact: Bool
    var cardPadding: CGFloat { compact ? 13 : 18 }
    var gap: CGFloat { compact ? 10 : 16 }
}

extension EnvironmentValues {
    @Entry var palette: Palette = .mono
    @Entry var density = Density(compact: false)
}

// MARK: - Building blocks (same parts as the web's components/ui.tsx)

/// A white card with the web's soft shadow. `ai` gives the tinted "from your assistant" look.
struct DBCard<Content: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.density) private var density
    var ai = false
    var padding: CGFloat?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding ?? density.cardPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(ai ? AnyShapeStyle(LinearGradient(colors: [palette.accentSoft.opacity(0.75), Color.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
                             : AnyShapeStyle(Color.surface))
                    .shadow(color: .black.opacity(0.05), radius: 12, y: 6)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(ai ? palette.accentLine : Color.line, lineWidth: 1)
            }
    }
}

/// Card title with an optional action on the right.
struct CardHeader<Action: View>: View {
    let title: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .center) {
            Text(title).font(.headline)
            Spacer(minLength: 8)
            action
        }
        .padding(.bottom, 10)
    }
}

extension CardHeader where Action == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

/// Small uppercase label, like "FOCUS TODAY".
struct SmallLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .tracking(0.8)
            .foregroundStyle(Color.ink3)
    }
}

/// A rounded pill in a tone.
struct Chip: View {
    @Environment(\.palette) private var palette
    let text: String
    var tone: Tone = .neutral
    var icon: String?

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
            Text(text).lineLimit(1)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(tone == .neutral ? Color.ink2 : palette.color(tone))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(palette.soft(tone), in: .capsule)
        .fixedSize()
    }
}

/// A rounded square holding an icon, in a tone.
struct IconTile: View {
    @Environment(\.palette) private var palette
    let systemName: String
    var tone: Tone = .accent
    var solid = false
    var size: CGFloat = 42

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(solid ? palette.on(tone) : (tone == .neutral ? Color.ink2 : palette.color(tone)))
            .frame(width: size, height: size)
            .background(solid ? palette.color(tone) : palette.soft(tone), in: .rect(cornerRadius: size * 0.3, style: .continuous))
    }
}

/// The bar beside an entry: solid for DayBoard's own things, dashed for iPhone calendar events.
struct EntryStripe: View {
    @Environment(\.palette) private var palette
    let entry: AgendaEntry
    var faded = false

    var body: some View {
        if entry.phoneEvent != nil {
            VStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { _ in Capsule().fill(palette.color(entry).opacity(faded ? 0.45 : 1)) }
            }
            .frame(width: 4)
        } else {
            Stripe(tone: faded ? .neutral : entry.tone)
        }
    }
}

/// Marks things that came from a calendar on this iPhone.
struct PhoneBadge: View {
    var body: some View {
        Image(systemName: "calendar")
            .font(.caption.weight(.semibold)).foregroundStyle(Color.ink2)
            .accessibilityLabel("From your iPhone calendar")
    }
}

/// "Overlaps Study group by 30 min".
struct ClashLabel: View {
    @Environment(\.palette) private var palette
    let text: String
    var body: some View {
        // Not a Label: a List would give its icon a wide column of its own.
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption.weight(.semibold)).foregroundStyle(palette.color(.amber))
    }
}

/// The thin coloured bar at the side of an agenda row.
struct Stripe: View {
    @Environment(\.palette) private var palette
    let tone: Tone
    var body: some View {
        Capsule().fill(palette.color(tone)).frame(width: 4)
    }
}

struct ToneProgress: View {
    @Environment(\.palette) private var palette
    let value: Double
    var tone: Tone = .accent
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.track)
                Capsule().fill(palette.color(tone))
                    .frame(width: max(height, proxy.size.width * min(max(value, 0), 1)))
                    .opacity(value > 0 ? 1 : 0)
            }
        }
        .frame(height: height)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: value)
    }
}

struct Ring<Label: View>: View {
    @Environment(\.palette) private var palette
    let value: Double
    var tone: Tone = .accent
    var size: CGFloat = 60
    var stroke: CGFloat = 8
    var color: Color?
    var trackColor: Color?
    @ViewBuilder var label: Label

    var body: some View {
        ZStack {
            Circle().stroke(trackColor ?? Color.track, lineWidth: stroke)
            Circle().trim(from: 0, to: min(max(value, 0), 1))
                .stroke(color ?? palette.color(tone), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            label
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: value)
    }
}

/// A round checkbox that fills with the accent when done.
struct CheckCircle: View {
    @Environment(\.palette) private var palette
    let done: Bool
    var tone: Tone = .accent
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .strokeBorder(done ? Color.clear : Color.ink3.opacity(0.55), lineWidth: 2)
                .background(done ? palette.color(tone) : .clear, in: .rect(cornerRadius: size * 0.3, style: .continuous))
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundStyle(palette.on(tone))
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: done)
    }
}

/// A row of choices in a grey track with a white pill on the selected one (the web's Segmented).
struct Segmented<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button {
                    Haptics.select()
                    withAnimation(.snappy(duration: 0.25)) { selection = option.value }
                } label: {
                    Text(option.label)
                        .font(.subheadline.weight(isOn ? .semibold : .medium))
                        .foregroundStyle(isOn ? Color.primary : Color.ink2)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if isOn {
                                Capsule().fill(Color.surface)
                                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.track, in: .capsule)
    }
}

/// Solid accent button (web `variant="primary"`).
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((small ? Font.subheadline : .body).weight(.semibold))
            .foregroundStyle(palette.onAccent)
            .padding(.horizontal, small ? 14 : 18)
            .frame(minHeight: small ? 36 : 46)
            .background(palette.accent, in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Outlined button on a card (web `variant="secondary"`).
struct SoftButtonStyle: ButtonStyle {
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((small ? Font.subheadline : .body).weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, small ? 14 : 18)
            .frame(minHeight: small ? 36 : 46)
            .background(Color.surface, in: .capsule)
            .overlay(Capsule().strokeBorder(Color.line))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The page background the person picked in Appearance (web `prefs.backdrop`).
struct Backdrop: View {
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    let style: String
    var wallpaper: UIImage?

    var body: some View {
        ZStack {
            Color.page
            switch style {
            case "dots":
                Canvas { context, size in
                    let dot = Path(ellipseIn: CGRect(x: 0, y: 0, width: 2.2, height: 2.2))
                    var y: CGFloat = 10
                    while y < size.height {
                        var x: CGFloat = 10
                        while x < size.width {
                            context.fill(dot.offsetBy(dx: x, dy: y), with: .color(.primary.opacity(0.13)))
                            x += 22
                        }
                        y += 22
                    }
                }
            case "grid":
                Canvas { context, size in
                    var path = Path()
                    stride(from: 0, through: size.width, by: 28).forEach { path.move(to: CGPoint(x: $0, y: 0)); path.addLine(to: CGPoint(x: $0, y: size.height)) }
                    stride(from: 0, through: size.height, by: 28).forEach { path.move(to: CGPoint(x: 0, y: $0)); path.addLine(to: CGPoint(x: size.width, y: $0)) }
                    context.stroke(path, with: .color(.primary.opacity(0.06)), lineWidth: 1)
                }
            case "aurora":
                glow(palette.accent, 0.22, .topLeading)
                glow(palette.color(.teal), 0.18, .topTrailing)
                glow(palette.color(.rose), 0.12, .bottom)
            case "sunset":
                glow(Color(UIColor(hex: "#ff9a52")), 0.26, .topLeading)
                glow(Color(UIColor(hex: "#e0476b")), 0.2, .bottomTrailing)
            case "ocean":
                glow(Color(UIColor(hex: "#2470d8")), 0.22, .topTrailing)
                glow(Color(UIColor(hex: "#2bc0c9")), 0.2, .bottomLeading)
            case "wallpaper":
                if let wallpaper {
                    Image(uiImage: wallpaper).resizable().scaledToFill()
                        .overlay(Color.page.opacity(0.78))
                }
            default:
                EmptyView()
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func glow(_ color: Color, _ strength: Double, _ anchor: UnitPoint) -> some View {
        RadialGradient(colors: [color.opacity(scheme == .dark ? strength * 1.3 : strength), .clear], center: anchor, startRadius: 0, endRadius: 420)
    }
}
