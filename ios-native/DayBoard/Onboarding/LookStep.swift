import SwiftUI

// MARK: - Look

struct LookStep: View {
    @Environment(\.palette) private var palette
    @Binding var answers: SetupAnswers
    @Binding var appearance: Appearance

    private let backdrops: [(key: String, label: String)] = [
        ("plain", "Plain"), ("dots", "Dots"), ("grid", "Grid"), ("aurora", "Aurora"), ("sunset", "Sunset"), ("ocean", "Ocean")
    ]
    private let fonts: [(key: String, label: String, design: Font.Design)] = [
        ("modern", "Modern", .default), ("friendly", "Friendly", .rounded), ("classic", "Classic", .serif), ("mono", "Mono", .monospaced)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Theme").font(.headline).padding(.bottom, 10)
            Picker("Theme", selection: $appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .sensoryFeedback(.selection, trigger: appearance)

            sectionTitle("Colour")
            Text("Black and white until you pick one.")
                .font(.footnote).foregroundStyle(Color.ink2).padding(.top, -6).padding(.bottom, 10)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(Palette.choices, id: \.key) { choice in
                        let on = answers.accent == choice.key
                        Button {
                            Haptics.select()
                            withAnimation(.smooth) { answers.accent = choice.key }
                        } label: {
                            swatch(choice.key)
                                .frame(width: 44, height: 44)
                                .padding(4)
                                .overlay { Circle().strokeBorder(on ? Color.primary : .clear, lineWidth: 2.5) }
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(choice.label)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            // Runs to the screen's edges instead of being cut off at the margin.
            .contentMargins(.horizontal, 24, for: .scrollContent)
            .padding(.horizontal, -24)

            sectionTitle("Background")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(backdrops, id: \.key) { item in
                    let on = answers.backdrop == item.key
                    Button {
                        Haptics.select()
                        answers.backdrop = item.key
                    } label: {
                        VStack(spacing: 6) {
                            Backdrop(style: item.key)
                                .frame(height: 58)
                                .clipShape(.rect(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(on ? palette.accent : Color.line, lineWidth: on ? 2.5 : 1)
                                }
                            Text(item.label).font(.caption.weight(.semibold)).foregroundStyle(on ? Color.primary : Color.ink2)
                        }
                        // The picture itself doesn't take touches, so the whole tile has to.
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }

            sectionTitle("Font")
            HStack(spacing: 10) {
                ForEach(fonts, id: \.key) { item in
                    let on = answers.font == item.key
                    Button {
                        Haptics.select()
                        answers.font = item.key
                    } label: {
                        VStack(spacing: 4) {
                            Text("Aa").font(.system(size: 24, weight: .semibold, design: item.design))
                            Text(item.label).font(.system(.caption, design: item.design).weight(.medium)).foregroundStyle(Color.ink2)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .foregroundStyle(.primary)
                        .glassEffect(on ? .regular.tint(palette.accentSoft).interactive() : .regular.interactive(), in: .rect(cornerRadius: 18))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(on ? palette.accent : .clear, lineWidth: 2)
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel(item.label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.headline).padding(.top, 26).padding(.bottom, 10)
    }

    @ViewBuilder private func swatch(_ key: String) -> some View {
        if key == "mono" {
            Circle().fill(AngularGradient(colors: [.black, .white, .gray, .black], center: .center))
                .overlay { Circle().strokeBorder(Color.line) }
        } else {
            Circle().fill(Palette.named(key, custom: nil).accent)
        }
    }
}
