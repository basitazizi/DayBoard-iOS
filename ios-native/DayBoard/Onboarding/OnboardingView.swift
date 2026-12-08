import SwiftUI

/// First-run walkthrough. Each page has a small live demo of the feature it describes,
/// so people learn how DayBoard works before they sign in.
struct OnboardingView: View {
    var onFinish: () -> Void

    @State private var page = 0
    private let pages = OnboardingPage.all

    var body: some View {
        ZStack {
            AmbientBackground()
            VStack(spacing: 0) {
                HStack {
                    LogoMark(size: 30)
                    Text("DayBoard").font(.headline)
                    Spacer()
                    if page < pages.count - 1 {
                        Button("Skip") { Haptics.tap(); onFinish() }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)

                TabView(selection: $page) {
                    ForEach(pages.indices, id: \.self) { index in
                        OnboardingPageView(page: pages[index], isActive: page == index)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: page) { Haptics.select() }

                PageDots(count: pages.count, current: page)
                    .padding(.bottom, 20)

                Button {
                    Haptics.tap()
                    if page < pages.count - 1 {
                        withAnimation(.smooth) { page += 1 }
                    } else {
                        onFinish()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(page == pages.count - 1 ? "Get started" : "Continue")
                            .contentTransition(.numericText())
                        Image(systemName: "arrow.right")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
                .animation(.smooth, value: page)
            }
        }
    }
}

private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? Color.brand : Color.secondary.opacity(0.3))
                    .frame(width: index == current ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: current)
        .accessibilityElement()
        .accessibilityLabel("Page \(current + 1) of \(count)")
    }
}

struct OnboardingPage {
    let title: String
    let body: String
    let demo: Demo

    enum Demo { case week, type, next, remind }

    static let all = [
        OnboardingPage(title: "Your week,\nfinally in order.",
                       body: "Classes, tasks, exams and habits in one calm place that tells you what to do next.",
                       demo: .week),
        OnboardingPage(title: "Just type it.\nDayBoard files it.",
                       body: "Write it the way you'd say it. Dates, times and classes are worked out for you, and study time is planned automatically.",
                       demo: .type),
        OnboardingPage(title: "Always know\nwhat's next.",
                       body: "Open the app and see what's up next, what's due and where your free time is.",
                       demo: .next),
        OnboardingPage(title: "Never miss\na thing.",
                       body: "Reminders before things start, a focus timer when it's time to work, and streaks that keep you going.",
                       demo: .remind)
    ]
}

private struct OnboardingPageView: View {
    let page: OnboardingPage
    let isActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 12)
            Group {
                switch page.demo {
                case .week: WeekDemo(isActive: isActive)
                case .type: TypeDemo(isActive: isActive)
                case .next: NextDemo(isActive: isActive)
                case .remind: RemindDemo(isActive: isActive)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 340)
            Spacer(minLength: 12)
            Text(page.title)
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.6)
                .fixedSize(horizontal: false, vertical: true)
            Text(page.body)
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.top, 10)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 20)
        }
        .padding(.horizontal, 24)
    }
}

// MARK: - Live demos

/// A day's agenda filling in, with a "now" line moving down it.
private struct WeekDemo: View {
    let isActive: Bool
    @State private var shown = 0
    @State private var now: CGFloat = 0

    private let rows: [(String, String, Color)] = [
        ("9:00", "Chemistry lecture", .kindClass),
        ("11:30", "Finish lab report", .kindTask),
        ("2:00", "Study · Bio midterm", .kindStudy),
        ("6:00", "Gym", .kindHabit)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Today").font(.title3.bold())
                Spacer()
                Text("4 things").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                if index == 1 {
                    // "Now" marker between the past event and the next one, pulsing gently.
                    HStack(spacing: 6) {
                        Text("NOW").font(.caption2.weight(.bold)).foregroundStyle(.primary)
                        Circle().fill(.primary).frame(width: 7, height: 7).scaleEffect(1 + now * 0.4)
                        Rectangle().fill(.primary.opacity(0.5)).frame(height: 1.5)
                    }
                    .opacity(shown == rows.count ? 1 : 0)
                }
                HStack(spacing: 12) {
                    Text(row.0).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
                    RoundedRectangle(cornerRadius: 2).fill(row.2).frame(width: 4, height: 34)
                    VStack(alignment: .leading, spacing: 2) {
                        if index == 1 && shown == rows.count {
                            Text("UP NEXT").font(.caption2.weight(.bold)).foregroundStyle(Color.brand)
                        }
                        Text(row.1).font(.body.weight(.medium))
                            .strikethrough(index == 0, color: .secondary)
                            .foregroundStyle(index == 0 ? .secondary : .primary)
                    }
                    Spacer()
                    if index == 0 { Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary) }
                }
                .padding(10)
                .background(.background.secondary, in: .rect(cornerRadius: 14))
                .overlay {
                    if index == 1 && shown == rows.count {
                        RoundedRectangle(cornerRadius: 14).strokeBorder(Color.brand.opacity(0.5), lineWidth: 1.5)
                    }
                }
                .opacity(index < shown ? 1 : 0)
                .offset(y: index < shown ? 0 : 14)
            }
        }
        .padding(18)
        .glassEffect(.regular, in: .rect(cornerRadius: 26))
        .task(id: isActive) {
            guard isActive else { shown = 0; now = 0; return }
            for index in 1...rows.count {
                try? await Task.sleep(for: .milliseconds(170))
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { shown = index }
            }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { now = 1 }
        }
    }
}

