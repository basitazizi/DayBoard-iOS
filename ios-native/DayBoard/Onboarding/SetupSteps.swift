import SwiftUI

// MARK: - Page frame

struct SetupHeading: View {
    let title: String
    var detail: String?
    var centered = false

    var body: some View {
        VStack(alignment: centered ? .center : .leading, spacing: 5) {
            Text(title)
                .font(.title2.weight(.semibold))
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.subheadline).foregroundStyle(Color.ink2)
                    .contentTransition(.opacity)
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

/// The main button of a step, in Liquid Glass.
struct SetupButton: View {
    @Environment(\.palette) private var palette
    let title: String
    var quiet = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .contentTransition(.opacity)
                .foregroundStyle(quiet ? Color.primary : palette.onAccent)
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(quiet ? .regular.interactive() : .regular.tint(palette.accent).interactive(), in: .capsule)
        .animation(.smooth(duration: 0.3), value: quiet)
    }
}

/// A step's answers, scrolling when they don't fit, over its button.
struct SetupPage<Content: View>: View {
    let button: String
    let action: () -> Void
    /// A quieter way on, such as "Maybe later".
    var later: (title: String, action: () -> Void)?
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            content
                .padding(.horizontal, 24)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 4) {
                SetupButton(title: button, action: action)
                if let later {
                    Button(later.title, action: later.action)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink2)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, later == nil ? 12 : 2)
            .background { SetupBarFade() }
        }
    }
}

/// Fades the page out behind the bottom buttons, so scrolled text never shows under them.
struct SetupBarFade: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Color.page.opacity(0), location: 0), .init(color: .page, location: 0.45)],
                       startPoint: .top, endPoint: .bottom)
            .padding(.top, -14)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
    }
}

// MARK: - Welcome

struct WelcomePage: View {
    /// Which moment of the sample day is on: 0–3, or 4 for the finished logo.
    let caption: Int
    let onStart: () -> Void
    let onSignIn: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private let day: [(title: String, hour: Int, minute: Int)] = [
        ("Morning run", 7, 0), ("Biology", 9, 30), ("Library shift", 13, 0), ("Portfolio site", 17, 30)
    ]

    var body: some View {
        if typeSize.isAccessibilitySize {
            // Very large text: the words scroll and the buttons stay in reach.
            ScrollView {
                words.padding(.horizontal, 24).padding(.vertical, 20).frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                buttons.padding(.top, 8).background { SetupBarFade() }
            }
        } else {
            VStack(spacing: 0) {
                moment
                Spacer(minLength: 16)
                words.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 24)
                buttons.padding(.top, 26)
            }
        }
    }

    private var moment: some View {
        ZStack {
            if caption == 4 {
                Text("DayBoard").font(.title3.weight(.semibold)).transition(.blurReplace)
            } else if day.indices.contains(caption) {
                VStack(spacing: 2) {
                    Text(day[caption].title).font(.title3.weight(.semibold))
                    Text(DayKey.timeLabel(day[caption].hour * 60 + day[caption].minute))
                        .font(.subheadline).monospacedDigit().foregroundStyle(Color.ink2)
                }
                .id(caption)
                .transition(.blurReplace)
            }
        }
        .frame(minHeight: 52)
        .padding(.top, 26)
        .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(spacing: 7) {
            Text("The shape of your day.")
                .font(.title.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Classes, tasks and habits, together.")
                .font(.body).foregroundStyle(Color.ink2)
        }
        .multilineTextAlignment(.center)
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            SetupButton(title: "Get started", action: onStart)
            Button(action: onSignIn) {
                Text("Sign in")
                    .font(.body.weight(.medium)).foregroundStyle(Color.ink2)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(.rect)
            }
            .accessibilityHint("If you already have an account")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 4)
    }
}

// MARK: - About you

