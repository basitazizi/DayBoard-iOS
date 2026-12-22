import SwiftUI

/// Opens the right editor for whatever was tapped.
struct EntryDetailSheet: View {
    let entry: AgendaEntry

    var body: some View {
        switch entry.source {
        case let .event(event): EventEditor(event: event)
        case let .task(task): TaskEditor(task: task)
        case let .assignment(item): AssignmentEditor(assignment: item)
        case let .exam(exam): ExamEditor(exam: exam)
        case let .course(course): ClassEditor(course: course)
        case .phone(_): PhoneEventSheet(entry: entry)
        }
    }
}

/// A delete (or hide) button at the bottom of an editor.
private struct RemoveSection: View {
    let title: String
    let footer: String?
    let action: () -> Void
    @State private var confirming = false

    var body: some View {
        Section {
            Button(title, role: .destructive) { confirming = true }
                .frame(maxWidth: .infinity)
                .confirmationDialog(title, isPresented: $confirming) {
                    Button(title, role: .destructive, action: action)
                }
        } footer: {
            if let footer { Text(footer) }
        }
    }
}

private struct EditorFrame<Content: View>: View {
    let title: String
    let canSave: Bool
    let onSave: (() -> Void)?
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(onSave == nil ? "Close" : "Cancel", systemImage: "xmark") { dismiss() }
                    }
                    if let onSave {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save", systemImage: "checkmark") {
                                Haptics.success()
                                onSave()
                                dismiss()
                            }
                            .disabled(!canSave)
                        }
                    }
                }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Event