/// Text being typed, then turned into a filed item with its date, time and class.
private struct TypeDemo: View {
    let isActive: Bool
    private let sentence = "Bio midterm Friday 10am"
    @State private var typed = 0
    @State private var parsed = false

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Color.brand)
                Text(String(sentence.prefix(typed)) + (parsed ? "" : "|"))
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .glassEffect(.regular, in: .capsule)

            Image(systemName: "arrow.down")
                .font(.headline)
                .foregroundStyle(.secondary)
                .opacity(parsed ? 1 : 0)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "graduationcap.fill").foregroundStyle(Color.kindExam)
                    Text("Bio midterm").font(.headline)
                    Spacer()
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.primary)
                }
                HStack(spacing: 8) {
                    OnboardChip(text: "Exam", icon: "doc.text", tint: .kindExam)
                    OnboardChip(text: "Fri 10:00", icon: "calendar", tint: .kindEvent)
                    OnboardChip(text: "Biology", icon: "book", tint: .kindClass)
                }
                Label("3 study sessions planned before it", systemImage: "sparkles")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .scaleEffect(parsed ? 1 : 0.9)
            .opacity(parsed ? 1 : 0)
        }
        .task(id: isActive) {
            guard isActive else { typed = 0; parsed = false; return }
            try? await Task.sleep(for: .milliseconds(300))
            for index in 1...sentence.count {
                try? await Task.sleep(for: .milliseconds(55))
                typed = index
            }
            try? await Task.sleep(for: .milliseconds(250))
            Haptics.success()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.72)) { parsed = true }
        }
    }
}

/// An "Up next" card with a countdown ring filling up.
private struct NextDemo: View {
    let isActive: Bool
    @State private var ring: CGFloat = 0
    @State private var minutes = 45

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Circle().stroke(Color.brand.opacity(0.18), lineWidth: 8)
                    Circle().trim(from: 0, to: ring)
                        .stroke(Color.brand, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(minutes)").font(.title2.bold().monospacedDigit()).contentTransition(.numericText(countsDown: true))
                        Text("min").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("UP NEXT").font(.caption.weight(.semibold)).foregroundStyle(Color.brand)
                    Text("Chemistry lecture").font(.title3.bold())
                    Label("Room 204 · 9:00", systemImage: "mappin.and.ellipse").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(18)
            .glassEffect(.regular, in: .rect(cornerRadius: 26))

            HStack(spacing: 12) {
                MiniStat(value: "2", label: "Due today", icon: "checklist", tint: .kindTask)
                MiniStat(value: "1h 30m", label: "Free time", icon: "cup.and.saucer", tint: .kindHabit)
            }
        }
        .task(id: isActive) {
            guard isActive else { ring = 0; minutes = 45; return }
            withAnimation(.easeOut(duration: 1.4)) { ring = 0.72 }
            for value in stride(from: 44, through: 12, by: -4) {
                try? await Task.sleep(for: .milliseconds(170))
                withAnimation { minutes = value }
            }
        }
    }
}

/// A reminder banner dropping in, and a streak counting up.
private struct RemindDemo: View {
    let isActive: Bool
    @State private var banner = false
    @State private var streak = 4

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                LogoMark(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("DayBoard").font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("now").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Bio midterm starts in 30 min · Room 110").font(.subheadline)
                }
            }
            .padding(14)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .offset(y: banner ? 0 : -60)
            .opacity(banner ? 1 : 0)

            HStack(spacing: 14) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.primary)
                    .symbolEffect(.bounce, value: streak)
                VStack(alignment: .leading) {
                    Text("\(streak)-day streak")
                        .font(.title2.bold())
                        .contentTransition(.numericText())
                    Text("Morning study").font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(18)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))

            HStack(spacing: 12) {
                MiniStat(value: "25:00", label: "Focus timer", icon: "timer", tint: .kindStudy)
                MiniStat(value: "6/7", label: "This week", icon: "checkmark.seal", tint: .kindHabit)
            }
        }
        .task(id: isActive) {
            guard isActive else { banner = false; streak = 4; return }
            try? await Task.sleep(for: .milliseconds(250))
            Haptics.tap()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { banner = true }
            for value in 5...7 {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.spring) { streak = value }
            }
        }
    }
}

struct OnboardChip: View {
    let text: String
    let icon: String
    let tint: Color

    var body: some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foregroundStyle(tint)
            .background(Color(.tertiarySystemFill), in: .capsule)
    }
}

private struct MiniStat: View {
    let value: String
    let label: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.headline).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.headline.monospacedDigit())
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }
}

#Preview {
    OnboardingView {}
}
