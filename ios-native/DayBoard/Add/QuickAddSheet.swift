import SwiftUI

/// The + sheet: pick what you're adding, type it, set a time, done.
/// Kinds pop in one after another when it opens, and the form morphs between kinds.
/// Habits are added on the Habits screen; this sheet has assignments instead, with their class,
/// grade weight, focus time, steps and planned focus sessions.
struct QuickAddSheet: View {
    @Environment(\.palette) private var palette
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    enum Kind: String, CaseIterable, Identifiable {
        case task, event, assignment, note
        var id: Self { self }

        var label: String { rawValue.capitalized }
        var icon: String {
            switch self {
            case .task: "checkmark.circle.fill"
            case .event: "calendar"
            case .assignment: "doc.text.fill"
            case .note: "note.text"
            }
        }
        var tint: Color { .primary }
        var placeholder: String {
            switch self {
            case .task: "e.g. Finish lab report Friday 5pm"
            case .event: "e.g. Dentist tomorrow 3pm for 1 hour"
            case .assignment: "e.g. Lab 5 for CS 210 due Friday"
            case .note: "Title"
            }
        }
    }

    @State private var kind: Kind = .task
    @State private var title = ""
    @State private var appeared = false
    @State private var saving = false
    @State private var saved = false
    @State private var errorText: String?
    @FocusState private var titleFocused: Bool
    /// What was understood from the typed text (day, time, length, class).
    @State private var parsed: QuickParse?
    /// Once the person picks a kind themselves, typing doesn't switch it.
    @State private var kindPicked = false
    @Namespace private var kindSelection

    // Task
    @State private var dueChoice: DueChoice = .today
    @State private var dueDate = Date.now
    @State private var hasTime = false
    @State private var priority = "medium"
    // Event
    @State private var start = Self.nextHalfHour()
    @State private var end = Self.nextHalfHour().addingTimeInterval(3600)
    @State private var category = "personal"
    // Assignment
    @State private var courseID: String?
    @State private var assignmentType = "homework"
    @State private var typePicked = false
    /// nil = DayBoard's suggestion.
    @State private var focusMinutes: Int?
    @State private var gradeWeight: Double = 0
    @State private var difficulty = 3
    @State private var addSteps = true
    @State private var planSessions = true
    // Note
    @State private var noteBody = ""
    // Smart Scan
    @State private var showScan = false

    enum DueChoice: String, CaseIterable { case none = "None", today = "Today", tomorrow = "Tomorrow", pick = "Date…" }

