import SwiftUI

/// The picture at the top, then what was found in four groups — New Items, Possible Updates,
/// Needs Review and Already Added — and one button that does exactly what the cards say.
/// Nothing is saved or changed before that button is pressed.
struct ScanReviewView: View {
    @Environment(DataStore.self) private var store
    @Environment(AuthStore.self) private var auth
    @Environment(\.palette) private var palette
    let model: ScanModel
    /// First-run setup takes the confirmed items instead of saving them (see `ScanFlowView.collect`).
    var collect: (([ScheduleItem]) -> Void)?

    @State private var showPicture = true
    @State private var editing: ScheduleItem?
    @State private var choosingCourse: ScheduleItem?
    @State private var showAlready = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                picture
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(model.visibleItems.isEmpty ? model.items.count : model.visibleItems.count) found")
                            .font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !model.selectable.isEmpty {
                            Button(model.allSelected ? "Deselect all" : "Select all") {
                                if model.allSelected { model.deselectAll() } else { model.selectAllValid() }
                            }
                            .font(.subheadline.weight(.semibold))
                            .tint(palette.accent)
                            .frame(minHeight: 44)
                        }
                    }
                    Text(summary).font(.subheadline).foregroundStyle(Color.ink2)
                }
                if !model.groups.isEmpty { groupPicker }
                if model.needsWeek { WeekQuestion(model: model) }
                section(.newItem, "New", note: nil)
                section(.possibleUpdate, "Possible updates", note: "These look like items you already have, with something changed. Nothing changes unless you choose Update.")
                section(.needsReview, "Needs a look", note: "Check these before adding them.")
                alreadySection
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) { addBar }
        .sheet(item: $editing) { item in
            ScanItemEditor(item: item) { edited in model.update(edited, store: store) }
                .modifier(LookAndFeel())
        }
        .sheet(item: $choosingCourse) { item in
            ScanCoursePicker(item: item, review: model.review(item)) { id in model.pickCourse(id, for: item, store: store) }
                .modifier(LookAndFeel())
        }
    }

    private var summary: String {
        if !model.groups.isEmpty && model.chosenGroup == nil {
            return "We found \(model.items.count) shifts for \(model.groups.count) people. Choose whose shifts to add."
        }
        return "Only what you tick is added."
    }

    @ViewBuilder private func section(_ group: ScanReview.Group, _ title: String, note: String?) -> some View {
        let items = model.items(in: group)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title, count: items.count)
                if let note { Text(note).font(.footnote).foregroundStyle(Color.ink2) }
                ForEach(items) { item in card(item) }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var alreadySection: some View {
        let items = model.items(in: .alreadyAdded)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.snappy) { showAlready.toggle() }
                } label: {
                    HStack {
                        sectionHeader("Already in your calendar", count: items.count)
                        Spacer()
                        Image(systemName: showAlready ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink3)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(showAlready ? "Hides them" : "Shows them")
                Text("These are on your schedule already, so they won't be added again.").font(.footnote).foregroundStyle(Color.ink2)
                if showAlready { ForEach(items) { item in card(item) } }
            }
            .padding(.top, 4)
        }
    }

    private func sectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.headline)
            Text("\(count)")
                .font(.caption.weight(.bold).monospacedDigit())
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Color.track, in: .capsule)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func card(_ item: ScheduleItem) -> some View {
        let review = model.review(item)
        return ScanItemCard(item: item, review: review, decision: model.decision(item), canAdd: model.canAdd(item),
                            conflict: model.conflicts[item.id], course: course(for: item, review: review),
                            onDecide: { model.set($0, for: item) }, onEdit: { editing = item },
                            onChooseCourse: { choosingCourse = item },
                            onAnswer: { model.answer($0, store: store) },
                            asksWeekAbove: model.weekItems.contains(item.id), typed: model.typing,
                            onRemove: { withAnimation(.snappy) { model.remove(item, store: store) } })
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private func course(for item: ScheduleItem, review: ScanReview) -> (name: String, color: Color)? {
        let id = (item.courseID?.isEmpty == false ? item.courseID : nil) ?? review.course.courseID
        guard let id, let index = store.courses.firstIndex(where: { $0.id == id }) else { return nil }
        let course = store.courses[index]
        let tone = Tone(course.color, fallback: Tone.courseTones[index % Tone.courseTones.count])
        return (course.code.isEmpty ? course.name : course.code, palette.color(tone))
    }

    @ViewBuilder private var picture: some View {
        if let image = model.image {
            VStack(alignment: .leading, spacing: 6) {
                if showPicture {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 220)
                        .frame(maxWidth: .infinity)
                        .clipShape(.rect(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.line))
                        .accessibilityLabel("The scanned picture")
                }
                Button(showPicture ? "Hide picture" : "Show picture") { withAnimation(.snappy) { showPicture.toggle() } }
                    .font(.footnote.weight(.semibold))
                    .tint(Color.ink2)
            }
        }
    }

    private var groupPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Whose shifts?").font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.groups, id: \.self) { group in
                        let on = model.chosenGroup == group
                        Button(group) { model.choose(group: group, store: store) }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? palette.onAccent : .primary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(on ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color.track), in: .capsule)
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var buttonTitle: String {
        let adds = model.addCount, updates = model.updateCount
        switch (adds, updates) {
        case (0, 0): return "Select items to add"
        case (_, 0): return "Add \(adds) item\(adds == 1 ? "" : "s")"
        case (0, _): return "Update \(updates) item\(updates == 1 ? "" : "s")"
        default: return "Add \(adds) · Update \(updates)"
        }
    }

    private var addBar: some View {
        let nothing = model.addCount + model.updateCount == 0
        return VStack(spacing: 8) {
            if let message = model.message {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if auth.userID == nil {
                Label(collect == nil ? "Not signed in, so these are saved on this phone only." : "Kept on this phone until you sign in.", systemImage: "iphone")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button {
                if let collect {
                    Haptics.success()
                    collect(model.confirmedItems)
                } else {
                    Task { await model.save(store: store) }
                }
            } label: {
                if model.saving {
                    HStack(spacing: 8) { ProgressView(); Text("Saving…") }
                } else {
                    Text(buttonTitle)
                }
            }
            .buttonStyle(PrimaryButtonStyle(tint: nothing ? Color.ink3 : palette.accent, foreground: palette.onAccent))
            .disabled(nothing || model.saving)
            .accessibilityHint("Only the ticked items are added, and only the updates you chose are made.")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }
}

// MARK: - Which week

/// Asked once when the picture only shows weekdays.
private struct WeekQuestion: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    let model: ScanModel
    @State private var picking = false
    @State private var date = Date.now

    private var thisWeek: String { ScheduleItem.monday(of: DayKey.today) }
    private var nextWeek: String { DayKey.adding(7, to: thisWeek) }
    private var other: String? { model.chosenWeek.flatMap { $0 == thisWeek || $0 == nextWeek ? nil : $0 } }

    private func days(_ monday: String) -> String {
        guard let first = DayKey.date(monday), let last = DayKey.date(DayKey.adding(6, to: monday)) else { return "" }
        return (first..<last).formatted(.interval.month(.abbreviated).day())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Which week are these for?", systemImage: "calendar").font(.headline)
            Text(model.typing ? "You only wrote weekdays." : "The picture only shows weekdays.").font(.footnote).foregroundStyle(Color.ink2)
            choice("This week", days(thisWeek), on: model.chosenWeek == thisWeek) { model.choose(week: thisWeek, store: store) }
            choice("Next week", days(nextWeek), on: model.chosenWeek == nextWeek) { model.choose(week: nextWeek, store: store) }
            choice("Other", other.map(days) ?? "Pick any day in the week", on: other != nil || picking) { withAnimation(.snappy) { picking.toggle() } }
            if picking {
                DatePicker("A day in that week", selection: $date, displayedComponents: .date)
                    .font(.subheadline)
                    .onChange(of: date) { model.choose(week: ScheduleItem.monday(of: DayKey.key(date)), store: store) }
            }
        }
        .padding(14)
        .background(model.chosenWeek == nil ? palette.soft(.amber) : Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.line))
        .animation(.snappy, value: model.chosenWeek)
    }

    private func choice(_ title: String, _ detail: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(on ? palette.accent : Color.ink3)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(detail).font(.footnote).foregroundStyle(Color.ink2)
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - One item

struct ScanItemCard: View {
    @Environment(\.palette) private var palette
    let item: ScheduleItem
    let review: ScanReview
    let decision: ScanModel.Decision
    let canAdd: Bool
    let conflict: String?
    let course: (name: String, color: Color)?
    var onDecide: (ScanModel.Decision) -> Void
    var onEdit: () -> Void
    var onChooseCourse: () -> Void
    var onAnswer: (ScheduleItem) -> Void
    /// The week is asked once, above all the cards.
    var asksWeekAbove = false
    /// Typed by the person, not read from a picture.
    var typed = false
    var onRemove: () -> Void

    private var asksYear: Bool { item.doubts.contains(.guessedYear) && item.date != nil }
    private var asksEnd: Bool { !item.isDeadline && !item.allDay && item.start != nil && item.end == nil }

    /// What to check, apart from what the quick questions below ask.
    private var warnings: [String] {
        item.problems.filter { !(asksEnd && $0 == .missingEnd) }.map(\.message)
            + ScheduleItem.Doubt.allCases.filter { doubt in
                item.doubts.contains(doubt) && doubt.needsCheck && !(doubt == .guessedYear && asksYear) && !(doubt == .guessedWeek && asksWeekAbove)
            }.map { ScanItemCard.message($0) }
            + review.notes + [conflict].compactMap { $0 }
    }

    @ViewBuilder private var questions: some View {
        if asksYear, let year = item.date?.prefix(4) {
            question("Is this \(year)? \(typed ? "You didn't write a year." : "The picture has no year.")") {
                Button("Yes, \(year)") { onAnswer(item.settled(.guessedYear)) }.buttonStyle(AccentButtonStyle(small: true))
                Button("Change", action: onEdit).buttonStyle(SoftButtonStyle(small: true))
            }
        }
        if asksEnd {
            question("No end time shown") {
                Button("1 hour") { onAnswer(item.lasting(minutes: 60)) }.buttonStyle(AccentButtonStyle(small: true))
                Button("Set end", action: onEdit).buttonStyle(SoftButtonStyle(small: true))
            }
        }
    }

    private func question(_ text: String, @ViewBuilder answers: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "questionmark.circle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(palette.color(.amber))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) { answers() }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.soft(.amber), in: .rect(cornerRadius: 12, style: .continuous))
    }

    private var ticked: Bool { decision == .add }
    private var highlighted: Bool { decision != .skip }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                leading
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title.isEmpty ? "Untitled" : item.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(item.title.isEmpty ? Color.ink3 : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(whenText).font(.subheadline).foregroundStyle(Color.ink2)
                    chips
                    if review.group == .alreadyAdded, let existing = review.existing {
                        Label("Already on your schedule as \(existing.title)", systemImage: "checkmark.circle")
                            .font(.caption).foregroundStyle(Color.ink2)
                    }
                    if item.doubts.contains(.assumedYear) {
                        Text(Self.message(.assumedYear)).font(.caption).foregroundStyle(Color.ink2)
                    }
                    ForEach(warnings, id: \.self) { warning in
                        Label(warning, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Button("Edit", systemImage: "pencil", action: onEdit)
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .accessibilityLabel("Edit \(item.title)")
                    Button("Remove", systemImage: "xmark", action: onRemove)
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                        .accessibilityLabel("Remove \(item.title) from the results")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.ink2)
            }
            questions
            if review.needsCourseChoice || (review.course.named && review.course.courseID == nil && item.courseID == nil && item.isDeadline) {
                Button(action: onChooseCourse) {
                    Label("Choose course", systemImage: "books.vertical")
                }
                .buttonStyle(SoftButtonStyle(small: true))
            }
            if review.group == .possibleUpdate {
                if let existing = review.existing {
                    Label("Your item: \(existing.title)\(existing.canvas ? " (Canvas)" : "")", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.ink2)
                }
                changesBox
                updateChoices
            }
            if review.group == .alreadyAdded, review.existing?.hidden != true {
                Button(decision == .add ? "Don't add it" : "Add as separate item") { onDecide(decision == .add ? .skip : .add) }
                    .font(.footnote.weight(.semibold))
                    .tint(palette.accent)
                    .disabled(!canAdd)
            }
        }
        .padding(12)
        .background(Color.surface, in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(highlighted ? palette.accent : Color.line, lineWidth: highlighted ? 1.5 : 1))
        .opacity(review.group == .alreadyAdded && decision == .skip ? 0.75 : 1)
        .animation(.snappy, value: decision)
    }

    @ViewBuilder private var leading: some View {
        if review.group == .possibleUpdate {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.title3.weight(.semibold))
                .foregroundStyle(decision == .update ? palette.accent : Color.ink3)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        } else {
            Button { onDecide(ticked ? .skip : .add) } label: {
                Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(ticked ? palette.accent : canAdd ? Color.ink3 : Color.line)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!canAdd)
            .accessibilityLabel(item.title.isEmpty ? "Untitled item" : item.title)
            .accessibilityValue(ticked ? "Selected" : canAdd ? "Not selected" : "Needs details before it can be added")
            .accessibilityAddTraits(.isToggle)
        }
    }

    private var chips: some View {
        HStack(spacing: 6) {
            Text(kindLabel)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.track, in: .capsule)
            if let course {
                HStack(spacing: 5) {
                    Circle().fill(course.color).frame(width: 8, height: 8)
                    Text(course.name).lineLimit(1)
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(course.color.opacity(0.15), in: .capsule)
                .accessibilityLabel("Course \(course.name)")
            } else if !item.courseCode.isEmpty && item.kind != .classItem {
                Text(item.courseCode).font(.caption).foregroundStyle(Color.ink2)
            }
            if !item.location.isEmpty {
                Label(item.location, systemImage: "mappin").font(.caption).foregroundStyle(Color.ink2).lineLimit(1)
            }
        }
    }

    private var kindLabel: String {
        switch item.kind {
        case .classItem: item.courseCode.isEmpty ? "Class" : "Class · \(item.courseCode)"
        case .assignment: item.assignmentType == "homework" ? "Assignment" : item.assignmentType.capitalized
        case .exam: "Exam"
        case .event: item.category.capitalized
        }
    }

    /// The existing value and the scanned one, side by side.
    private var changesBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(review.changes, id: \.self) { change in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.fieldName(change.field)).font(.caption.weight(.semibold)).foregroundStyle(Color.ink2).frame(width: 64, alignment: .leading)
                    Text(Self.format(change.field, change.old)).font(.caption).strikethrough().foregroundStyle(Color.ink2)
                    Image(systemName: "arrow.right").font(.caption2).foregroundStyle(Color.ink3).accessibilityHidden(true)
                    Text(Self.format(change.field, change.new)).font(.caption.weight(.semibold))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Self.fieldName(change.field)): now \(Self.format(change.field, change.old)), scanned \(Self.format(change.field, change.new))")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.track.opacity(0.6), in: .rect(cornerRadius: 12))
    }

    private var updateChoices: some View {
        Picker("What to do", selection: Binding(get: { decision }, set: { onDecide($0) })) {
            Text("Keep").tag(ScanModel.Decision.skip)
            Text("Update").tag(ScanModel.Decision.update)
            Text("Add new").tag(ScanModel.Decision.add)
        }
        .pickerStyle(.segmented)
        .accessibilityHint("Keep leaves your item as it is. Update changes it to the scanned details. Add new adds this as a separate item.")
    }

    private var whenText: String {
        var parts: [String] = []
        switch item.kind {
        case .event, .assignment, .exam:
            if let date = item.date, let d = DayKey.date(date) {
                // The year is shown whenever it was worked out or isn't this one.
                let inferred = !item.doubts.isDisjoint(with: [.assumedYear, .guessedYear, .guessedMonth]) || date.prefix(4) != DayKey.today.prefix(4)
                let style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
                var text = d.formatted(inferred ? style.year() : style)
                if item.kind == .event, !item.weekdays.isEmpty {
                    let names = Calendar.current.shortWeekdaySymbols
                    text = "Every " + item.weekdays.map { names[$0] }.joined(separator: " & ") + " from " + text
                }
                if let last = item.endDate.flatMap({ DayKey.date($0) }) { text += " – " + last.formatted(style) }
                parts.append(text)
            }
            else { parts.append("No date") }
        case .classItem:
            let names = Calendar.current.shortWeekdaySymbols
            parts.append(item.weekdays.isEmpty ? "No days" : item.weekdays.map { names[$0] }.joined(separator: " & "))
        }
        if item.isDeadline {
            if let start = item.start { parts.append((item.kind == .assignment ? "due " : "") + DayKey.timeLabel(start)) }
        } else if let start = item.start {
            parts.append(item.end.map { "\(DayKey.timeLabel(start)) – \(DayKey.timeLabel($0))" } ?? "from \(DayKey.timeLabel(start))")
        } else {
            parts.append(item.allDay ? "All day" : "No time")
        }
        return parts.joined(separator: " · ")
    }

    static func fieldName(_ field: ScanReview.Change.Field) -> String {
        switch field {
        case .date: "Date"
        case .start: "Time"
        case .end: "Ends"
        case .location: "Place"
        case .days: "Days"
        }
    }

    static func format(_ field: ScanReview.Change.Field, _ value: String) -> String {
        guard !value.isEmpty else { return "None" }
        switch field {
        case .date: return DayKey.date(value).map { $0.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) } ?? value
        case .start, .end: return Int(value).map { DayKey.timeLabel($0) } ?? value
        case .location: return value
        case .days:
            let names = Calendar.current.shortWeekdaySymbols
            return value.split(separator: ",").compactMap { Int($0) }.filter { (0...6).contains($0) }.map { names[$0] }.joined(separator: " & ")
        }
    }

    static func message(_ doubt: ScheduleItem.Doubt) -> String {
        switch doubt {
        case .guessedYear: "The year isn't shown. Check the date."
        case .guessedMonth: "The month isn't shown. Check the date."
        case .ambiguousDate: "This date could be read two ways. Check it."
        case .weekdayMismatch: "The weekday and date don't match."
        case .ambiguousTime: "AM or PM isn't shown. Check the times."
        case .endFromNextRow: "End time taken from the next row. Check it."
        case .overnight: "Ends the next morning."
        case .lowConfidence: "Hard to read. Check the details."
        case .guessedTitle: "The name is a guess. Check it."
        case .relativeDate: "Counted from today. Check the date."
        case .guessedWeek: "Only the weekday is shown. Check that this is the right week."
        case .recurrence: "This looks like it repeats. Check the days and the first date."
        case .severalDays: "Runs over several days. DayBoard adds the first day and notes the last."
        case .assumedYear: "No year shown, so this year is used."
        case .dateFromPosition: "The day number wasn't readable, so the date comes from its place in the calendar. Check it."
        }
    }
}

