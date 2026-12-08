import SwiftUI

/// Finds anything by name: tasks, events, classes, assignments, exams, habits and notes.
struct SearchView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var opened: AgendaEntry?

    private struct Hit: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let entry: AgendaEntry?
    }

    private var hits: [Hit] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        func matches(_ values: String?...) -> Bool { values.contains { $0?.lowercased().contains(q) == true } }
        func entry(_ source: AgendaEntry.Source, _ title: String) -> AgendaEntry {
            AgendaEntry(id: UUID().uuidString, kind: .event, source: source, title: title, start: nil, end: nil, due: nil, allDay: false, detail: "", done: false)
        }
        var result: [Hit] = []
        for t in store.tasks where matches(t.title, t.description) {
            result.append(Hit(id: "t\(t.id)", icon: t.isDone ? "checkmark.circle.fill" : "circle", title: t.title,
                              detail: "Task · " + DataStore.dueLabel(t.dueDate, t.dueTime, today: DayKey.today), entry: entry(.task(t), t.title)))
        }
        for e in store.events where matches(e.title, e.location, e.description) {
            result.append(Hit(id: "e\(e.id)", icon: e.isPlanned ? "book.closed" : "calendar", title: e.title,
                              detail: (e.isPlanned ? "Study session · " : "Event · ") + DayKey.relativeLabel(e.eventDate), entry: entry(.event(e), e.title)))
        }
        for c in store.courses where matches(c.name, c.code, c.room) {
            result.append(Hit(id: "c\(c.id)", icon: "graduationcap", title: c.name, detail: "Class · \(c.code)", entry: entry(.course(c), c.name)))
        }
        for a in store.assignments where matches(a.title) {
            result.append(Hit(id: "a\(a.id)", icon: "doc.text", title: a.title,
                              detail: "Assignment · " + DataStore.dueLabel(a.dueDate, a.dueTime, today: DayKey.today), entry: entry(.assignment(a), a.title)))
        }
        for x in store.exams where matches(x.title) {
            result.append(Hit(id: "x\(x.id)", icon: "pencil.and.list.clipboard", title: x.title,
                              detail: "Exam · " + DayKey.relativeLabel(x.examDate), entry: entry(.exam(x), x.title)))
        }
        for h in store.habits where matches(h.name) {
            result.append(Hit(id: "h\(h.id)", icon: h.symbol, title: h.name, detail: "Habit", entry: nil))
        }
        for n in store.notes where matches(n.title, n.content) {
            result.append(Hit(id: "n\(n.id)", icon: "note.text", title: n.title, detail: "Note · " + (n.content?.nonEmpty ?? ""), entry: nil))
        }
        return result
    }

    var body: some View {
        NavigationStack {
            List(hits) { hit in
                Button {
                    if let entry = hit.entry { opened = entry }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: hit.icon)
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 30, height: 30)
                            .background(Color(.tertiarySystemFill), in: .circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hit.title).font(.body.weight(.medium)).lineLimit(1)
                            Text(hit.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if query.isEmpty {
                    ContentUnavailableView("Search DayBoard", systemImage: "magnifyingglass",
                                           description: Text("Tasks, events, classes, exams, habits and notes."))
                } else if hits.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .sheet(item: $opened) { EntryDetailSheet(entry: $0) }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Tasks, classes, notes")
    }
}