struct AboutStep: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var name: String
    let focus: Set<String>
    /// The category, and where its button is on screen.
    let onPick: (SetupFocus, CGRect) -> Void
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            TextField("First name", text: $name, prompt: Text("First name").foregroundStyle(Color.ink2))
                .font(.title3.weight(.medium))
                .multilineTextAlignment(.center)
                .textContentType(.givenName)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($nameFocused)
                .padding(.horizontal, 20)
                .frame(maxWidth: 300, minHeight: 52)
                .contentShape(.capsule)
                .onTapGesture { nameFocused = true }
                .glassEffect(.regular.interactive(), in: .capsule)

            SetupHeading(title: "What fills your days?", detail: "Pick as many as you like.", centered: true)
                .padding(.top, 44)

            GlassEffectContainer(spacing: 8) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 18) {
                    ForEach(SetupFocus.allCases, id: \.self) { item in
                        FocusButton(item: item, on: focus.contains(item.rawValue)) { onPick(item, $0) }
                    }
                }
            }
            .padding(.top, 26)
        }
    }
}

private struct FocusButton: View {
    let item: SetupFocus
    let on: Bool
    let action: (CGRect) -> Void
    @State private var frame: CGRect = .zero

    var body: some View {
        Button { action(frame) } label: {
            VStack(spacing: 9) {
                Image(systemName: item.symbol)
                    .font(.system(size: 24, weight: .medium))
                    .symbolEffect(.bounce, value: on)
                    .foregroundStyle(on ? item.onColor : item.color)
                    .frame(width: 66, height: 66)
                    .glassEffect(on ? .regular.tint(item.color).interactive() : .regular.interactive(), in: .circle)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("setup")) } action: { frame = $0 }
                Text(item.title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(on ? Color.primary : Color.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - The first three things

/// One tap for a habit or task, a short form for a class, a picture for a whole schedule, or just typing it.
struct ThingsStep: View {
    @Environment(\.palette) private var palette
    @Binding var answers: SetupAnswers
    /// Keys in the order they were added.
    let order: [String]
    /// Called just before something is added: its key, colour, symbol, and where it came from.
    let onAdd: (String, SetupFocus, String, CGRect) -> Void
    let onContinue: () -> Void

    @State private var editing: SetupCourse?
    @State private var scanning = false
    @State private var typed = ""
    @State private var fieldFrame: CGRect = .zero
    @FocusState private var typing: Bool

    private enum Idea: Hashable {
        case course, scan, habit(String), task(String)
    }

    private var focus: Set<SetupFocus> {
        let chosen = Set(answers.focus.compactMap(SetupFocus.init))
        return chosen.isEmpty ? Set(SetupFocus.allCases) : chosen
    }

    /// Only what suits their days. Every ready-made habit is still offered on the next step.
    private var ideas: [Idea] {
        var list: [Idea] = []
        if focus.contains(.school) { list.append(.course) }
        if focus.contains(.school) || focus.contains(.work) { list.append(.scan) }
        if focus.contains(.habits) { list += [.habit("Drink water"), .habit("Exercise")] }
        if focus.contains(.work) { list += [.task("Plan my week"), .task("Clear my inbox")] }
        if focus.contains(.projects) { list += [.task("1 hour on my project"), .task("Pick a next step")] }
        if focus.contains(.school) { list.append(.habit("Study 1 hour")) }
        if focus.contains(.habits), focus.count < 3 { list += [.habit("Sleep by 11"), .habit("Read 20 minutes"), .habit("Meditate")] }
        return Array(list.prefix(7))
    }

    private var things: [SetupThing] {
        answers.things.sorted { (order.firstIndex(of: $0.key) ?? .max) < (order.firstIndex(of: $1.key) ?? .max) }
    }

    private var typedPlan: SetupPlan? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let read = QuickParse.parse(text, courses: [])
        let title = read.title.isEmpty ? text : read.title
        return SetupPlan(title: String((title.prefix(1).uppercased() + title.dropFirst()).prefix(200)), date: read.date, hasTime: read.hasTime,
                         minutes: read.minutes ?? 60, isEvent: read.looksLikeEvent)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                SetupHeading(title: SetupOrder.headline(count: things.count), detail: things.isEmpty ? "One tap is enough." : "Add more, or carry on.", centered: true)

                GlassEffectContainer(spacing: 6) {
                    CenteredFlow(spacing: 9) {
                        ForEach(ideas, id: \.self) { chip($0) }
                    }
                }

                if !things.isEmpty { addedList }

                if answers.focus.contains("school") {
                    Text("Use Canvas? You can import your classes and due dates after you sign in.")
                        .font(.footnote).foregroundStyle(Color.ink2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: things)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
        .sheet(item: $editing) { course in
            CourseEditor(course: course, isNew: !answers.courses.contains { $0.id == course.id }) { saved in
                if let saved {
                    if let index = answers.courses.firstIndex(where: { $0.id == saved.id }) { answers.courses[index] = saved }
                    else { Haptics.success(); answers.courses.append(saved) }
                } else {
                    answers.courses.removeAll { $0.id == course.id }
                }
            }
            .presentationDetents([.large])
            .environment(\.palette, palette)
        }
        .sheet(isPresented: $scanning) {
            ScanFlowView(collect: { answers.add(scanned: $0) })
                // The tabs don't exist before sign-in, so the scanner gets a stand-in for its "See in calendar" step (never reached here).
                .environment(Router())
                .environment(\.palette, palette)
        }
    }

    // MARK: Ideas

    private func chip(_ idea: Idea) -> some View {
        switch idea {
        case .course:
            IdeaChip(title: answers.courses.isEmpty ? "A class" : "Another class", symbol: "graduationcap.fill", focus: .school, on: false) { _ in
                Haptics.tap()
                let tone = Tone.courseTones[answers.courses.count % Tone.courseTones.count]
                editing = SetupCourse(tone: tone == .accent ? "blue" : tone.rawValue)
            }
        case .scan:
            IdeaChip(title: "Scan a schedule", symbol: "text.viewfinder", focus: focus.contains(.school) ? .school : .work, on: false) { _ in
                Haptics.tap()
                scanning = true
            }
        case let .habit(name):
            IdeaChip(title: name, symbol: habitIdeas.first { $0.name == name }?.symbol ?? "flame.fill", focus: .habits, on: answers.habits.contains(name)) { frame in
                if answers.habits.contains(name) { answers.habits.remove(name); Haptics.select(); return }
                onAdd("habit-\(name)", .habits, habitIdeas.first { $0.name == name }?.symbol ?? "flame.fill", frame)
                answers.habits.insert(name)
            }
        case let .task(title):
            IdeaChip(title: title, symbol: "checkmark.circle", focus: SetupFocus.guess(title), on: answers.plans.contains { $0.title == title }) { frame in
                if answers.plans.contains(where: { $0.title == title }) { answers.plans.removeAll { $0.title == title }; Haptics.select(); return }
                add(SetupPlan(title: title, date: Calendar.current.startOfDay(for: .now)), from: frame)
            }
        }
    }

    private func add(_ plan: SetupPlan, from frame: CGRect) {
        onAdd("plan-\(plan.id)", .guess(plan.title), plan.isEvent ? "calendar" : "checkmark", frame)
        answers.plans.append(plan)
    }

    // MARK: Added

    private var addedList: some View {
        VStack(spacing: 0) {
            ForEach(Array(things.enumerated()), id: \.element.id) { index, thing in
                if index > 0 { Divider().overlay(Color.line).padding(.leading, 50) }
                let course = answers.courses.first { "course-\($0.id)" == thing.key }
                HStack(spacing: 12) {
                    Image(systemName: thing.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(thing.focus.onColor)
                        .frame(width: 28, height: 28)
                        .background(thing.focus.color, in: .rect(cornerRadius: 9, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(thing.title).font(.body.weight(.medium)).lineLimit(2)
                        Text(thing.detail).font(.footnote).foregroundStyle(Color.ink2).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if let course {
                        Button { editing = course } label: {
                            Image(systemName: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink2)
                                .frame(width: 40, height: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit \(thing.title)")
                    }
                    Button {
                        Haptics.select()
                        answers.remove(thing)
                    } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink2)
                            .frame(width: 40, height: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(thing.title)")
                }
                .padding(.leading, 12).padding(.trailing, 4).padding(.vertical, 5)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .background(Color.surface, in: .rect(cornerRadius: 20, style: .continuous))
    }

    // MARK: Typing

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let plan = typedPlan {
                HStack(spacing: 7) {
                    Text(plan.title).fontWeight(.semibold)
                    Text(plan.whenText()).foregroundStyle(Color.ink2).layoutPriority(1)
                }
                .font(.subheadline).lineLimit(1)
                .padding(.horizontal, 12)
                .transition(.blurReplace)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Will add \(plan.title), \(plan.whenText())")
            }
            HStack(spacing: 6) {
                TextField("Add anything", text: $typed, prompt: Text("Or type: gym Friday 6pm").foregroundStyle(Color.ink2))
                    .submitLabel(.done)
                    .focused($typing)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(typedPlan == nil ? Color.ink3 : palette.onAccent)
                        .frame(width: 36, height: 36)
                        .background(typedPlan == nil ? .clear : palette.accent, in: .circle)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(typedPlan == nil)
                .accessibilityLabel("Add")
            }
            .padding(.leading, 18).padding(.trailing, 4)
            .frame(minHeight: 52)
            .contentShape(.capsule)
            .onTapGesture { typing = true }
            .glassEffect(.regular.interactive(), in: .capsule)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("setup")) } action: { fieldFrame = $0 }

            // While typing, the field sits right on the keyboard.
            if !typing {
                SetupButton(title: things.isEmpty ? "Skip for now" : "Continue", quiet: things.isEmpty, action: onContinue)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .background { SetupBarFade() }
        .animation(.smooth(duration: 0.25), value: typedPlan == nil)
        .animation(.smooth(duration: 0.25), value: typing)
    }

    private func send() {
        guard let plan = typedPlan else { return }
        typed = ""
        add(plan, from: fieldFrame)
    }
}

private struct IdeaChip: View {
    let title: String
    let symbol: String
    let focus: SetupFocus
    let on: Bool
    let action: (CGRect) -> Void
    @State private var frame: CGRect = .zero

    var body: some View {
        Button { action(frame) } label: {
            HStack(spacing: 7) {
                Image(systemName: on ? "checkmark" : symbol)
                    .foregroundStyle(on ? focus.onColor : focus.color)
                    .contentTransition(.symbolEffect(.replace))
                Text(title).foregroundStyle(on ? focus.onColor : .primary)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(on ? .regular.tint(focus.color).interactive() : .regular.interactive(), in: .capsule)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("setup")) } action: { frame = $0 }
        .animation(.smooth(duration: 0.25), value: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Rows of chips, each row centred.
private struct CenteredFlow: Layout {
    var spacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(items: [(Int, CGSize)], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [(Int, CGSize)], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > width { size = subviews[index].sizeThatFits(.init(width: width, height: nil)) }
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].items.append((index, size))
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([(index, size)], size.width, size.height))
            }
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0,
                      height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.midX - row.width / 2
            for (index, size) in row.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .init(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}

// MARK: - What the board shows

struct BoardStep: View {
    @Environment(\.palette) private var palette
    @Binding var answers: SetupAnswers

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SetupHeading(title: "What should your board show first?",
                         detail: answers.focus.isEmpty ? "Turn off anything you don't need. You can change this later."
                                                       : "We picked these for you. Turn off anything you don't need.")

            VStack(spacing: 0) {
                ForEach(Array(SetupSection.all.enumerated()), id: \.element.id) { index, section in
                    if index > 0 { Divider().overlay(Color.line).padding(.leading, 58) }
                    Toggle(isOn: Binding {
                        answers.sections[section.id] ?? false
                    } set: { value in
                        Haptics.select()
                        answers.sections[section.id] = value
                    }) {
                        HStack(spacing: 12) {
                            IconTile(systemName: section.icon, tone: section.tone, size: 32)
                            Text(section.title).font(.body)
                        }
                    }
                    .tint(palette.toggle)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
            .padding(.top, 18)

            if answers.focus.contains("habits") || answers.sections[WidgetSlot.Kind.habits.rawValue] == true {
                Text("Start a few habits?")
                    .font(.headline)
                    .padding(.top, 28)
                GlassEffectContainer(spacing: 6) {
                    FlowRow(spacing: 8) {
                        ForEach(habitIdeas, id: \.name) { idea in
                            IdeaChip(title: idea.name, symbol: idea.symbol, focus: .habits, on: answers.habits.contains(idea.name)) { _ in
                                Haptics.select()
                                if answers.habits.contains(idea.name) { answers.habits.remove(idea.name) } else { answers.habits.insert(idea.name) }
                            }
                        }
                    }
                }
                .padding(.top, 12)
            }
        }
        .animation(.snappy, value: answers.habits)
    }
}