// MARK: - Choosing the course

struct ScanCoursePicker: View {
    @Environment(DataStore.self) private var store
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let item: ScheduleItem
    let review: ScanReview
    var onPick: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                if !item.courseLabel.isEmpty || item.kind == .classItem {
                    Section {
                        Text("The page says “\(item.kind == .classItem ? item.title : item.courseLabel)”. Your choice is remembered on this iPhone for your next scans.")
                            .font(.footnote).foregroundStyle(Color.ink2)
                    }
                }
                let suggested = store.courses.filter { review.course.candidates.contains($0.id) }
                if !suggested.isEmpty {
                    Section("Best matches") { ForEach(suggested) { row($0) } }
                }
                Section(suggested.isEmpty ? "Your courses" : "All courses") {
                    ForEach(store.courses.filter { !review.course.candidates.contains($0.id) }) { row($0) }
                }
                Section {
                    Button(item.kind == .classItem ? "Add as a new class" : "No course") { onPick(""); dismiss() }
                }
            }
            .navigationTitle("Which course?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func row(_ course: CourseItem) -> some View {
        let index = store.courses.firstIndex(of: course) ?? 0
        let tone = Tone(course.color, fallback: Tone.courseTones[index % Tone.courseTones.count])
        return Button {
            onPick(course.id)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Circle().fill(palette.color(tone)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(course.name.isEmpty ? course.code : course.name).foregroundStyle(.primary)
                    if !course.code.isEmpty && !course.name.isEmpty { Text(course.code).font(.caption).foregroundStyle(Color.ink2) }
                }
            }
        }
    }
}

