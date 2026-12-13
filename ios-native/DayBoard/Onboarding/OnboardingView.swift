import SwiftUI

// First run: a few quick questions (name, what the day is about, classes, what goes on the board,
// and the look), then sign-in, then the board, already set up. The answers are kept on this phone
// until the person is signed in or chooses guest mode, and then saved to their board
// (see `DataStore.applyPendingSetup`).

// MARK: - Answers

/// What the person told us during setup.
struct SetupAnswers: Codable, Equatable {
    var name = ""
    var focus: Set<String> = []
    var courses: [SetupCourse] = []
    var habits: Set<String> = []
    /// Today card id (`WidgetSlot.Kind.rawValue`) → shown or not.
    var sections: [String: Bool] = [:]
    var accent = "mono"
    var backdrop = "plain"
    var font = "modern"

    private static let key = "pendingSetup"

    static func load() -> SetupAnswers? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SetupAnswers.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }

    var firstName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").first.map(String.init) ?? ""
    }

    /// The Today cards we suggest for what the day is about.
    static func suggestedSections(for focus: Set<String>) -> [String: Bool] {
        // The timeline already shows what's next, so the big "Now & next" card starts off.
        var on: Set<WidgetSlot.Kind> = [.plan]
        if focus.contains("school") || focus.contains("work") { on.insert(.comingUp) }
        if focus.contains("habits") { on.insert(.habits) }
        if focus.contains("school") || focus.contains("projects") { on.insert(.focus) }
        if focus.isEmpty { on.formUnion([.comingUp, .habits]) }
        return Dictionary(uniqueKeysWithValues: SetupSection.all.map { ($0.kind.rawValue, on.contains($0.kind)) })
    }
}

/// A class added during setup.
struct SetupCourse: Codable, Identifiable, Hashable {
    var id = UUID()
    var code = ""
    var name = ""
    /// 0 = Sunday … 6 = Saturday.
    var days: Set<Int> = [1, 3]
    /// Minutes after midnight.
    var start = 10 * 60
    var end = 11 * 60 + 15
    var tone = "teal"

    var daysText: String {
        // In English like the web writes them ("Mon, Wed"), whatever the phone's language.
        days.sorted().map { ClassEditor.dayNames[$0] }.joined(separator: ", ")
    }

    var timeText: String { "\(DayKey.timeLabel(start)) – \(DayKey.timeLabel(end))" }

    /// The row the web app writes for a class.
    var row: Backend.Row {
        [
            "code": .string(code.trimmingCharacters(in: .whitespaces)),
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "days": days.isEmpty ? .null : .string(daysText),
            "start_time": .string(TodayWidget.time(start)),
            "end_time": .string(TodayWidget.time(end)),
            "room": .null,
            "color": .string(tone)
        ]
    }
}

/// A card that can go on Today, as offered during setup.
struct SetupSection: Identifiable {
    let kind: WidgetSlot.Kind
    let title: String
    let icon: String
    let tone: Tone
    var id: String { kind.rawValue }

    static let all: [SetupSection] = [
        .init(kind: .plan, title: "Your day, as a timeline", icon: "list.bullet", tone: .accent),
        .init(kind: .upNext, title: "Big “Now & next” card", icon: "clock.fill", tone: .rose),
        .init(kind: .comingUp, title: "Due soon", icon: "calendar.badge.clock", tone: .amber),
        .init(kind: .habits, title: "Habits", icon: "flame.fill", tone: .green),
        .init(kind: .focus, title: "Focus timer", icon: "timer", tone: .blue),
        .init(kind: .brief, title: "Daily brief", icon: "sparkles", tone: .teal),
        .init(kind: .quote, title: "Daily motivation", icon: "quote.opening", tone: .accent)
    ]
}

/// Ready-made habits to pick during setup: name, icon key (as the web saves it), SF Symbol.
private let habitIdeas: [(name: String, icon: String, symbol: String)] = [
    ("Drink water", "droplet", "drop.fill"), ("Exercise", "dumbbell", "dumbbell.fill"),
    ("Read 20 minutes", "book", "book.fill"), ("Meditate", "leaf", "leaf.fill"),
    ("Sleep by 11", "target", "moon.fill"), ("Study 1 hour", "book", "graduationcap.fill")
]

// MARK: - Flow

struct OnboardingView: View {
    var onFinish: () -> Void

