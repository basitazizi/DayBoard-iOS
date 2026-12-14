import SwiftUI

/// Classes, upcoming exams with a countdown, and assignments still to hand in.
struct SchoolView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(DataStore.self) private var store
    @State private var opened: AgendaEntry?
    @State private var addingClass = false

    var body: some View {
        let today = DayKey.today
        let exams = store.exams.filter { $0.examDate >= today }.sorted { $0.examDate < $1.examDate }
        let open = store.assignments.filter { !$0.isDone }.sorted { ($0.dueDate ?? "9999") < ($1.dueDate ?? "9999") }
        List {
                if store.courses.isEmpty && exams.isEmpty && open.isEmpty {
                    ContentUnavailableView {
                        Label("No classes yet", systemImage: "graduationcap")
                    } description: {
                        Text("Add your classes and they'll show up on your timeline on the days they meet.")
                    } actions: {
                        Button("Add a class", systemImage: "plus") {
                            Haptics.tap()
                            addingClass = true
                        }
                        .buttonStyle(.glassProminent)
                    }
                    .listRowBackground(Color.clear)
                }
                if !exams.isEmpty {
                    Section("Exams") {
                        ForEach(exams) { exam in
                            Button { opened = entry(.exam(exam), exam.title) } label: { examRow(exam) }
                                .buttonStyle(.plain)
                                .swipeActions { removeButton("exams", exam.id, exam.title, exam.isImported) }
                        }
                    }
                }
                if !open.isEmpty {
                    Section("Assignments") {
                        ForEach(open) { item in
                            Button { opened = entry(.assignment(item), item.title) } label: { assignmentRow(item) }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .leading) {
                                    Button("Submitted", systemImage: "checkmark") { store.setAssignmentDone(item, true) }.tint(.gray)
                                }
                                .swipeActions {
                                    removeButton("assignments", item.id, item.title, item.isImported)
                                    Button("Next day", systemImage: "arrow.right") {
                                        withAnimation(.snappy) {
                                            store.moveToNextDay(AgendaEntry(id: item.id, kind: .assignment, source: .assignment(item), title: item.title,
                                                                            start: nil, end: nil, due: nil, allDay: false, detail: "", done: false))
                                        }
                                    }
                                    .tint(.blue)
                                }
                        }
                    }
                }
                if !store.courses.isEmpty {
                    Section("Classes") {
                        ForEach(store.courses) { course in
                            Button { opened = entry(.course(course), course.name) } label: { courseRow(course) }
                                .buttonStyle(.plain)
                                .swipeActions { removeButton("courses", course.id, course.name, false) }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .refreshable { await store.load(userID: auth.userID) }
            .navigationTitle("School")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Add a class", systemImage: "plus") {
                        Haptics.tap()
                        addingClass = true
                    }
                }
            }
            .sheet(item: $opened) { EntryDetailSheet(entry: $0) }
            .sheet(isPresented: $addingClass) { ClassEditor().modifier(LookAndFeel()) }
    }

    private func entry(_ source: AgendaEntry.Source, _ title: String) -> AgendaEntry {
        AgendaEntry(id: UUID().uuidString, kind: .exam, source: source, title: title, start: nil, end: nil, due: nil, allDay: false, detail: "", done: false)
    }

    private func removeButton(_ table: String, _ id: String, _ name: String, _ imported: Bool) -> some View {
        Button(role: .destructive) {
            withAnimation { store.remove(table, id: id, name: name) }
        } label: {
            Label(imported ? "Hide" : "Delete", systemImage: imported ? "eye.slash" : "trash")
        }
    }

    private func examRow(_ exam: ExamItem) -> some View {
        let days = DataStore.distance(exam.examDate, from: DayKey.today)
        return HStack(spacing: 12) {
            VStack(spacing: 0) {
                Text(days == 0 ? "TODAY" : "\(days)").font(days == 0 ? .caption.bold() : .title3.bold())
                if days > 0 { Text(days == 1 ? "day" : "days").font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(width: 48, height: 48)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(exam.title).font(.body.weight(.medium)).lineLimit(2)
                Text([store.course(exam.courseId)?.name, DayKey.relativeLabel(exam.examDate)].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private func assignmentRow(_ item: AssignmentItem) -> some View {
        let label = DataStore.dueLabel(item.dueDate, item.dueTime, today: DayKey.today)
        let late = item.dueDate.map { $0 < DayKey.today } ?? false
        return HStack(spacing: 12) {
            Image(systemName: "doc.text")
                .font(.subheadline.weight(.semibold))
                .frame(width: 30, height: 30)
                .background(Color(.tertiarySystemFill), in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.body.weight(.medium)).lineLimit(2)
                Text([label, store.course(item.courseId)?.name].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(late ? Color.red : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }

    private func courseRow(_ course: CourseItem) -> some View {
        HStack(spacing: 12) {
            Text(course.code.replacingOccurrences(of: " ", with: "\n"))
                .font(.caption2.weight(.bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .padding(4)
                .frame(width: 48, height: 48)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(course.name).font(.body.weight(.medium)).lineLimit(2)
                let time = DayKey.minutes(course.startTime).map { DayKey.timeLabel($0) }
                Text([course.days?.nonEmpty, time, course.room?.nonEmpty].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
    }
}
