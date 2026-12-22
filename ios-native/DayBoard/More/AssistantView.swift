import SwiftUI

/// The assistant. It answers from what's on this phone (LocalAssistant below) and never sends a
/// question, a note or anything on the board anywhere.
struct AssistantView: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @State private var turns: [Turn] = []
    @State private var draft = ""
    @State private var thinking = false
    @FocusState private var focused: Bool

    struct Turn: Identifiable, Hashable {
        let id = UUID()
        let role: String
        let text: String
    }

    private let starters = ["What's due this week?", "What should I do next?", "When am I free today?", "How are my habits going?", "Plan my study for the next exam"]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if turns.isEmpty { intro }
                    ForEach(turns) { turn in bubble(turn).id(turn.id) }
                    if thinking {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Thinking…").font(.subheadline).foregroundStyle(Color.ink2)
                        }
                        .id("thinking")
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: turns.count) { withAnimation { proxy.scrollTo(turns.last?.id, anchor: .bottom) } }
            .onChange(of: thinking) { if thinking { withAnimation { proxy.scrollTo("thinking", anchor: .bottom) } } }
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle("Assistant")
        .navigationSubtitle("Answers from this iPhone")
        .toolbar {
            if !turns.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { turns = [] } label: { Label("New chat", systemImage: "square.and.pencil") }
                }
            }
        }
        .task { takeQuestion() }
        .onChange(of: router.assistantQuestion) { takeQuestion() }
    }

    /// Asks the question another screen passed along ("What should I do next?").
    private func takeQuestion() {
        guard let question = router.assistantQuestion else { return }
        router.assistantQuestion = nil
        send(question)
    }

    // MARK: Pieces

    private var intro: some View {
        DBCard(ai: true) {
            HStack(spacing: 12) {
                IconTile(systemName: "sparkles", tone: .accent, solid: true, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask about your day").font(.headline)
                    Text("It looks at your tasks, classes and calendar to answer. Everything stays on this iPhone.")
                        .font(.subheadline).foregroundStyle(Color.ink2)
                }
            }
            FlowRow(spacing: 8) {
                ForEach(starters, id: \.self) { starter in
                    Button(starter) { send(starter) }.buttonStyle(SoftButtonStyle(small: true))
                }
            }
            .padding(.top, 14)
        }
    }

    @ViewBuilder
    private func bubble(_ turn: Turn) -> some View {
        if turn.role == "user" {
            Text(turn.text)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .foregroundStyle(palette.onAccent)
                .background(palette.accent, in: .rect(cornerRadius: 18, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 48)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(LocalizedStringKey(turn.text))
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.line))
            }
            .padding(.trailing, 24)
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask about your day", text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($focused)
                .padding(.horizontal, 16).padding(.vertical, 11)
                .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 22))
                .onSubmit { send(draft) }
            Button { send(draft) } label: {
                Image(systemName: "arrow.up").font(.headline.weight(.bold)).frame(width: 30, height: 30)
            }
            .buttonStyle(.glassProminent)
            .tint(palette.accent)
            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || thinking)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    // MARK: Asking

    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !thinking else { return }
        draft = ""
        turns.append(Turn(role: "user", text: question))
        thinking = true
        Task {
            // A short pause so the answer doesn't jump in under the question.
            try? await Task.sleep(for: .milliseconds(250))
            turns.append(Turn(role: "assistant", text: LocalAssistant.answer(question, store: store)))
            thinking = false
            Haptics.soft()
        }
    }
}

