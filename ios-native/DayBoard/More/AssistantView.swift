import SwiftUI

/// The assistant (web components/pages/assistant.tsx). Signed in, questions go to dayboard.dev's
/// assistant with the same context the web sends. Anything it wants to add or change is shown as a
/// card you confirm first. Without an account or a connection, simple questions are answered on the phone.
struct AssistantView: View {
    @Environment(DataStore.self) private var store
    @Environment(AuthStore.self) private var auth
    @Environment(Router.self) private var router
    @Environment(\.palette) private var palette
    @State private var turns: [Turn] = []
    @State private var draft = ""
    @State private var thinking = false
    @State private var cloud: Bool?
    @State private var includeNotes = false
    /// A question waiting for permission to be sent to Anthropic.
    @State private var waiting: String?
    @State private var askConsent = false
    @State private var stayOnPhone = false
    @State private var consented = false
    @FocusState private var focused: Bool

    struct Turn: Identifiable, Hashable {
        let id = UUID()
        let role: String
        let text: String
        var drafts: [AssistantDraft] = []
        var changes: [AssistantChange] = []
        var onDevice = false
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
        .navigationSubtitle(cloud == true && auth.isSignedIn ? "Knows your schedule" : "Answers from this phone")
        .toolbar {
            if !turns.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { turns = [] } label: { Label("New chat", systemImage: "square.and.pencil") }
                }
            }
        }
        .alert("Send this to Anthropic?", isPresented: $askConsent, presenting: waiting) { question in
            Button("Allow") {
                AIConsent.set(true, for: auth.userID)
                consented = true
                ask(question)
            }
            Button("Answer on this iPhone", role: .cancel) {
                stayOnPhone = true
                ask(question)
            }
        } message: { _ in
            Text("The full assistant uses AI from Anthropic. If you allow it, your questions, first name and a summary of your tasks, classes, calendar, exams, habits and focus time are sent there to write the answer. Your notes are included only when you ask about them. You can turn this off here any time.")
        }
        .task {
            consented = AIConsent.given(by: auth.userID)
            cloud = await Self.cloudEnabled()
            if let question = router.assistantQuestion {
                includeNotes = router.assistantIncludesNotes
                router.assistantQuestion = nil
                router.assistantIncludesNotes = false
                send(question)
            }
        }
        .onChange(of: router.assistantQuestion) {
            guard let question = router.assistantQuestion else { return }
            includeNotes = router.assistantIncludesNotes
            router.assistantQuestion = nil
            router.assistantIncludesNotes = false
            send(question)
        }
    }

    // MARK: Pieces

    private var intro: some View {
        DBCard(ai: true) {
            HStack(spacing: 12) {
                IconTile(systemName: "sparkles", tone: .accent, solid: true, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask about your day").font(.headline)
                    Text(auth.isSignedIn
                         ? "It can read your tasks, classes and calendar, and suggest things to add. Nothing changes until you tap Add."
                         : "Without an account, it answers simple questions on this phone. Sign in to ask anything.")
                        .font(.subheadline).foregroundStyle(Color.ink2)
                }
            }
            FlowRow(spacing: 8) {
                ForEach(starters, id: \.self) { starter in
                    Button(starter) { send(starter) }.buttonStyle(SoftButtonStyle(small: true))
                }
            }
            .padding(.top, 14)
            if consented {
                HStack(spacing: 6) {
                    Text("Full answers use AI from Anthropic.").foregroundStyle(Color.ink2)
                    Button("Turn off") {
                        AIConsent.set(false, for: auth.userID)
                        consented = false
                        stayOnPhone = false
                    }
                }
                .font(.footnote).padding(.top, 12)
            }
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
                if turn.onDevice {
                    Label("Answered on this phone", systemImage: "iphone").font(.caption).foregroundStyle(Color.ink3)
                }
                ForEach(turn.drafts) { item in DraftCard(item: item) }
                ForEach(turn.changes) { change in ChangeCard(change: change) }
            }
            .padding(.trailing, 24)
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask anything", text: $draft, axis: .vertical)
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
        if auth.isSignedIn, cloud != false, !AIConsent.given(by: auth.userID), !stayOnPhone {
            waiting = question
            askConsent = true
            return
        }
        ask(question)
    }

    private func ask(_ question: String) {
        draft = ""
        turns.append(Turn(role: "user", text: question))
        thinking = true
        Task {
            let reply = await answer()
            turns.append(reply)
            thinking = false
            Haptics.soft()
        }
    }

    private func answer() async -> Turn {
        let question = turns.last?.text ?? ""
        guard auth.isSignedIn, cloud != false, AIConsent.given(by: auth.userID) else {
            let local = LocalAssistant.answer(question, store: store)
            return Turn(role: "assistant", text: local + (auth.isSignedIn ? "" : "\n\nSign in to ask anything."), onDevice: true)
        }
        do {
            let focus = await FocusHistory.load(userID: store.userID, days: 30)
            let body: [String: Any] = [
                "mode": "chat",
                "messages": turns.suffix(12).map { ["role": $0.role, "content": $0.text] },
                "context": store.assistantContext(name: auth.firstName ?? "", includeNotes: includeNotes, focus: focus)
            ]
            let json = try await WebAPI.post("api/assistant", body: body)
            return Turn(role: "assistant", text: (json["reply"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Done.",
                        drafts: Self.drafts(json["items"], store: store), changes: Self.changes(json["changes"], store: store))
        } catch {
            let local = LocalAssistant.answer(question, store: store)
            return Turn(role: "assistant", text: "\(local)\n\n_The full assistant couldn't be reached, so this came from your phone._", onDevice: true)
        }
    }

    static func cloudEnabled() async -> Bool {
        guard let (data, _) = try? await URLSession.shared.data(from: Config.apiBase.appending(path: "api/assistant")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return json["enabled"] as? Bool ?? false
    }

    private static let dateRule = /^\d{4}-\d{2}-\d{2}$/
    private static let timeRule = /^([01]\d|2[0-3]):[0-5]\d$/

    /// Keeps only well-formed suggestions (web sanitizeItems).
    static func drafts(_ raw: Any?, store: DataStore) -> [AssistantDraft] {
        let kinds = ["task", "event", "assignment", "exam", "habit", "note", "class"]
        return ((raw as? [[String: Any]]) ?? []).prefix(12).compactMap { item in
            guard let kind = item["kind"] as? String, kinds.contains(kind),
                  let title = (item["title"] as? String)?.trimmingCharacters(in: .whitespaces), !title.isEmpty else { return nil }
            let date = (item["date"] as? String).flatMap { (try? dateRule.wholeMatch(in: $0)) != nil ? $0 : nil }
            let time = (item["time"] as? String).flatMap { (try? timeRule.wholeMatch(in: $0)) != nil ? $0 : nil }
            let end = (item["end_time"] as? String).flatMap { (try? timeRule.wholeMatch(in: $0)) != nil ? $0 : nil }
            let course = (item["course_id"] as? String).flatMap { id in store.courses.contains { $0.id == id } ? id : nil }
            return AssistantDraft(kind: kind, title: String(title.prefix(200)), date: date, time: time, endTime: end,
                                  minutes: item["minutes"] as? Int, priority: item["priority"] as? String,
                                  notes: item["notes"] as? String, location: item["location"] as? String,
                                  courseID: course, days: item["days"] as? String)
        }
    }

    /// Keeps only changes that point at something real (web sanitizeChanges).
    static func changes(_ raw: Any?, store: DataStore) -> [AssistantChange] {
        ((raw as? [[String: Any]]) ?? []).prefix(12).compactMap { item in
            guard let action = item["action"] as? String, ["reschedule", "complete", "delete"].contains(action),
                  let target = item["target"] as? String, let id = item["target_id"] as? String else { return nil }
            let exists = switch target {
            case "task": store.tasks.contains { $0.id == id }
            case "assignment": store.assignments.contains { $0.id == id }
            case "event": store.events.contains { $0.id == id }
            case "exam": store.exams.contains { $0.id == id }
            default: false
            }
            guard exists else { return nil }
            let date = (item["date"] as? String).flatMap { (try? dateRule.wholeMatch(in: $0)) != nil ? $0 : nil }
            let time = (item["time"] as? String).flatMap { (try? timeRule.wholeMatch(in: $0)) != nil ? $0 : nil }
            if action == "reschedule", date == nil, time == nil { return nil }
            return AssistantChange(action: action, target: target, targetID: id, title: item["title"] as? String ?? "item", date: date, time: time)
        }
    }
}

/// Whether this account agreed to send questions to Anthropic, remembered on this phone.
enum AIConsent {
    static func key(_ id: UUID) -> String { "assistant-consent-\(id.uuidString.lowercased())" }

    static func given(by id: UUID?) -> Bool {
        id.map { UserDefaults.standard.bool(forKey: key($0)) } ?? false
    }

    static func set(_ allowed: Bool, for id: UUID?) {
        if let id { UserDefaults.standard.set(allowed, forKey: key(id)) }
    }
}

/// "Add this?" card for one suggestion.
private struct DraftCard: View {
    @Environment(DataStore.self) private var store
    let item: AssistantDraft
    @State private var state = 0 // 0 waiting, 1 adding, 2 added, 3 dismissed

    var body: some View {
        if state != 3 {
            HStack(spacing: 12) {
                IconTile(systemName: icon, tone: .accent, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(detail).font(.caption).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 6)
                if state == 2 {
                    Label("Added", systemImage: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Color.ink2)
                } else {
                    Button { state = 3 } label: { Image(systemName: "xmark") }.buttonStyle(SoftButtonStyle(small: true))
                    Button("Add") {
                        state = 1
                        Task {
                            do { try await store.add(item); state = 2; Haptics.success() }
                            catch { state = 0; store.show(error: "Couldn't add that.") }
                        }
                    }
                    .buttonStyle(AccentButtonStyle(small: true))
                    .disabled(state == 1)
                }
            }
            .padding(12)
            .background(Color.surface, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.line))
        }
    }

    private var icon: String {
        switch item.kind {
        case "event": "calendar"
        case "class": "graduationcap"
        case "assignment": "doc.text"
        case "exam": "pencil.and.list.clipboard"
        case "habit": "target"
        case "note": "note.text"
        default: "checklist"
        }
    }

    private var detail: String {
        var parts = [item.kind.capitalized]
        if let date = item.date { parts.append(DayKey.relativeLabel(date)) }
        if let time = item.time, let minutes = DayKey.minutes(time) { parts.append(DayKey.timeLabel(minutes)) }
        return parts.joined(separator: " · ")
    }
}

private struct ChangeCard: View {
    @Environment(DataStore.self) private var store
    let change: AssistantChange
    @State private var done = false
    @State private var dismissed = false

    var body: some View {
        if !dismissed {
            HStack(spacing: 12) {
                IconTile(systemName: change.action == "delete" ? "trash" : change.action == "complete" ? "checkmark" : "arrow.right.circle",
                         tone: change.action == "delete" ? .rose : .blue, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Text(change.target.capitalized).font(.caption).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 6)
                if done {
                    Label("Done", systemImage: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Color.ink2)
                } else {
                    Button { dismissed = true } label: { Image(systemName: "xmark") }.buttonStyle(SoftButtonStyle(small: true))
                    Button("Apply") { store.apply(change); done = true }.buttonStyle(AccentButtonStyle(small: true))
                }
            }
            .padding(12)
            .background(Color.surface, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.line))
        }
    }

    private var summary: String {
        switch change.action {
        case "complete": "Mark \u{201C}\(change.title)\u{201D} done"
        case "delete": "Remove \u{201C}\(change.title)\u{201D}"
        default:
            "Move \u{201C}\(change.title)\u{201D} to " + [change.date.map { DayKey.relativeLabel($0) }, change.time.flatMap { DayKey.minutes($0) }.map { DayKey.timeLabel($0) }].compactMap { $0 }.joined(separator: " ")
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
            return "That needs the full assistant, which runs on dayboard.dev. On this phone I can answer things like what's due, what's next, when you're free, your habits, exams and grades."
        }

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
}