    init(startKind: Kind = .task, startDate: Date? = nil) {
        _kind = State(initialValue: startKind)
        if let startDate, !Calendar.current.isDateInToday(startDate) {
            let calendar = Calendar.current
            let hour = Self.nextHalfHour()
            let parts = calendar.dateComponents([.hour, .minute], from: hour)
            let begin = calendar.date(bySettingHour: parts.hour ?? 9, minute: parts.minute ?? 0, second: 0, of: startDate) ?? startDate
            _start = State(initialValue: begin)
            _end = State(initialValue: begin.addingTimeInterval(3600))
            _dueChoice = State(initialValue: .pick)
            _dueDate = State(initialValue: startDate)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    kindPicker
                    scanRow
                    titleField
                    if let parsed, kind != .note {
                        understoodRow(parsed)
                            .transition(.opacity.combined(with: .offset(y: -6)))
                    }
                    Group {
                        switch kind {
                        case .task: taskOptions
                        case .event: eventOptions
                        case .assignment: assignmentOptions
                        case .note: noteOptions
                        }
                    }
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 12)), removal: .opacity))
                    .id(kind)

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { addButton }
            .navigationTitle("Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
            .overlay { if saved { SavedBadge(tint: kind.tint) } }
        }
        .sheet(isPresented: $showScan) {
            ScanFlowView(onFinish: { dismiss() })
                .modifier(LookAndFeel())
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: kind)
        .animation(.snappy, value: parsed)
        .onChange(of: title) { understand() }
        .onAppear {
            appeared = true
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                titleFocused = true
            }
        }
    }

    /// Smart Scan: add a rota or timetable from a picture instead of typing it.
    private var scanRow: some View {
        Button {
            Haptics.select()
            titleFocused = false
            showScan = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.viewfinder").font(.body.weight(.semibold)).foregroundStyle(palette.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Scan a schedule").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("Add classes, shifts, deadlines or exams from a picture").font(.caption).foregroundStyle(Color.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.ink3)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressableStyle())
        .opacity(appeared ? 1 : 0)
        .animation(.easeOut(duration: 0.3).delay(0.3), value: appeared)
    }

    // MARK: Kind picker

    private var kindPicker: some View {
        HStack(spacing: 10) {
            ForEach(Array(Kind.allCases.enumerated()), id: \.element) { index, item in
                Button {
                    guard kind != item else { return }
                    Haptics.select()
                    kind = item
                    kindPicked = true
                    // Work is rarely due the day it's set; start assignments on tomorrow.
                    if item == .assignment, dueChoice == .today, parsed?.date == nil { dueChoice = .tomorrow }
                    errorText = nil
                    understand()
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: item.icon)
                            .font(.title3.weight(.semibold))
                            .symbolEffect(.bounce, value: kind == item)
                        Text(item.label).font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(kind == item ? palette.onAccent : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .background {
                        if kind == item {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(palette.accent)
                                .matchedGeometryEffect(id: "selected", in: kindSelection)
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color(.tertiarySystemFill))
                        }
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(kind == item ? .isSelected : [])
                .scaleEffect(appeared ? 1 : 0.5)
                .opacity(appeared ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.65).delay(0.05 + Double(index) * 0.05), value: appeared)
            }
        }
    }

    private var titleField: some View {
        TextField(kind.placeholder, text: $title, axis: .vertical)
            .font(.title3.weight(.semibold))
            .focused($titleFocused)
            .submitLabel(.done)
            .lineLimit(1...3)
            .padding(16)
            .background(.background.secondary, in: .rect(cornerRadius: 18))
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 16)
            .animation(.spring(response: 0.5, dampingFraction: 0.85).delay(0.22), value: appeared)
    }

    // MARK: Understanding what was typed

    /// Reads the typed line and fills in the day, time and length, so "Dentist tomorrow 3pm" needs no pickers.
    private func understand() {
        guard kind != .note else { parsed = nil; return }
        let result = QuickParse.parse(title, courses: store.courses)
        parsed = result.found ? result : nil
        if kind == .assignment, !typePicked, let guess = Self.guessType(title) { assignmentType = guess }
        guard result.found else { return }
        if result.looksLikeEvent, kind == .task, !kindPicked { kind = .event }
        let calendar = Calendar.current
        switch kind {
        case .task, .assignment:
            if kind == .assignment {
                if let code = result.courseCode {
                    courseID = store.courses.first { $0.code == code }?.id
                }
            }
            if let date = result.date {
                dueChoice = calendar.isDateInToday(date) ? .today : calendar.isDateInTomorrow(date) ? .tomorrow : .pick
                dueDate = date
                hasTime = result.hasTime
            }
        case .event:
            if let date = result.date {
                start = result.hasTime ? date : Self.combine(day: date, time: start)
            }
            if result.date != nil || result.minutes != nil {
                end = start.addingTimeInterval(TimeInterval((result.minutes ?? 60) * 60))
            }
            if result.courseCode != nil { category = "school" }
        default:
            break
        }
    }

    private func understoodRow(_ result: QuickParse) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Understood", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            FlowRow(spacing: 8) {
                understoodChip(kind == .assignment ? assignmentType.capitalized : kind.label, icon: kind.icon)
                if let date = result.date { understoodChip(Self.dayText(date), icon: nil) }
                if result.hasTime, let date = result.date {
                    let end = date.addingTimeInterval(TimeInterval((result.minutes ?? 0) * 60))
                    understoodChip(result.minutes != nil && kind == .event
                                   ? "\(date.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
                                   : date.formatted(date: .omitted, time: .shortened), icon: "clock")
                }
                if let minutes = result.minutes, !(result.hasTime && kind == .event) { understoodChip(TodayWidget.duration(minutes), icon: "hourglass") }
                if let code = result.courseCode { understoodChip(code, icon: "graduationcap") }
            }
            if !result.title.isEmpty, result.title != trimmedTitle {
                Text("Saved as \u{201C}\(result.title)\u{201D}")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func understoodChip(_ text: String, icon: String?) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.caption.weight(.bold)) }
            Text(text).lineLimit(1)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(palette.accentSoft, in: .capsule)
    }

    private static func dayText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    // MARK: Per-kind options

    private var taskOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionSection("Due") {
                ChipRow(options: DueChoice.allCases, selection: $dueChoice, tint: kind.tint) { $0.rawValue }
                if dueChoice == .pick {
                    DatePicker("Date", selection: $dueDate, in: Date.now..., displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
                if dueChoice != .none {
                    Toggle("Set a time", isOn: $hasTime.animation()).tint(palette.toggle)
                    if hasTime {
                        DatePicker("Time", selection: $dueDate, displayedComponents: .hourAndMinute)
                    }
                }
            }
            OptionSection("Priority") {
                ChipRow(options: ["low", "medium", "high"], selection: $priority, tint: kind.tint) { $0.capitalized }
            }
        }
    }

    private var eventOptions: some View {
        OptionSection("When") {
            DatePicker("Starts", selection: $start)
                .onChange(of: start) { _, new in if end <= new { end = new.addingTimeInterval(3600) } }
            DatePicker("Ends", selection: $end, in: start...)
            Picker("Type", selection: $category) {
                ForEach(["personal", "school", "work", "study", "gym", "appointment", "social", "other"], id: \.self) {
                    Text($0.capitalized).tag($0)
                }
            }
            .pickerStyle(.menu)
        }
    }

    // MARK: Assignment

    static let assignmentTypes = ["homework", "lab", "paper", "project", "quiz", "midterm", "final", "other"]

    /// "Lab 5" is a lab, "Essay draft" a paper, "Chapter 3 quiz" a quiz.
    static func guessType(_ text: String) -> String? {
        let lower = text.lowercased()
        func has(_ words: [String]) -> Bool {
            words.contains { lower.range(of: "\\b\($0)", options: .regularExpression) != nil }
        }
        if has(["midterm"]) { return "midterm" }
        if has(["final exam", "final"]) { return "final" }
        if has(["quiz", "test"]) { return "quiz" }
        if has(["lab"]) { return "lab" }
        if has(["essay", "paper", "report", "draft"]) { return "paper" }
        if has(["project", "presentation"]) { return "project" }
        if has(["homework", "hw", "problem", "pset", "worksheet", "exercise", "reading", "chapter"]) { return "homework" }
        return nil
    }

    /// The focus time picked, or DayBoard's suggestion for this kind of work.
    private var suggestedFocus: Int { store.suggestedMinutes(title: savedTitle, type: assignmentType) }
    private var focusTotal: Int { focusMinutes ?? suggestedFocus }

    private var plannedSteps: [TaskStep] {
        addSteps ? DataStore.defaultSteps(for: savedTitle.isEmpty ? assignmentType : "\(savedTitle) \(assignmentType)", totalMinutes: focusTotal) : []
    }

    /// Focus sessions in free time before the due day (same planner as "Plan sessions" in Tasks).
    private var plannedSessions: [(String, Int, Int)] {
        guard planSessions, let due else { return [] }
        return store.planStudySessions(dueDate: NewItem.dateKey(due), totalMinutes: focusTotal, maxSessions: 3)
    }

    private var assignmentOptions: some View {
        VStack(alignment: .leading, spacing: 16) {
            OptionSection("Class") {
                if store.courses.isEmpty {
                    Label("Add your classes in School to pick one here.", systemImage: "graduationcap")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    FlowRow(spacing: 8) {
                        ForEach(store.courses) { course in
                            pill(course.code.nonEmpty ?? course.name, on: courseID == course.id, dot: palette.color(store.tone(of: course))) {
                                courseID = courseID == course.id ? nil : course.id
                            }
                        }
                    }
                }
            }

            OptionSection("Type") {
                FlowRow(spacing: 8) {
                    ForEach(Self.assignmentTypes, id: \.self) { type in
                        pill(type.capitalized, on: assignmentType == type) {
                            assignmentType = type
                            typePicked = true
                        }
                    }
                }
            }

            OptionSection("Due") {
                ChipRow(options: DueChoice.allCases, selection: $dueChoice, tint: kind.tint) { $0.rawValue }
                if dueChoice == .pick {
                    DatePicker("Date", selection: $dueDate, in: Date.now..., displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
                if dueChoice != .none {
                    Toggle("Set a time", isOn: $hasTime.animation()).tint(palette.toggle)
                    if hasTime {
                        DatePicker("Time", selection: $dueDate, displayedComponents: .hourAndMinute)
                    }
                }
            }

            OptionSection("Focus time") {
                FlowRow(spacing: 8) {
                    ForEach([30, 45, 60, 90, 120, 180, 240], id: \.self) { minutes in
                        pill(Estimates.label(minutes), on: focusTotal == minutes,
                             icon: focusMinutes == nil && suggestedFocus == minutes ? "sparkles" : nil) {
                            focusMinutes = minutes
                        }
                    }
                }
                Text(focusMinutes == nil ? "Suggested for this kind of work. Tap to change it."
                                         : "About \(Estimates.label(focusTotal)) of focused work.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            OptionSection("Grade") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Worth")
                        Spacer()
                        Text(gradeWeight == 0 ? "Not set" : "\(Int(gradeWeight))% of the grade")
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                    Slider(value: $gradeWeight, in: 0...50, step: 5)
                        .tint(palette.accent)
                        .accessibilityValue(gradeWeight == 0 ? "Not set" : "\(Int(gradeWeight)) percent")
                }
                HStack {
                    Text("Difficulty")
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(1...5, id: \.self) { level in
                            Button {
                                Haptics.select()
                                difficulty = level
                            } label: {
                                Circle()
                                    .fill(level <= difficulty ? palette.accent : Color(.tertiarySystemFill))
                                    .frame(width: 22, height: 22)
                                    .frame(width: 32, height: 32)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Difficulty")
                    .accessibilityValue(["Very easy", "Easy", "Medium", "Hard", "Very hard"][difficulty - 1])
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: difficulty = min(5, difficulty + 1)
                        case .decrement: difficulty = max(1, difficulty - 1)
                        @unknown default: break
                        }
                    }
                }
            }

            OptionSection("Plan it for me") {
                let steps = DataStore.defaultSteps(for: savedTitle.isEmpty ? assignmentType : "\(savedTitle) \(assignmentType)", totalMinutes: focusTotal)
                if !steps.isEmpty {
                    Toggle(isOn: $addSteps.animation()) {
                        Label("Break it into steps", systemImage: "list.number")
                    }
                    .tint(palette.toggle)
                    if addSteps {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(steps) { step in
                                HStack(spacing: 8) {
                                    Image(systemName: "circle").font(.caption).foregroundStyle(.secondary)
                                    Text(step.title).font(.subheadline)
                                    Spacer(minLength: 4)
                                    if let minutes = step.minutes {
                                        Text(Estimates.label(minutes)).font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .padding(.leading, 4)
                    }
                }
                Toggle(isOn: $planSessions.animation()) {
                    Label("Plan focus sessions", systemImage: "calendar.badge.clock")
                }
                .tint(palette.toggle)
                .disabled(due == nil)
                if planSessions {
                    if due == nil {
                        Text("Pick a due day and DayBoard finds free time before it.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if plannedSessions.isEmpty {
                        Text("No free time before it's due. You can still add focus time on your timeline.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(plannedSessions.enumerated()), id: \.offset) { _, session in
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles").font(.caption).foregroundStyle(palette.accent)
                                    Text(DayKey.relativeLabel(session.0)).font(.subheadline.weight(.semibold))
                                    Text("\(DayKey.timeLabel(session.1)) – \(DayKey.timeLabel(session.2))").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.leading, 4)
                        Text("Added to your timeline. Move or remove any of them later.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// A small selectable pill, with an optional colour dot or icon.
    private func pill(_ text: String, on: Bool, dot: Color? = nil, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            withAnimation(.snappy) { action() }
        } label: {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                if let icon { Image(systemName: icon).font(.caption.weight(.bold)) }
                Text(text).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .foregroundStyle(on ? palette.onAccent : .primary)
            .background(on ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Saves the assignment with the same columns the web writes, then its planned focus sessions.
    private func saveAssignment() async throws {
        let minutes = focusTotal
        let row: Backend.Row = [
            "title": .string(savedTitle),
            "course_id": courseID.map { .string($0) } ?? .null,
            "assignment_type": .string(assignmentType),
            "due_date": due.map { .string(NewItem.dateKey($0)) } ?? .null,
            "due_time": (hasTime ? due : nil).map { .string(NewItem.timeKey($0)) } ?? .null,
            "estimated_minutes": .integer(minutes),
            "actual_minutes": .integer(0),
            "grade_weight": gradeWeight > 0 ? .double(gradeWeight) : .null,
            "difficulty": .integer(difficulty),
            "steps": TaskStep.json(plannedSteps),
            "status": .string("not_started")
        ]
        let sessions = plannedSessions
        let saved = try await store.insert("assignments", row)
        guard let id = saved["id"]?.stringValue else { return }
        for (day, start, end) in sessions {
            try? await store.insert("events", [
                "title": .string(savedTitle), "event_date": .string(day),
                "start_time": .string(TodayWidget.time(start)), "end_time": .string(TodayWidget.time(end)),
                "category": .string("study"), "priority": .string("medium"), "repeat_type": .string("never"),
                "linked_task_id": .string(id), "auto_planned": .bool(true), "all_day": .bool(false)
            ])
        }
    }

    private var noteOptions: some View {
        TextField("Write something…", text: $noteBody, axis: .vertical)
            .lineLimit(6...14)
            .padding(16)
            .background(.background.secondary, in: .rect(cornerRadius: 18))
    }

    // MARK: Save

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The title to save: without the day and time words when they were understood.
    private var savedTitle: String {
        var title = trimmedTitle
        if kind != .note, let cleaned = parsed?.title, !cleaned.isEmpty, parsed?.date != nil || parsed?.minutes != nil { title = cleaned }
        // An assignment already shows its class, so "Lab 5 for CS 210" is saved as "Lab 5".
        if kind == .assignment, courseID != nil, let code = parsed?.courseCode {
            let letters = code.filter { $0.isLetter || $0.isNumber }.map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = #"(?i)\s*\b(for|in)?\s*"# + letters.joined(separator: #"\s*"#) + #"\b"#
            let stripped = title.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            if !stripped.isEmpty { title = stripped }
        }
        return title
    }

    private var addButton: some View {
        VStack(spacing: 10) {
            if auth.userID == nil {
                Label("Not signed in, so this is saved on this phone only.", systemImage: "iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            saveButton
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private var saveButton: some View {
        Button {
            Task { await save() }
        } label: {
            if saving {
                ProgressView()
            } else {
                Text("Add \(kind.label.lowercased())")
            }
        }
        .buttonStyle(PrimaryButtonStyle(tint: trimmedTitle.isEmpty ? Color(.systemGray4) : palette.accent, foreground: trimmedTitle.isEmpty ? .secondary : palette.onAccent))
        .disabled(trimmedTitle.isEmpty || saving || saved)
        .animation(.smooth(duration: 0.2), value: trimmedTitle.isEmpty)
    }

    /// The due date picked with the chips, with the time if one is set.
    private var due: Date? {
        switch dueChoice {
        case .none: nil
        case .today: Self.combine(day: .now, time: dueDate)
        case .tomorrow: Self.combine(day: Calendar.current.date(byAdding: .day, value: 1, to: .now)!, time: dueDate)
        case .pick: dueDate
        }
    }

    /// Assignments are saved by `saveAssignment`.
    private var newItem: NewItem? {
        switch kind {
        case .task: .task(title: savedTitle, due: due, hasTime: hasTime, priority: priority)
        case .event: .event(title: savedTitle, start: start, end: end, category: category)
        case .assignment: nil
        case .note: .note(title: trimmedTitle, content: noteBody)
        }
    }

    private func save() async {
        errorText = nil
        saving = true
        defer { saving = false }
        do {
            if let newItem {
                try await store.insert(newItem.table, newItem.row)
            } else {
                try await saveAssignment()
            }
            Haptics.success()
            titleFocused = false
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { saved = true }
            try? await Task.sleep(for: .milliseconds(750))
            dismiss()
        } catch {
            Haptics.error()
            errorText = "Couldn't save that. Check your connection and try again."
        }
    }

    private static func nextHalfHour() -> Date {
        let cal = Calendar.current
        let minute = cal.component(.minute, from: .now)
        let add = minute < 30 ? 30 - minute : 60 - minute
        return cal.date(byAdding: .minute, value: add, to: cal.date(bySetting: .second, value: 0, of: .now) ?? .now) ?? .now
    }

    /// The calendar day of `day` with the clock time of `time`.
    private static func combine(day: Date, time: Date) -> Date {
        let cal = Calendar.current
        var parts = cal.dateComponents([.year, .month, .day], from: day)
        let clock = cal.dateComponents([.hour, .minute], from: time)
        parts.hour = clock.hour
        parts.minute = clock.minute
        return cal.date(from: parts) ?? day
    }
}

/// A labelled group of options in the + sheet.
private struct OptionSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) { content }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background.secondary, in: .rect(cornerRadius: 18))
        }
    }
}

/// A row of pill buttons where one is selected.
private struct ChipRow<Option: Hashable>: View {
    @Environment(\.palette) private var palette
    let options: [Option]
    @Binding var selection: Option
    let tint: Color
    let label: (Option) -> String

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { option in
                let on = option == selection
                Button {
                    Haptics.select()
                    withAnimation(.snappy) { selection = option }
                } label: {
                    Text(label(option))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .foregroundStyle(on ? palette.onAccent : .primary)
                        .background(on ? AnyShapeStyle(tint) : AnyShapeStyle(Color(.tertiarySystemFill)), in: .capsule)
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The check that pops in after saving.
private struct SavedBadge: View {
    @Environment(\.palette) private var palette
    let tint: Color
    @State private var pop = false

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark")
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(palette.onAccent)
                .frame(width: 84, height: 84)
                .background(tint, in: .circle)
                .scaleEffect(pop ? 1 : 0.3)
            Text("Added").font(.headline)
        }
        .padding(28)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .onAppear { withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { pop = true } }
    }
}
