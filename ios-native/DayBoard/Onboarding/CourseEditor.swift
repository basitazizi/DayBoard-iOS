import SwiftUI

/// Add or change one class: code, name, days, times and colour.
struct CourseEditor: View {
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