struct EventEditor: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let event: EventItem

    @State private var title = ""
    @State private var allDay = false
    @State private var start = Date.now
    @State private var end = Date.now
    @State private var length: TimeInterval = 3600
    @State private var location = ""
    @State private var notes = ""
    @State private var repeatType = "never"
    @State private var category = "personal"

    static let categories = ["personal", "school", "work", "study", "gym", "appointment", "deadline", "social", "other"]
    static let repeats = [("never", "Never"), ("daily", "Every day"), ("weekdays", "Weekdays"), ("weekly", "Every week"),
                          ("biweekly", "Every 2 weeks"), ("monthly", "Every month")]

    var body: some View {
        EditorFrame(title: event.isPlanned ? "Study session" : "Event", canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, onSave: save) {
            if event.isPlanned {
                Section {
                    Label("Planned by DayBoard for an upcoming exam. Move it or remove it if it doesn't suit you. It won't be planned again.", systemImage: "sparkles")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                TextField("Title", text: $title)
                TextField("Location", text: $location)
            }
            Section {
                Toggle("All day", isOn: $allDay.animation()).tint(palette.toggle)
                DatePicker("Starts", selection: $start, displayedComponents: allDay ? .date : [.date, .hourAndMinute])
                if !allDay {
                    DatePicker("Ends", selection: $end, in: start..., displayedComponents: .hourAndMinute)
                }
                Picker("Repeat", selection: $repeatType) {
                    ForEach(Self.repeats, id: \.0) { Text($0.1).tag($0.0) }
                    if repeatType == "custom" { Text("Custom days").tag("custom") }
                }
                Picker("Type", selection: $category) {
                    ForEach(Self.categories, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            Section("Notes") {
                TextField("Add notes", text: $notes, axis: .vertical).lineLimit(3...8)
            }
            RemoveSection(
                title: event.isImported ? "Hide event" : event.repeats ? "Delete all repeats" : event.isPlanned ? "Remove session" : "Delete event",
                footer: event.isImported ? "Imported from Canvas. It's hidden instead of deleted so the next sync doesn't bring it back." : nil
            ) {
                store.remove("events", id: event.id, name: event.title)
                dismiss()
            }
        }
        .onAppear {
            title = event.title
            allDay = event.allDay == true
            start = DayKey.dateTime(event.eventDate, event.startTime)
            end = DayKey.dateTime(event.eventDate, event.endTime ?? event.startTime)
            if end < start { end = start.addingTimeInterval(3600) }
            length = end.timeIntervalSince(start)
            location = event.location ?? ""
            notes = event.description ?? ""
            repeatType = event.repeatType ?? "never"
            category = event.category ?? "personal"
        }
        // Moving the start keeps the event's length; moving the end changes it.
        .onChange(of: start) { end = start.addingTimeInterval(length) }
        .onChange(of: end) { length = max(end.timeIntervalSince(start), 0) }
    }

    private func save() {
        let endTime = Calendar.current.date(bySettingHour: Calendar.current.component(.hour, from: end),
                                            minute: Calendar.current.component(.minute, from: end), second: 0, of: start) ?? end
        store.update("events", id: event.id, [
            "title": .string(title.trimmingCharacters(in: .whitespaces)),
            "event_date": .string(DayKey.key(start)),
            "start_time": allDay ? .null : .string(NewItem.timeKey(start)),
            "end_time": allDay ? .null : .string(NewItem.timeKey(max(endTime, start))),
            "all_day": .bool(allDay),
            "location": .string(location),
            "description": .string(notes),
            "repeat_type": .string(repeatType),
            "category": .string(category)
        ])
    }
}

// MARK: - Shared fields

/// Which class something belongs to.
struct ClassPicker: View {
    @Environment(DataStore.self) private var store
    @Binding var courseID: String?

    var body: some View {
        Picker("Class", selection: $courseID) {
            Text("None").tag(String?.none)
            ForEach(store.courses) { course in
                Text(course.code.nonEmpty.map { "\($0) · \(course.name)" } ?? course.name).tag(Optional(course.id))
            }
        }
    }
}

/// "Takes about": a time you pick, or DayBoard's suggestion.
struct EstimateRow: View {
    @Environment(\.palette) private var palette
    @Binding var minutes: Int?
    let suggested: Int

    var body: some View {
        Picker("Takes about", selection: Binding(get: { minutes ?? 0 }, set: { minutes = $0 == 0 ? nil : $0 })) {
            Text("Not set").tag(0)
            ForEach(Estimates.choices, id: \.self) { Text(Estimates.label($0)).tag($0) }
            if let minutes, minutes > 0, !Estimates.choices.contains(minutes) {
                Text(Estimates.label(minutes)).tag(minutes)
            }
        }
        if minutes == nil {
            Button {
                Haptics.tap()
                minutes = suggested
            } label: {
                Label("Use suggestion: \(Estimates.label(suggested))", systemImage: "sparkles")
            }
            .tint(palette.accent)
        }
    }
}

// MARK: - Task

struct TaskEditor: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let task: TaskItem

    @State private var title = ""
    @State private var notes = ""
    @State private var hasDue = false
    @State private var due = Date.now
    @State private var hasTime = false
    @State private var priority = "medium"
    @State private var done = false
    @State private var courseID: String?
    @State private var estimate: Int?

    var body: some View {
        EditorFrame(title: "Task", canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, onSave: save) {
            Section {
                TextField("Title", text: $title)
                Toggle("Done", isOn: $done).tint(palette.toggle)
            }
            Section {
                Toggle("Due date", isOn: $hasDue.animation()).tint(palette.toggle)
                if hasDue {
                    DatePicker("Day", selection: $due, displayedComponents: .date)
                    Toggle("Time", isOn: $hasTime.animation()).tint(palette.toggle)
                    if hasTime { DatePicker("At", selection: $due, displayedComponents: .hourAndMinute) }
                }
                Picker("Priority", selection: $priority) {
                    Text("Low").tag("low")
                    Text("Medium").tag("medium")
                    Text("High").tag("high")
                    if priority == "critical" { Text("Critical").tag("critical") }
                }
            }
            Section {
                ClassPicker(courseID: $courseID)
                EstimateRow(minutes: $estimate, suggested: store.suggestedMinutes(title: title, excluding: task.id))
            } footer: {
                Text("How long it takes helps DayBoard find free time for it.")
            }
            Section("Notes") {
                TextField("Add notes", text: $notes, axis: .vertical).lineLimit(3...8)
            }
            RemoveSection(title: "Delete task", footer: nil) {
                store.remove("tasks", id: task.id, name: task.title)
                dismiss()
            }
        }
        .onAppear {
            title = task.title
            notes = task.description ?? ""
            hasDue = task.dueDate != nil
            hasTime = task.dueTime != nil
            due = DayKey.dateTime(task.dueDate ?? DayKey.today, task.dueTime)
            priority = task.priority ?? "medium"
            done = task.isDone
            courseID = task.courseId
            estimate = task.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil }
        }
    }

    private func save() {
        var patch: Backend.Row = [
            "title": .string(title.trimmingCharacters(in: .whitespaces)),
            "description": .string(notes),
            "due_date": hasDue ? .string(DayKey.key(due)) : .null,
            "due_time": hasDue && hasTime ? .string(NewItem.timeKey(due)) : .null,
            "priority": .string(priority),
            "course_id": courseID.map { .string($0) } ?? .null,
            "estimated_minutes": estimate.map { .integer($0) } ?? .null
        ]
        if done != task.isDone {
            patch["status"] = .string(done ? "completed" : "not_started")
            patch["completed_at"] = done ? .string(Date.now.ISO8601Format()) : .null
        }
        store.update("tasks", id: task.id, patch)
    }
}

// MARK: - Assignment

struct AssignmentEditor: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let assignment: AssignmentItem

    static let types = ["homework", "quiz", "project", "lab", "paper", "midterm", "final", "other"]

    @State private var title = ""
    @State private var courseID: String?
    @State private var type = "homework"
    @State private var hasDue = false
    @State private var due = Date.now
    @State private var hasTime = false
    @State private var estimate: Int?
    @State private var submitted = false
    @State private var notes = ""

    private var current: AssignmentItem { store.assignments.first { $0.id == assignment.id } ?? assignment }

    var body: some View {
        EditorFrame(title: "Assignment", canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, onSave: save) {
            Section {
                TextField("Title", text: $title)
                Toggle("Submitted", isOn: $submitted).tint(palette.toggle)
            }
            Section {
                ClassPicker(courseID: $courseID)
                Picker("Type", selection: $type) {
                    ForEach(Self.types, id: \.self) { Text($0.capitalized).tag($0) }
                }
                if let weight = current.gradeWeight, weight > 0 {
                    LabeledContent("Weight", value: "\(DataStore.number(weight))% of grade")
                }
            }
            Section {
                Toggle("Due date", isOn: $hasDue.animation()).tint(palette.toggle)
                if hasDue {
                    DatePicker("Day", selection: $due, displayedComponents: .date)
                    Toggle("Time", isOn: $hasTime.animation()).tint(palette.toggle)
                    if hasTime { DatePicker("At", selection: $due, displayedComponents: .hourAndMinute) }
                }
                EstimateRow(minutes: $estimate, suggested: store.suggestedMinutes(title: title, type: type, excluding: assignment.id))
            } footer: {
                if current.isImported {
                    Text("Imported from Canvas. What you change here stays changed, even after the next sync.")
                }
            }
            Section("Notes") {
                TextField("Add notes", text: $notes, axis: .vertical).lineLimit(3...8)
            }
            RemoveSection(
                title: current.isImported ? "Hide assignment" : "Delete assignment",
                footer: current.isImported ? "Imported from Canvas. It's hidden instead of deleted so the next sync doesn't bring it back." : nil
            ) {
                store.remove("assignments", id: current.id, name: current.title)
                dismiss()
            }
        }
        .onAppear {
            let item = current
            title = item.title
            courseID = item.courseId
            type = Self.types.contains(item.assignmentType ?? "") ? item.assignmentType! : "homework"
            hasDue = item.dueDate != nil
            hasTime = item.dueTime != nil
            due = DayKey.dateTime(item.dueDate ?? DayKey.today, item.dueTime)
            estimate = item.estimatedMinutes.flatMap { $0 > 0 ? $0 : nil }
            submitted = item.isDone
            notes = item.notes ?? ""
        }
    }

    private func save() {
        let item = current
        var patch: Backend.Row = [
            "title": .string(title.trimmingCharacters(in: .whitespaces)),
            "course_id": courseID.map { .string($0) } ?? .null,
            "assignment_type": .string(type),
            "due_date": hasDue ? .string(DayKey.key(due)) : .null,
            "due_time": hasDue && hasTime ? .string(NewItem.timeKey(due)) : .null,
            "estimated_minutes": .integer(estimate ?? 0),
            "notes": notes.isEmpty ? .null : .string(notes)
        ]
        // Graded work keeps its "graded" status; only the submitted switch changes it.
        if submitted != item.isDone {
            patch["status"] = .string(submitted ? "submitted" : "not_started")
            DoneTimes.set(submitted ? .now : nil, for: item.id)
        }
        store.update("assignments", id: item.id, patch)
    }
}

