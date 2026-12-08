import SwiftUI

/// Notes (web components/pages/notes.tsx): search, category chips, pinned first, and an editor
/// that saves as you type.
struct NotesView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @State private var query = ""
    @State private var category = "All"
    @State private var path: NoteItem?

    private var categories: [String] {
        var seen: [String] = ["All"]
        for note in store.notes { let c = note.category ?? "Quick"; if !seen.contains(c) { seen.append(c) } }
        return seen
    }

    private var shown: [NoteItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.notes
            .filter { category == "All" || ($0.category ?? "Quick") == category }
            .filter { q.isEmpty || "\($0.title) \($0.content ?? "")".lowercased().contains(q) }
            .sorted { a, b in
                if (a.pinned == true) != (b.pinned == true) { return a.pinned == true }
                return (a.updatedAt ?? "") > (b.updatedAt ?? "")
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if categories.count > 2 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.self) { entry in
                                Button { withAnimation(.snappy) { category = entry } } label: {
                                    Chip(text: entry == "All" ? "All \(store.notes.count)" : entry, tone: category == entry ? .accent : .neutral)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if store.notes.isEmpty {
                    EmptyCard(icon: "doc.text", title: "No notes yet", message: "Lecture notes, ideas, lists. The assistant can summarise them or quiz you.", action: ("New note", { newNote() }))
                } else if shown.isEmpty {
                    Text("No notes match \u{201C}\(query)\u{201D}.").foregroundStyle(Color.ink2).frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(shown) { note in
                            NavigationLink { NoteEditor(noteID: note.id) } label: { card(note) }
                                .buttonStyle(PressableStyle())
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Backdrop(style: store.backdrop, wallpaper: store.wallpaper))
        .navigationTitle("Notes")
        .searchable(text: $query, prompt: "Search notes")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { newNote() } label: { Label("New note", systemImage: "square.and.pencil") }
            }
        }
        .navigationDestination(item: $path) { note in NoteEditor(noteID: note.id) }
    }

    private func card(_ note: NoteItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(note.title.isEmpty ? "Untitled note" : note.title).font(.headline).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if note.pinned == true { Image(systemName: "pin.fill").font(.caption).foregroundStyle(palette.accent) }
            }
            Text(note.content?.isEmpty == false ? note.content! : "Empty")
                .font(.subheadline).foregroundStyle(Color.ink2).lineLimit(5).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack {
                Chip(text: note.category ?? "Quick", tone: tone(note.category))
                Spacer()
                if let updated = note.updatedAt.flatMap { FocusHistory.parse($0) } {
                    Text(updated, format: .relative(presentation: .named)).font(.caption2).foregroundStyle(Color.ink3).lineLimit(1)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(note.pinned == true ? palette.accentLine : Color.line))
    }

    private func tone(_ category: String?) -> Tone {
        guard let course = store.courses.first(where: { $0.name == category }) else { return .neutral }
        return store.tone(of: course)
    }

    private func newNote() {
        Task {
            do {
                try await store.insert("notes", ["title": .string(""), "content": .string(""), "pinned": .bool(false),
                                                 "category": .string(category == "All" ? "Quick" : category)])
                path = store.notes.first
            } catch { store.show(error: "Couldn't create a note.") }
        }
    }
}

/// Edits one note. Saves 0.7 s after you stop typing, like the web.
struct NoteEditor: View {
    @Environment(DataStore.self) private var store
    @Environment(Router.self) private var router
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    let noteID: String
    @State private var title = ""
    @State private var content = ""
    @State private var loaded = false
    @State private var saveTask: Task<Void, Never>?
    @State private var makingTasks = false

    private var note: NoteItem? { store.notes.first { $0.id == noteID } }
    private var categories: [String] {
        var list = ["Quick"] + store.courses.map(\.name)
        if let current = note?.category, !list.contains(current) { list.append(current) }
        return list
    }
    /// Lines that look like to-dos ("- buy milk", "• read ch. 4", "[ ] email prof").
    private var todoLines: [String] {
        content.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.compactMap { line in
            for prefix in ["- [ ] ", "[ ] ", "- ", "• ", "* ", "☐ "] where line.hasPrefix(prefix) {
                let text = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                return text.isEmpty ? nil : text
            }
            return nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Title", text: $title, axis: .vertical)
                    .font(.title2.weight(.bold))
                HStack(spacing: 8) {
                    Menu {
                        ForEach(categories, id: \.self) { entry in
                            Button(entry) { store.update("notes", id: noteID, ["category": .string(entry), "updated_at": .string(Date.now.ISO8601Format())]) }
                        }
                    } label: {
                        Chip(text: note?.category ?? "Quick", tone: .accent, icon: "folder")
                    }
                    if let updated = note?.updatedAt.flatMap { FocusHistory.parse($0) } {
                        Text("Edited \(updated.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(Color.ink3)
                    }
                }
                TextField("Start writing…", text: $content, axis: .vertical)
                    .font(.body)
                    .lineSpacing(4)
                    .frame(minHeight: 300, alignment: .topLeading)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.surface)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.update("notes", id: noteID, ["pinned": .bool(!(note?.pinned ?? false))])
                    Haptics.tap()
                } label: { Label(note?.pinned == true ? "Unpin" : "Pin", systemImage: note?.pinned == true ? "pin.fill" : "pin") }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Summarize", systemImage: "text.badge.star") { ask("Summarize my note \u{201C}\(title)\u{201D} in a few bullet points.") }
                    Button("Quiz me", systemImage: "questionmark.bubble") { ask("Quiz me on my note \u{201C}\(title)\u{201D}. Ask one question at a time.") }
                    Button("Turn into tasks (\(todoLines.count))", systemImage: "checklist") { makeTasks() }
                        .disabled(todoLines.isEmpty || makingTasks)
                    ShareLink(item: "\(title)\n\n\(content)")
                    Divider()
                    Button("Delete note", systemImage: "trash", role: .destructive) {
                        saveTask?.cancel()
                        store.remove("notes", id: noteID, name: title.isEmpty ? "note" : title)
                        dismiss()
                    }
                } label: { Label("More", systemImage: "ellipsis") }
            }
        }
        .onAppear {
            guard !loaded, let note else { return }
            title = note.title
            content = note.content ?? ""
            loaded = true
        }
        .onChange(of: title) { scheduleSave() }
        .onChange(of: content) { scheduleSave() }
        .onDisappear { flush() }
    }

    private func scheduleSave() {
        guard loaded else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            flush()
        }
    }

    private func flush() {
        guard loaded, let note, note.title != title || (note.content ?? "") != content else { return }
        store.update("notes", id: noteID, ["title": .string(title), "content": .string(content), "updated_at": .string(Date.now.ISO8601Format())])
    }

    private func ask(_ question: String) {
        flush()
        router.assistantQuestion = question
        router.assistantIncludesNotes = true
        router.morePath = [.assistant]
    }

    private func makeTasks() {
        makingTasks = true
        let lines = todoLines
        Task {
            var added = 0
            for line in lines {
                if (try? await store.insert("tasks", NewItem.task(title: line, due: nil, hasTime: false, priority: "medium").row)) != nil { added += 1 }
            }
            store.show(message: "Added \(added) task\(added == 1 ? "" : "s") from this note")
            Haptics.success()
            makingTasks = false
        }
    }
}