// MARK: - Editing one item

struct ScanItemEditor: View {
    @Environment(DataStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State var item: ScheduleItem
    var onSave: (ScheduleItem) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $item.title, axis: .vertical)
                    if item.kind == .classItem {
                        TextField("Course code (optional)", text: $item.courseCode)
                    }
                    if item.kind != .assignment {
                        TextField(item.kind == .classItem ? "Room (optional)" : "Location (optional)", text: $item.location)
                    }
                }
                if item.isDeadline {
                    Section("Course") {
                        Picker("Course", selection: Binding(get: { item.courseID ?? "" }, set: { item.courseID = $0 })) {
                            Text("No course").tag("")
                            ForEach(store.courses) { Text($0.name.isEmpty ? $0.code : $0.name).tag($0.id) }
                        }
                    }
                }
                Section(item.kind == .classItem ? "Days" : item.kind == .assignment ? "Due" : "Date") {
                    if item.kind == .classItem { weekdayPicker } else { datePicker }
                }
                Section("Time") {
                    if item.isDeadline {
                        if item.start != nil {
                            timeRow(item.kind == .assignment ? "Due at" : "Starts", minutes: $item.start)
                            Button("No time", role: .destructive) { item.start = nil }
                        } else {
                            timeRow(item.kind == .assignment ? "Due at" : "Starts", minutes: $item.start)
                        }
                    } else {
                        if item.kind == .event { Toggle("All day", isOn: $item.allDay) }
                        if !item.allDay {
                            timeRow("Starts", minutes: $item.start)
                            timeRow("Ends", minutes: $item.end)
                        }
                        if item.overnight { Text("Ends the next morning.").font(.footnote).foregroundStyle(Color.ink2) }
                    }
                }
                if item.kind == .event {
                    Section("Repeats every") { weekdayPicker }
                }
                if item.kind == .assignment {
                    Section("Type") {
                        Picker("Type", selection: $item.assignmentType) {
                            ForEach(AssignmentEditor.types, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                }
                if item.kind == .event {
                    Section("Category") {
                        Picker("Category", selection: $item.category) {
                            ForEach(EventEditor.categories, id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                }
                if !item.problems.isEmpty {
                    Section {
                        ForEach(item.problems, id: \.self) { problem in
                            Label(problem.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        item.title = ScanText.clean(item.title, limit: ScanLimits.maxTitle)
                        item.location = ScanText.clean(item.location, limit: ScanLimits.maxLocation)
                        item.courseCode = ScanText.clean(item.courseCode, limit: 50)
                        onSave(item)
                        dismiss()
                    }
                }
            }
        }
    }

    private var datePicker: some View {
        Group {
            if let key = item.date, let date = DayKey.date(key) {
                DatePicker("Date", selection: Binding(get: { date }, set: { item.date = NewItem.dateKey($0) }), displayedComponents: .date)
            } else {
                Button("Set the date") { item.date = DayKey.today }
            }
        }
    }

    private var weekdayPicker: some View {
        let names = Calendar.current.veryShortWeekdaySymbols
        return HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { day in
                let on = item.weekdays.contains(day)
                Button(names[day]) {
                    if on { item.weekdays.removeAll { $0 == day } } else { item.weekdays = (item.weekdays + [day]).sorted() }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(on ? palette.onAccent : .primary)
                .background(on ? AnyShapeStyle(palette.accent) : AnyShapeStyle(Color.track), in: .circle)
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func timeRow(_ label: String, minutes: Binding<Int?>) -> some View {
        Group {
            if let value = minutes.wrappedValue {
                DatePicker(label, selection: Binding(
                    get: { Calendar.current.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: .now) ?? .now },
                    set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) }),
                    displayedComponents: .hourAndMinute)
            } else {
                HStack {
                    Text(label)
                    Spacer()
                    Button("Set time") { minutes.wrappedValue = item.start.map { $0 + 60 } ?? 9 * 60 }
                }
            }
        }
    }
}