// MARK: - Exam

struct ExamEditor: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let exam: ExamItem

    @State private var title = ""
    @State private var courseID: String?
    @State private var day = Date.now
    @State private var hasTime = false
    @State private var notes = ""

    private var current: ExamItem { store.exams.first { $0.id == exam.id } ?? exam }

    var body: some View {
        let days = DataStore.distance(current.examDate, from: DayKey.today)
        let sessions = store.events.filter { $0.isPlanned && $0.eventDate >= DayKey.today && $0.eventDate <= current.examDate }
        EditorFrame(title: "Exam", canSave: !title.trimmingCharacters(in: .whitespaces).isEmpty, onSave: save) {
            Section {
                TextField("Title", text: $title)
                ClassPicker(courseID: $courseID)
            }
            Section {
                DatePicker("Day", selection: $day, displayedComponents: .date)
                Toggle("Time", isOn: $hasTime.animation()).tint(palette.toggle)
                if hasTime { DatePicker("Starts", selection: $day, displayedComponents: .hourAndMinute) }
                if days >= 0 { LabeledContent("Countdown", value: days == 0 ? "Today" : "\(days) day\(days == 1 ? "" : "s")") }
                if let score = current.score { LabeledContent("Score", value: "\(DataStore.number(score))%") }
            } footer: {
                if current.isImported {
                    Text("Imported from Canvas. What you change here stays changed, even after the next sync.")
                }
            }
            if !sessions.isEmpty {
                Section {
                    ForEach(sessions) { session in
                        LabeledContent(session.title, value: DayKey.relativeLabel(session.eventDate)
                                       + (DayKey.minutes(session.startTime).map { ", \(DayKey.timeLabel($0))" } ?? ""))
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    store.remove("events", id: session.id, name: session.title)
                                }
                            }
                    }
                } header: {
                    Text("Study sessions")
                } footer: {
                    Text("Planned by DayBoard. Tap one on your timeline to move it or change how long it is. Swipe to remove one; it won't be planned again.")
                }
            }
            Section("Notes") {
                TextField("Add notes", text: $notes, axis: .vertical).lineLimit(3...8)
            }
            RemoveSection(
                title: current.isImported ? "Hide exam" : "Delete exam",
                footer: current.isImported ? "Imported from Canvas. It's hidden instead of deleted so the next sync doesn't bring it back." : nil
            ) {
                store.remove("exams", id: current.id, name: current.title)
                dismiss()
            }
        }
        .onAppear {
            let item = current
            title = item.title
            courseID = item.courseId
            hasTime = item.examTime != nil
            day = DayKey.dateTime(item.examDate, item.examTime)
            notes = item.notes ?? ""
        }
    }

    private func save() {
        store.update("exams", id: current.id, [
            "title": .string(title.trimmingCharacters(in: .whitespaces)),
            "course_id": courseID.map { .string($0) } ?? .null,
            "exam_date": .string(DayKey.key(day)),
            "exam_time": hasTime ? .string(NewItem.timeKey(day)) : .null,
            "notes": notes.isEmpty ? .null : .string(notes)
        ])
    }
}