/// Answers common questions from the data on the phone (web lib/local-assistant.ts).
enum LocalAssistant {
    static func answer(_ question: String, store: DataStore) -> String {
        let q = question.lowercased()
        let today = DayKey.today
        let open = store.workItems().filter { !$0.done }
        let has = { (words: [String]) in words.contains { q.contains($0) } }

        if has(["summar", "quiz", "explain", "rewrite", "write ", "translate"]) {
            return "I can't write, translate or explain things. I can tell you what's due, what to do next, when you're free, how your habits and grades are going, and plan study time for an exam."
        }

        if has(["plan"]), has(["study", "exam", "test", "midterm", "final"]) { return studyPlan(store: store) }

        if has(["free", "gap", "available"]) {
            guard let free = store.freeTime() else { return "You don't have a free block of 30 minutes or more left today." }
            return "Your next free block is **\(DayKey.timeLabel(free.start))–\(DayKey.timeLabel(free.end))** (\(TodayWidget.duration(free.minutes)))."
        }
        if has(["habit", "streak"]) {
            guard !store.habits.isEmpty else { return "You haven't added any habits yet." }
            return store.habits.map { habit in
                "• **\(habit.name)**: \(store.isHabitDone(habit) ? "done today" : "not yet today")\(store.streak(habit) > 0 ? ", \(store.streak(habit))-day streak" : "")"
            }.joined(separator: "\n")
        }
        if has(["exam", "test", "midterm", "final"]) {
            let upcoming = store.exams.filter { $0.examDate >= today }.sorted { $0.examDate < $1.examDate }
            guard !upcoming.isEmpty else { return "No exams coming up." }
            return "Coming up:\n" + upcoming.prefix(5).map { "• **\($0.title)**, \(DayKey.relativeLabel($0.examDate))" }.joined(separator: "\n")
        }
        if has(["grade", "gpa", "score"]) {
            let graded = store.courses.compactMap { c in store.grade(c).map { "• **\(c.name)**: \(DataStore.number($0))%" } }
            return graded.isEmpty ? "No grades yet. Add scores to assignments or exams in School." : graded.joined(separator: "\n")
        }
        if has(["done", "completed", "finished"]) {
            let finished = store.tasks.filter { $0.isDone && ($0.completedAt ?? "").hasPrefix(today) }
            return finished.isEmpty ? "Nothing marked done today yet." : "Done today:\n" + finished.map { "• \($0.title)" }.joined(separator: "\n")
        }
        if has(["next", "now", "start", "first"]) {
            if let item = open.first {
                return "Start with **\(item.title)**\(item.dueLabel.isEmpty ? "" : " (\(item.dueLabel))"). \(item.reason)"
            }
            return "Nothing open. Enjoy the free time."
        }
        if has(["schedule", "today", "calendar", "class"]) {
            let agenda = store.agenda(on: today)
            guard !agenda.isEmpty else { return "Nothing on your calendar today." }
            return "Today:\n" + agenda.map { "• \($0.start.map(DayKey.timeLabel) ?? "Due") \($0.title)" }.joined(separator: "\n")
        }
        // Default: what's due this week.
        let week = DayKey.adding(7, to: today)
        let due = open.filter { ($0.dueDate ?? "9999") <= week }
        guard !due.isEmpty else { return "Nothing is due in the next 7 days." }
        return "Due in the next 7 days:\n" + due.prefix(8).map { "• **\($0.title)**, \($0.dueLabel)" }.joined(separator: "\n")
    }

    /// Times to study for the next exam, from the same planner that sets sessions aside when an exam is added.
    private static func studyPlan(store: DataStore) -> String {
        guard let exam = store.exams.filter({ $0.examDate >= DayKey.today && $0.score == nil }).min(by: { $0.examDate < $1.examDate }) else {
            return "No exams coming up. Add one in School and I'll find time to study for it."
        }
        let when = DayKey.relativeLabel(exam.examDate)
        let booked = store.events.filter { $0.isPlanned && $0.eventDate >= DayKey.today && $0.eventDate <= exam.examDate }
        if !booked.isEmpty {
            return "You already have study time before **\(exam.title)** (\(when)):\n" + booked.sorted { ($0.eventDate, $0.startTime ?? "") < ($1.eventDate, $1.startTime ?? "") }
                .prefix(5).map { "• \(DayKey.relativeLabel($0.eventDate))\(DayKey.minutes($0.startTime).map(DayKey.timeLabel).map { ", " + $0 } ?? "")" }.joined(separator: "\n")
        }
        let sessions = store.planStudySessions(dueDate: exam.examDate, totalMinutes: 180)
        guard !sessions.isEmpty else { return "**\(exam.title)** is \(when), and I can't find a free 50 minutes before it." }
        return "**\(exam.title)** is \(when). These times are free for studying:\n" + sessions
            .map { "• \(DayKey.relativeLabel($0.0)), \(DayKey.timeLabel($0.1)) – \(DayKey.timeLabel($0.2))" }.joined(separator: "\n")
    }
}