    enum Step: Int, Comparable {
        case welcome, about, classes, board, look
        static func < (a: Step, b: Step) -> Bool { a.rawValue < b.rawValue }
    }

    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var answers = SetupAnswers()
    @State private var step: Step = .welcome
    @State private var forward = true
    @State private var sectionsTouched = false

    /// The question steps, without classes when the day isn't about school.
    private var steps: [Step] {
        answers.focus.contains("school") ? [.about, .classes, .board, .look] : [.about, .board, .look]
    }

    private var palette: Palette { Palette.named(answers.accent, custom: nil) }

    var body: some View {
        ZStack {
            Backdrop(style: step == .look ? answers.backdrop : "plain")
                .animation(.smooth, value: answers.backdrop)
            VStack(spacing: 0) {
                if step != .welcome { topBar.transition(.opacity) }
                ZStack {
                    page
                        .id(step)
                        .transition(.asymmetric(
                            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .environment(\.palette, palette)
        .fontDesign(fontDesign)
        .tint(palette.accent)
        .animation(.spring(response: 0.5, dampingFraction: 0.88), value: step)
    }

    private var fontDesign: Font.Design {
        switch answers.font {
        case "friendly": .rounded
        case "classic": .serif
        case "mono": .monospaced
        default: .default
        }
    }

    @ViewBuilder private var page: some View {
        switch step {
        case .welcome:
            WelcomePage(answers: answers, onStart: { go(to: .about) }, onSignIn: finishWithoutSetup)
        case .about:
            QuestionPage(step: label(for: .about), title: "First, what should we call you?", button: "Continue", enabled: true, action: next) {
                AboutStep(answers: $answers)
            }
        case .classes:
            QuestionPage(step: label(for: .classes), title: answers.firstName.isEmpty ? "What are you taking this term?" : "Nice, \(answers.firstName). What are you taking this term?",
                         button: answers.courses.isEmpty ? "Skip for now" : "Continue", enabled: true, action: next) {
                ClassesStep(answers: $answers)
            }
        case .board:
            QuestionPage(step: label(for: .board), title: "What should your board show first?", button: "Continue", enabled: true, action: next) {
                BoardStep(answers: $answers)
            }
        case .look:
            QuestionPage(step: label(for: .look), title: "Make it yours", button: "Build my board", enabled: true, action: finish) {
                LookStep(answers: $answers, appearance: $appearance)
            }
        }
    }

    private func label(for step: Step) -> String {
        let index = (steps.firstIndex(of: step) ?? 0) + 1
        return "STEP \(index) OF \(steps.count)"
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button {
                Haptics.tap()
                back()
            } label: {
                Image(systemName: "chevron.left").font(.headline)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Back")

            HStack(spacing: 6) {
                ForEach(steps, id: \.self) { item in
                    Capsule()
                        .fill(item <= step ? palette.accent : Color.track)
                        .frame(height: 5)
                }
            }
            .animation(.smooth, value: step)
            .accessibilityElement()
            .accessibilityLabel(label(for: step).capitalized)

            Button("Skip") {
                Haptics.tap()
                finish()
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.ink2)
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    // MARK: Moving between steps

    private func next() {
        Haptics.tap()
        if step == .about, !sectionsTouched { answers.sections = SetupAnswers.suggestedSections(for: answers.focus) }
        if step == .board { sectionsTouched = true }
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return finish() }
        go(to: steps[index + 1])
    }

    private func back() {
        guard let index = steps.firstIndex(of: step) else { return }
        go(to: index == 0 ? .welcome : steps[index - 1], forward: false)
    }

    private func go(to target: Step, forward: Bool = true) {
        self.forward = forward
        withAnimation(.spring(response: 0.5, dampingFraction: 0.88)) { step = target }
    }

    private func finish() {
        if answers.sections.isEmpty { answers.sections = SetupAnswers.suggestedSections(for: answers.focus) }
        answers.save()
        Haptics.success()
        onFinish()
    }

    private func finishWithoutSetup() {
        Haptics.tap()
        SetupAnswers.clear()
        onFinish()
    }
}

// MARK: - Page frame

/// A question: the step label, a big title, the answers, and a button pinned to the bottom.
private struct QuestionPage<Content: View>: View {
    @Environment(\.palette) private var palette
    let step: String
    let title: String
    let button: String
    let enabled: Bool
    let action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(step)
                    .font(.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Color.ink3)
                Text(title)
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                content.padding(.top, 22)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(button, action: action)
                .buttonStyle(PrimaryButtonStyle(tint: palette.accent, foreground: palette.onAccent))
                .disabled(!enabled)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .padding(.bottom, 12)
        }
    }
}

// MARK: - Welcome

private struct WelcomePage: View {
    @Environment(\.palette) private var palette
    let answers: SetupAnswers
    let onStart: () -> Void
    let onSignIn: () -> Void
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                LogoMark(size: 34)
                Text("DayBoard").font(.title3.bold())
            }
            .padding(.top, 12)

            BoardPreview(answers: answers, sample: true)
                .rotation3DEffect(.degrees(appeared ? 0 : 12), axis: (x: 1, y: 0, z: 0))
                .scaleEffect(appeared ? 1 : 0.92)
                .opacity(appeared ? 1 : 0)
                .padding(.top, 36)

            Spacer(minLength: 24)

            Text("Your whole day,\non one board.")
                .font(.system(size: 38, weight: .heavy))
                .tracking(-1)
                .fixedSize(horizontal: false, vertical: true)
            Text("Answer a few quick questions and we'll set up your board for you. It takes about a minute.")
                .font(.body)
                .foregroundStyle(Color.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            Button {
                onStart()
            } label: {
                HStack(spacing: 8) {
                    Text("Get started")
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(PrimaryButtonStyle(tint: palette.accent, foreground: palette.onAccent))
            .padding(.top, 28)

            Button(action: onSignIn) {
                (Text("Already have an account? ").foregroundStyle(Color.ink2) + Text("Sign in").bold().foregroundStyle(Color.primary))
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.top, 6)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.1)) { appeared = true } }
    }
}

// MARK: - About you

private struct AboutStep: View {
    @Environment(\.palette) private var palette
    @Binding var answers: SetupAnswers
    @FocusState private var nameFocused: Bool

    private let options: [(key: String, title: String, icon: String)] = [
        ("school", "School", "graduationcap.fill"), ("work", "Work", "briefcase.fill"),
        ("habits", "Habits & health", "heart.fill"), ("projects", "Side projects", "hammer.fill")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your first name").font(.subheadline).foregroundStyle(Color.ink2)
            TextField("Name", text: $answers.name, prompt: Text("Alex"))
                .font(.title3.weight(.semibold))
                .textContentType(.givenName)
                .submitLabel(.done)
                .focused($nameFocused)
                .padding(.horizontal, 16)
                .frame(height: 56)
                .background(Color.surface, in: .rect(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(nameFocused ? palette.accent : Color.line, lineWidth: nameFocused ? 2 : 1)
                }
                .padding(.top, 8)

            Text("What fills most of your day?")
                .font(.title3.bold())
                .padding(.top, 32)
            Text("Pick as many as you like. We'll set up your board around them.")
                .font(.subheadline)
                .foregroundStyle(Color.ink2)
                .padding(.top, 4)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(options, id: \.key) { option in
                    let on = answers.focus.contains(option.key)
                    Button {
                        Haptics.select()
                        withAnimation(.snappy) {
                            if on { answers.focus.remove(option.key) } else { answers.focus.insert(option.key) }
                        }
                    } label: {
                        VStack(alignment: .leading) {
                            HStack {
                                Image(systemName: option.icon)
                                    .font(.title3)
                                    .foregroundStyle(on ? palette.accent : Color.ink2)
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(on ? palette.accent : Color.ink3.opacity(0.6))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            Spacer(minLength: 12)
                            Text(option.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                        .background(on ? palette.accentSoft : Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(on ? palette.accent : Color.line, lineWidth: on ? 2 : 1)
                        }
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.top, 16)
        }
    }
}

// MARK: - Classes

private struct ClassesStep: View {
    @Environment(\.palette) private var palette
    @Binding var answers: SetupAnswers
    @State private var editing: SetupCourse?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile(systemName: "link", tone: .blue, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use Canvas?").font(.subheadline.weight(.semibold))
                    Text("You can import your classes and due dates from Canvas after you sign in.")
                        .font(.footnote).foregroundStyle(Color.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))

            if !answers.courses.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(answers.courses.enumerated()), id: \.element.id) { index, course in
                        if index > 0 { Divider().overlay(Color.line).padding(.leading, 38) }
                        Button { editing = course } label: {
                            HStack(spacing: 14) {
                                Circle().fill(palette.color(Tone(course.tone, fallback: .teal))).frame(width: 12, height: 12)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text([course.code, course.name].filter { !$0.isEmpty }.joined(separator: " · "))
                                        .font(.body.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                                    Text(course.days.isEmpty ? course.timeText : "\(course.daysText) · \(course.timeText)")
                                        .font(.footnote).foregroundStyle(Color.ink2).lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
                .transition(.opacity.combined(with: .scale(scale: 0.97)))
            }

            Button {
                Haptics.tap()
                let tone = Tone.courseTones[answers.courses.count % Tone.courseTones.count]
                editing = SetupCourse(tone: tone == .accent ? "blue" : tone.rawValue)
            } label: {
                Label(answers.courses.isEmpty ? "Add your first class" : "Add another class", systemImage: "plus")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.glass)
        }
        .animation(.snappy, value: answers.courses)
        .sheet(item: $editing) { course in
            CourseEditor(course: course, isNew: !answers.courses.contains { $0.id == course.id }) { saved in
                if let saved {
                    if let index = answers.courses.firstIndex(where: { $0.id == saved.id }) { answers.courses[index] = saved }
                    else { answers.courses.append(saved) }
                } else {
                    answers.courses.removeAll { $0.id == course.id }
                }
            }
            .presentationDetents([.large])
            .environment(\.palette, palette)
        }
    }
}

/// Add or change one class: code, name, days, times and colour.
private struct CourseEditor: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State var course: SetupCourse
    let isNew: Bool
    /// The saved class, or nil when it was removed.
    let onDone: (SetupCourse?) -> Void

    private var canSave: Bool { !course.code.trimmingCharacters(in: .whitespaces).isEmpty || !course.name.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Code", text: $course.code, prompt: Text("CS 210"))
                        .textInputAutocapitalization(.characters)
                    TextField("Name", text: $course.name, prompt: Text("Data Structures"))
                }
                Section("Days") {
                    HStack(spacing: 6) {
                        ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { day in
                            let on = course.days.contains(day)
                            Button {
                                Haptics.select()
                                if on { course.days.remove(day) } else { course.days.insert(day) }
                            } label: {
                                Text(Calendar.current.veryShortWeekdaySymbols[day])
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .foregroundStyle(on ? palette.onAccent : .primary)
                                    .background(on ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                Section("Time") {
                    DatePicker("Starts", selection: minutes(\.start), displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: minutes(\.end), displayedComponents: .hourAndMinute)
                }
                Section("Colour") {
                    HStack {
                        ForEach(["teal", "blue", "amber", "rose", "green"], id: \.self) { tone in
                            Button {
                                Haptics.select()
                                course.tone = tone
                            } label: {
                                Circle()
                                    .fill(palette.color(Tone(tone, fallback: .teal)))
                                    .frame(width: 34, height: 34)
                                    .overlay { if course.tone == tone { Image(systemName: "checkmark").font(.footnote.bold()).foregroundStyle(.white) } }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tone.capitalized)
                            .accessibilityAddTraits(course.tone == tone ? .isSelected : [])
                        }
                    }
                }
                if !isNew {
                    Section {
                        Button("Remove class", role: .destructive) {
                            onDone(nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "Add a class" : "Edit class")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        if course.end <= course.start { course.end = min(course.start + 60, 23 * 60 + 59) }
                        onDone(course)
                        dismiss()
                    }
                    .disabled(!canSave)
                }
            }
        }
    }

    /// A time picker binding over minutes after midnight.
    private func minutes(_ path: WritableKeyPath<SetupCourse, Int>) -> Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: course[keyPath: path] / 60, minute: course[keyPath: path] % 60, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            course[keyPath: path] = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        }
    }
}

// MARK: - Board

private struct BoardStep: View {
    @Environment(\.palette) private var palette
    @Binding var answers: SetupAnswers

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(answers.focus.isEmpty ? "Turn off anything you don't need. You can change this later." : "We picked these for you. Turn off anything you don't need.")
                .font(.subheadline)
                .foregroundStyle(Color.ink2)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(Array(SetupSection.all.enumerated()), id: \.element.id) { index, section in
                    if index > 0 { Divider().overlay(Color.line).padding(.leading, 60) }
                    Toggle(isOn: Binding {
                        answers.sections[section.id] ?? false
                    } set: { value in
                        Haptics.select()
                        answers.sections[section.id] = value
                    }) {
                        HStack(spacing: 12) {
                            IconTile(systemName: section.icon, tone: section.tone, size: 34)
                            Text(section.title).font(.body.weight(.semibold))
                        }
                    }
                    .tint(palette.toggle)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .background(Color.surface, in: .rect(cornerRadius: 20, style: .continuous))
            .padding(.top, 16)

            if answers.focus.contains("habits") || answers.sections[WidgetSlot.Kind.habits.rawValue] == true {
                Text("Start a few habits?")
                    .font(.title3.bold())
                    .padding(.top, 28)
                FlowRow(spacing: 8) {
                    ForEach(habitIdeas, id: \.name) { idea in
                        let on = answers.habits.contains(idea.name)
                        Button {
                            Haptics.select()
                            if on { answers.habits.remove(idea.name) } else { answers.habits.insert(idea.name) }
                        } label: {
                            Label(idea.name, systemImage: on ? "checkmark" : idea.symbol)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 40)
                                .foregroundStyle(on ? palette.onAccent : .primary)
                                .background(on ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color.surface), in: .capsule)
                                .overlay { Capsule().strokeBorder(on ? Color.clear : Color.line) }
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 12)
            }
        }
        .animation(.snappy, value: answers.habits)
    }
}

// MARK: - Look

private struct LookStep: View {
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
            BoardPreview(answers: answers, sample: false)

            sectionTitle("Theme")
            Segmented(selection: $appearance, options: Appearance.allCases.map { (value: $0, label: $0.label) })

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
                        .background(on ? palette.accentSoft : Color.surface, in: .rect(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(on ? palette.accent : Color.line, lineWidth: on ? 2 : 1)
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

// MARK: - Board preview

/// A small picture of the person's board, built from their answers, in their colour and font.
struct BoardPreview: View {
    @Environment(\.palette) private var palette
    let answers: SetupAnswers
    /// Shows example classes when nothing was entered (on the welcome page).
    var sample: Bool

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let word = hour < 12 ? "Morning" : hour < 17 ? "Afternoon" : "Evening"
        return answers.firstName.isEmpty ? word : "\(word), \(answers.firstName)"
    }

    private var nextTitle: String {
        if let course = answers.courses.first { return [course.code, course.name].filter { !$0.isEmpty }.joined(separator: " · ") }
        return sample ? "CS 210 Lecture" : "Your first plan"
    }

    private var nextDetail: String {
        if let course = answers.courses.first { return course.timeText }
        return sample ? "2:00 – 3:15 PM · Hall B" : "Add something and it shows here"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.ink2)
                    Text(greeting).font(.title3.bold()).lineLimit(1)
                }
                Spacer()
                Circle().fill(palette.accent).frame(width: 34, height: 34)
                    .overlay {
                        Text(answers.firstName.first.map { String($0).uppercased() } ?? "D")
                            .font(.subheadline.bold()).foregroundStyle(palette.onAccent)
                    }
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("NEXT · IN 25 MIN").font(.caption2.weight(.bold)).tracking(0.8).opacity(0.85)
                Text(nextTitle).font(.headline).lineLimit(1)
                Text(nextDetail).font(.caption).opacity(0.85).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.hero, in: .rect(cornerRadius: 18, style: .continuous))

            HStack(spacing: 10) {
                miniTile(title: "TOP TASK", value: sample ? "Lab report" : "Plan the week", icon: "checkmark.circle")
                miniTile(title: "HABITS", value: answers.habits.isEmpty ? (sample ? "1 of 3" : "Add one") : "0 of \(answers.habits.count)", icon: "flame")
            }
        }
        .padding(16)
        .background {
            ZStack {
                Color.page
                Backdrop(style: answers.backdrop)
            }
            .clipShape(.rect(cornerRadius: 26, style: .continuous))
        }
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.line) }
        .shadow(color: .black.opacity(0.12), radius: 24, y: 12)
        .animation(.smooth, value: answers)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview of your board")
    }

    private func miniTile(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.caption2.weight(.bold)).foregroundStyle(Color.ink3)
            Text(value).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: .rect(cornerRadius: 14, style: .continuous))
    }
}
