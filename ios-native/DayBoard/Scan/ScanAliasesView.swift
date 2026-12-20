import SwiftUI

/// The course names Smart Scan remembered. Each can be linked to another course or forgotten.
struct ScanAliasesView: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var entries: [ScanAliases.Entry] = []
    @State private var confirmForgetAll = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(entries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("“\(entry.name)”")
                                Text(courseName(entry.courseID)).font(.footnote).foregroundStyle(Color.ink2)
                            }
                            Spacer()
                            Menu {
                                ForEach(store.courses) { course in
                                    Button([course.name, course.code].filter { !$0.isEmpty }.joined(separator: " · ")) {
                                        ScanAliases.relink(entry.key, to: course.id, userID: store.userID)
                                        reload()
                                    }
                                }
                            } label: {
                                Text("Change").font(.subheadline.weight(.semibold))
                            }
                            .accessibilityLabel("Change the course for \(entry.name)")
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .onDelete { offsets in
                        for i in offsets { ScanAliases.remove(entries[i].key, userID: store.userID) }
                        reload()
                    }
                } header: {
                    if entries.isEmpty { Text("No course names remembered") }
                } footer: {
                    Text("Smart Scan uses these to recognise your courses. They're kept only on this iPhone and never uploaded. Swipe to forget one.")
                }
                if !entries.isEmpty {
                    Section {
                        Button("Forget all", role: .destructive) { confirmForgetAll = true }
                    }
                }
            }
            .navigationTitle("Course names")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Forget all remembered course names?", isPresented: $confirmForgetAll, titleVisibility: .visible) {
                Button("Forget all", role: .destructive) {
                    for entry in entries { ScanAliases.remove(entry.key, userID: store.userID) }
                    reload()
                }
            }
            .onAppear(perform: reload)
        }
    }

    private func reload() { entries = ScanAliases.load(store.userID).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending } }

    private func courseName(_ id: String) -> String {
        guard let course = store.courses.first(where: { $0.id == id }) else { return "A course that was removed" }
        return [course.code, course.name].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