// MARK: - Class

/// Edits a class, or adds a new one when `course` is nil (from the School screen).
struct ClassEditor: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    var course: CourseItem? = nil

    /// Saved in English like the web writes them ("Mon, Wed"), whatever the phone's language.
    static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    @State private var name = ""
    @State private var code = ""
    @State private var days: Set<Int> = []
    @State private var hasTime = true
    @State private var start = Date.now
    @State private var end = Date.now
    @State private var room = ""
    @State private var tone: Tone = .teal

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !code.trimmingCharacters(in: .whitespaces).isEmpty && (!hasTime || end > start)
    }

    var body: some View {
        EditorFrame(title: course == nil ? "New class" : "Class", canSave: canSave, onSave: save) {
            Section {
                TextField("Name", text: $name)
                TextField("Code, like CS 210", text: $code)
                    .textInputAutocapitalization(.characters)
                TextField("Room", text: $room)
            }
            Section {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { index in
                        let isOn = days.contains(index)
                        Button {
                            Haptics.select()
                            if isOn { days.remove(index) } else { days.insert(index) }
                        } label: {
                            Text(Self.dayNames[index].prefix(2))
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .foregroundStyle(isOn ? Color.onBrand : .primary)
                                .background(isOn ? Color.primary : Color.track, in: .rect(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Calendar.current.weekdaySymbols[index])
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
                Toggle("Set times", isOn: $hasTime.animation()).tint(palette.toggle)
                if hasTime {
                    DatePicker("Starts", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("Ends", selection: $end, displayedComponents: .hourAndMinute)
                }
            } header: {
                Text("When it meets")
            } footer: {
                if hasTime && end <= start { Text("The class has to end after it starts.") }
            }
            Section("Colour") {
                HStack(spacing: 12) {
                    ForEach(Tone.courseTones, id: \.self) { option in
                        Button {
                            Haptics.select()
                            tone = option
                        } label: {
                            Circle()
                                .fill(palette.color(option))
                                .frame(width: 34, height: 34)
                                .overlay {
                                    if option == tone {
                                        Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(palette.on(option))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.rawValue.capitalized)
                        .accessibilityAddTraits(option == tone ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            }
            if let course {
                RemoveSection(title: "Delete class", footer: "Removes the class from your schedule on every device.") {
                    store.remove("courses", id: course.id, name: course.name)
                    dismiss()
                }
            }
        }
        .onAppear {
            guard let course else {
                // A new class: Mon and Wed, 10:00 to 11:15, in the next unused colour.
                days = [1, 3]
                start = DayKey.dateTime(DayKey.today, "10:00")
                end = DayKey.dateTime(DayKey.today, "11:15")
                tone = Tone.courseTones[store.courses.count % Tone.courseTones.count]
                return
            }
            name = course.name
            code = course.code
            days = Set(course.weekdays)
            hasTime = course.startTime != nil && course.endTime != nil
            start = DayKey.dateTime(DayKey.today, course.startTime ?? "10:00")
            end = DayKey.dateTime(DayKey.today, course.endTime ?? "11:15")
            room = course.room ?? ""
            tone = store.tone(of: course)
        }
    }

    private func save() {
        let row: Backend.Row = [
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "code": .string(code.trimmingCharacters(in: .whitespaces)),
            "days": days.isEmpty ? .null : .string(days.sorted().map { Self.dayNames[$0] }.joined(separator: ", ")),
            "start_time": hasTime ? .string(NewItem.timeKey(start)) : .null,
            "end_time": hasTime ? .string(NewItem.timeKey(end)) : .null,
            "room": room.trimmingCharacters(in: .whitespaces).isEmpty ? .null : .string(room.trimmingCharacters(in: .whitespaces)),
            "color": .string(tone.rawValue)
        ]
        if let course {
            store.update("courses", id: course.id, row)
        } else {
            let added = self.name.trimmingCharacters(in: .whitespaces)
            Task {
                do {
                    try await store.insert("courses", row)
                    store.show(message: "Added \(added).")
                } catch {
                    store.show(error: "Couldn't add that class. Try again.")
                }
            }
        }
    }
}
