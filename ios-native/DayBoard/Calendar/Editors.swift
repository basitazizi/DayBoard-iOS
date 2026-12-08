import SwiftUI

/// Opens the right editor for whatever was tapped.
struct EntryDetailSheet: View {
    let entry: AgendaEntry

    var body: some View {
        switch entry.source {
        case let .event(event): EventEditor(event: event)
        case let .task(task): TaskEditor(task: task)
        case let .assignment(item): AssignmentDetail(assignment: item)
        case let .exam(exam): ExamDetail(exam: exam)
        case let .course(course): CourseDetail(course: course)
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
            if let course = store.course(task.courseId) {
                Section { LabeledContent("Class", value: course.name) }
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
        }
    }

    private func save() {
        var patch: Backend.Row = [
            "title": .string(title.trimmingCharacters(in: .whitespaces)),
            "description": .string(notes),
            "due_date": hasDue ? .string(DayKey.key(due)) : .null,
            "due_time": hasDue && hasTime ? .string(NewItem.timeKey(due)) : .null,
            "priority": .string(priority)
        ]
        if done != task.isDone {
            patch["status"] = .string(done ? "completed" : "not_started")
            patch["completed_at"] = done ? .string(Date.now.ISO8601Format()) : .null
        }
        store.update("tasks", id: task.id, patch)
    }
}

// MARK: - School items

struct AssignmentDetail: View {
    @Environment(\.palette) private var palette
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let assignment: AssignmentItem

    var body: some View {
        let current = store.assignments.first { $0.id == assignment.id } ?? assignment
        EditorFrame(title: "Assignment", canSave: true, onSave: nil) {
            Section {
                Text(current.title).font(.headline)
                if let course = store.course(current.courseId) { LabeledContent("Class", value: course.name) }
                LabeledContent("Due", value: DataStore.dueLabel(current.dueDate, current.dueTime, today: DayKey.today))
                if let type = current.assignmentType, type != "other" { LabeledContent("Type", value: type.capitalized) }
                if let weight = current.gradeWeight, weight > 0 { LabeledContent("Weight", value: "\(Int(weight))% of grade") }
            }
            Section {
                Toggle("Submitted", isOn: Binding(get: { current.isDone }, set: { store.setAssignmentDone(current, $0) }))
                    .tint(palette.toggle)
            }
            RemoveSection(
                title: current.isImported ? "Hide assignment" : "Delete assignment",
                footer: current.isImported ? "Imported from Canvas. It's hidden instead of deleted so the next sync doesn't bring it back." : nil
            ) {
                store.remove("assignments", id: current.id, name: current.title)
                dismiss()
            }
        }
    }
}

struct ExamDetail: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let exam: ExamItem

    var body: some View {
        let days = DataStore.distance(exam.examDate, from: DayKey.today)
        let sessions = store.events.filter { $0.isPlanned && $0.eventDate >= DayKey.today && $0.eventDate <= exam.examDate }
        EditorFrame(title: "Exam", canSave: true, onSave: nil) {
            Section {
                Text(exam.title).font(.headline)
                if let course = store.course(exam.courseId) { LabeledContent("Class", value: course.name) }
                LabeledContent("When", value: DayKey.relativeLabel(exam.examDate) + (DayKey.minutes(exam.examTime).map { ", \(DayKey.timeLabel($0))" } ?? ""))
                if days >= 0 { LabeledContent("Countdown", value: days == 0 ? "Today" : "\(days) day\(days == 1 ? "" : "s")") }
                if let score = exam.score { LabeledContent("Score", value: "\(Int(score))%") }
            }
            if !sessions.isEmpty {
                Section {
                    ForEach(sessions) { session in
                        LabeledContent(session.title, value: DayKey.relativeLabel(session.eventDate))
                            .swipeActions {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    store.remove("events", id: session.id, name: session.title)
                                }
                            }
                    }
                } header: {
                    Text("Study sessions")
                } footer: {
                    Text("Planned by DayBoard. Swipe to remove one; it won't be planned again.")
                }
            }
            RemoveSection(
                title: exam.isImported ? "Hide exam" : "Delete exam",
                footer: exam.isImported ? "Imported from Canvas. It's hidden instead of deleted so the next sync doesn't bring it back." : nil
            ) {
                store.remove("exams", id: exam.id, name: exam.title)
                dismiss()
            }
        }
    }
}

struct CourseDetail: View {
    let course: CourseItem

    var body: some View {
        EditorFrame(title: "Class", canSave: true, onSave: nil) {
            Section {
                Text(course.name).font(.headline)
                LabeledContent("Code", value: course.code)
                if let days = course.days?.nonEmpty { LabeledContent("Days", value: days) }
                if let start = DayKey.minutes(course.startTime), let end = DayKey.minutes(course.endTime) {
                    LabeledContent("Time", value: "\(DayKey.timeLabel(start)) – \(DayKey.timeLabel(end))")
                }
                if let room = course.room?.nonEmpty { LabeledContent("Room", value: room) }
            }
        }
    }
}
