import SwiftUI

/// A small picture of the person's board, built from their answers: the cards they chose, the things they
/// added, in their colour and font. Shown while they set it up and again when it's ready.
struct BoardPreview: View {
    @Environment(\.palette) private var palette
    let answers: SetupAnswers

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let word = hour < 12 ? "Morning" : hour < 17 ? "Afternoon" : "Evening"
        return answers.firstName.isEmpty ? word : "\(word), \(answers.firstName)"
    }

    private var sections: [String: Bool] {
        answers.sections.isEmpty ? SetupAnswers.suggestedSections(for: answers.focus) : answers.sections
    }

    private func shows(_ kind: WidgetSlot.Kind) -> Bool { sections[kind.rawValue] == true }

    private var tiles: [(kind: WidgetSlot.Kind, title: String, value: String, icon: String, tone: Tone)] {
        let due = answers.plans.filter { !$0.isEvent }.count + answers.scanned.filter(\.isDeadline).count
        let all: [(kind: WidgetSlot.Kind, title: String, value: String, icon: String, tone: Tone)] = [
            (.comingUp, "Due soon", due == 0 ? "All clear" : "\(due) to do", "calendar.badge.clock", .amber),
            (.habits, "Habits", answers.habits.isEmpty ? "Add one" : "0 of \(answers.habits.count)", "flame.fill", .green),
            (.focus, "Focus", "25 min", "timer", .blue),
            (.brief, "Brief", "Each day", "sparkles", .teal),
            (.quote, "Motivation", "Each day", "quote.opening", .accent)
        ]
        return all.filter { shows($0.kind) }
    }

    var body: some View {
        // What belongs on a timeline: classes, events and tasks (habits have their own card).
        let plans = answers.things.filter { !$0.key.hasPrefix("habit-") }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.caption.weight(.medium)).foregroundStyle(Color.ink2)
                    Text(greeting).font(.title3.weight(.semibold)).lineLimit(1)
                }
                Spacer()
                Circle().fill(palette.accent).frame(width: 32, height: 32)
                    .overlay {
                        Text(answers.firstName.first.map { String($0).uppercased() } ?? "D")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(palette.onAccent)
                    }
            }

            if shows(.upNext) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Next").font(.caption2.weight(.semibold)).opacity(0.85)
                        Text(plans.first?.title ?? "Your first plan").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(plans.first?.detail ?? "").font(.caption).opacity(0.85).lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 13).padding(.vertical, 8)
                .background(palette.hero, in: .rect(cornerRadius: 14, style: .continuous))
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            if shows(.plan) { timeline(plans).transition(.scale(scale: 0.92).combined(with: .opacity)) }

            if !tiles.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(max(tiles.count, 2), 3)), spacing: 8) {
                    ForEach(tiles, id: \.kind) { tile in
                        miniTile(title: tile.title, value: tile.value, icon: tile.icon, tone: tile.tone)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(14)
        .background {
            ZStack {
                Color.page
                Backdrop(style: answers.backdrop)
            }
            .clipShape(.rect(cornerRadius: 24, style: .continuous))
        }
        .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.line) }
        .compositingGroup()   // one shadow for the card, not one for every tile in it
        .shadow(color: .black.opacity(0.1), radius: 18, y: 8)
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: answers)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of your board")
        .accessibilityValue(SetupSection.all.filter { shows($0.kind) }.map(\.title).joined(separator: ", "))
    }

    private func timeline(_ plans: [SetupThing]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if plans.isEmpty {
                row(color: palette.accent, title: "Your first plan", detail: "Shows up here")
            }
            ForEach(plans.prefix(2)) { row(color: $0.focus.color, title: $0.title, detail: $0.detail) }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.surface, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func row(color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(color).frame(width: 11, height: 11)
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer(minLength: 8)
            Text(detail).font(.caption).foregroundStyle(Color.ink2).lineLimit(1).layoutPriority(1)
        }
    }

    private func miniTile(title: String, value: String, icon: String, tone: Tone) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: icon).foregroundStyle(palette.color(tone))
                Text(title).foregroundStyle(Color.ink2)
            }
            .font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: .rect(cornerRadius: 12, style: .continuous))
    }
}
