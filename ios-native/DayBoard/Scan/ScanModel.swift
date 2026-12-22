import Foundation
import CoreGraphics
import Observation

/// One Smart Scan, from picking a picture to saving. Only one scan runs at a time, and the picture and
/// recognised text live only in this object: they are dropped when the scan ends or the sheet closes.
@Observable
final class ScanModel {
    enum Step: Equatable { case choose, prepare, reading, fix, review, done }

    /// What pressing the bottom button does with one item.
    enum Decision: Equatable { case add, update, skip }

    private(set) var step: Step = .choose
    /// The working copy being scanned: already checked, shrunk, and cropped or turned by the person.
    private(set) var image: CGImage?
    private(set) var items: [ScheduleItem] = []
    private(set) var reviews: [UUID: ScanReview] = [:]
    private(set) var decisions: [UUID: Decision] = [:]
    private(set) var conflicts: [UUID: String] = [:]
    private(set) var layout: ScheduleParser.Layout = .none
    /// People on a rota, and whose shifts are being added.
    private(set) var groups: [String] = []
    private(set) var chosenGroup: String?
    private(set) var message: String?
    private(set) var firstRun = false
    private(set) var saving = false
    /// Everything this scan has saved or changed so far (over retries), for Undo import.
    private(set) var imported = DataStore.ScanImport()
    private(set) var attempts = 0

    /// What was read, for the person to correct when no dates were found, or what they typed instead.
    var text = ""
    /// The text screen was opened to type, not to correct a picture.
    private(set) var typing = false
    /// Items that only showed a weekday, and the Monday of the week the person said they're for.
    private(set) var weekItems: Set<UUID> = []
    private(set) var chosenWeek: String?
    /// What this scan added, for the last screen.
    private(set) var added: [ScheduleItem] = []

    @ObservationIgnored private var work: Task<Void, Never>?
    private static var scansThisLaunch = 0

    // MARK: Picture

    func use(fileData data: Data) {
        do {
            image = try ImageGate.prepare(data)
            message = nil
            step = .prepare
        } catch let failure as ImageGate.Failure {
            message = failure.message
        } catch {
            message = ImageGate.Failure.unreadable.message
        }
    }

    func use(cameraImage: CGImage) {
        image = ImageGate.shrink(cameraImage)
        message = nil
        step = .prepare
    }

    func rotate() {
        guard let image, let turned = ImageGate.rotateClockwise(image) else { return }
        self.image = turned
    }

    func crop(to rect: CGRect) {
        guard let image, let cut = ImageGate.crop(image, to: rect) else { return }
        self.image = cut
    }

    /// Back to the start, dropping the picture and anything read from it.
    func startOver() {
        work?.cancel()
        image = nil
        items = []
        reviews = [:]
        decisions = [:]
        conflicts = [:]
        groups = []
        chosenGroup = nil
        message = nil
        text = ""
        typing = false
        weekItems = []
        chosenWeek = nil
        step = .choose
    }

    /// Another scan after a finished one. What the last one added stays added.
    func scanAnother() {
        startOver()
        imported = DataStore.ScanImport()
        attempts = 0
        added = []
    }

    // MARK: Typing or correcting the text

    func startTyping() {
        text = ""
        typing = true
        message = nil
        step = .fix
    }

    /// Looks for dates in the text on screen. It's read here on the phone, like a picture's.
    func readText(store: DataStore) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard text.count <= ScanLimits.maxCharacters else {
            message = "That's too much text at once. Keep just the part with the dates."
            Haptics.warning()
            return
        }
        let result = ScheduleParser(today: .now).parse(ScanDocument(typed: text))
        guard !result.items.isEmpty else {
            message = "Still no dates found. Write each thing on its own line, like \u{201C}Biology exam Jan 14, 9 AM\u{201D}."
            Haptics.warning()
            return
        }
        message = nil
        show(result, store: store)
    }

    // MARK: Reading

    func read(store: DataStore) {
        guard let image, work == nil else { return }
        step = .reading
        message = nil
        firstRun = Self.scansThisLaunch == 0
        Self.scansThisLaunch += 1
        let languages = Locale.preferredLanguages.prefix(3).map { Locale.Language(identifier: $0) }
        work = Task {
            defer { work = nil }
            do {
                let doc = try await Task.detached(priority: .userInitiated) {
                    try await Recognizer.read(image, languages: Array(languages))
                }.value
                try Task.checkCancellation()
                let result = ScheduleParser(today: .now).parse(doc)
                guard !result.items.isEmpty else {
                    text = doc.plainText
                    typing = false
                    step = .fix
                    Haptics.warning()
                    return
                }
                show(result, store: store)
            } catch is CancellationError {
                step = .prepare
            } catch let failure as Recognizer.Failure {
                message = failure.message
                step = .prepare
            } catch {
                message = "This image couldn't be read. Try a clearer picture."
                step = .prepare
            }
        }
    }

    func cancelReading() {
        work?.cancel()
        work = nil
        step = .prepare
    }

    private func show(_ result: ScheduleParser.Result, store: DataStore) {
        layout = result.layout
        items = result.items
        groups = result.groups
        chosenGroup = nil
        weekItems = Set(items.filter { $0.doubts.contains(.guessedWeek) }.map(\.id))
        chosenWeek = nil
        recheck(store: store, resetting: Set(items.map(\.id)))
        Haptics.success()
        step = .review
    }

    // MARK: Matching

    /// Compares every item with the board again (after an edit or a course choice). Items in `resetting`
    /// get the default choice for their group; everyone else keeps what the person chose.
    private func recheck(store: DataStore, resetting: Set<UUID>) {
        let matcher = ScanMatcher(board: store.scanBoard(for: items))
        reviews = matcher.review(items)
        conflicts = Dictionary(uniqueKeysWithValues: items.compactMap { item in
            guard reviews[item.id]?.group != .alreadyAdded,
                  let text = store.scanConflict(with: item, ignoring: reviews[item.id]?.existing?.id) else { return nil }
            return (item.id, text)
        })
        for item in items where resetting.contains(item.id) || decisions[item.id] == nil {
            decisions[item.id] = defaultDecision(item)
        }
        for item in items where !canAdd(item) && decisions[item.id] == .add { decisions[item.id] = .skip }
    }

    /// Only valid new items start ticked; updates, look-alikes and anything uncertain wait for the person.
    private func defaultDecision(_ item: ScheduleItem) -> Decision {
        guard item.group == nil || item.group == chosenGroup, let review = reviews[item.id] else { return .skip }
        return review.group == .newItem && canAdd(item) && conflicts[item.id] == nil ? .add : .skip
    }

    func review(_ item: ScheduleItem) -> ScanReview { reviews[item.id] ?? ScanReview() }

    /// Complete, and with any course question answered.
    func canAdd(_ item: ScheduleItem) -> Bool {
        item.isComplete && !(reviews[item.id]?.needsCourseChoice ?? false)
    }

    // MARK: Review

    /// The items on screen: on a rota with several people, only the chosen person's.
    var visibleItems: [ScheduleItem] {
        guard !groups.isEmpty else { return items }
        guard let chosenGroup else { return [] }
        return items.filter { $0.group == chosenGroup }
    }

    func items(in group: ScanReview.Group) -> [ScheduleItem] {
        visibleItems.filter { review($0).group == group }
    }

    var addCount: Int { visibleItems.filter { decisions[$0.id] == .add && canAdd($0) }.count }
    var updateCount: Int { visibleItems.filter { decisions[$0.id] == .update && review($0).existing != nil }.count }

    func decision(_ item: ScheduleItem) -> Decision { decisions[item.id] ?? .skip }

    func choose(group: String, store: DataStore) {
        chosenGroup = group
        recheck(store: store, resetting: Set(items.map(\.id)))
        Haptics.select()
    }

    func set(_ decision: Decision, for item: ScheduleItem) {
        if decision == .add, !canAdd(item) { return }
        if decision == .update, review(item).existing == nil || review(item).changes.isEmpty { return }
        decisions[item.id] = decision
        Haptics.select()
    }

    func toggle(_ item: ScheduleItem) {
        set(decision(item) == .add ? .skip : .add, for: item)
    }

    /// What Select all ticks: items that can be added and whose day and time are certain (not updates or look-alikes).
    var selectable: [ScheduleItem] {
        visibleItems.filter { canAdd($0) && $0.isSureOfTime && [.newItem, .needsReview].contains(review($0).group) }
    }

    func selectAllValid() {
        for item in selectable { decisions[item.id] = .add }
        Haptics.select()
    }

    var allSelected: Bool { !selectable.isEmpty && selectable.allSatisfy { decision($0) == .add } }

    func deselectAll() {
        for item in visibleItems { decisions[item.id] = .skip }
        Haptics.select()
    }

    func remove(_ item: ScheduleItem, store: DataStore) {
        items.removeAll { $0.id == item.id }
        decisions[item.id] = nil
        recheck(store: store, resetting: [])
    }

    /// An edit from the person. What they confirmed is no longer a doubt.
    func update(_ item: ScheduleItem, store: DataStore) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var edited = item
        edited.doubts = []
        items[index] = edited
        // They set the date themselves, so picking a week no longer moves it.
        weekItems.remove(edited.id)
        rememberCourse(for: edited, store: store)
        recheck(store: store, resetting: [])
        // Editing counts as checking it: tick it if it can be added and isn't already on the board.
        if canAdd(edited), review(edited).group != .alreadyAdded, review(edited).group != .possibleUpdate { decisions[edited.id] = .add }
    }

    /// A quick answer to one question on a card. Anything else that's unsure about it still needs a look.
    func answer(_ item: ScheduleItem, store: DataStore) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
        recheck(store: store, resetting: [])
        if review(item).group == .newItem, canAdd(item), conflicts[item.id] == nil { decisions[item.id] = .add }
        Haptics.select()
    }

    /// Items on screen that only showed a weekday.
    var needsWeek: Bool { visibleItems.contains { weekItems.contains($0.id) } }

    /// Puts everything that only showed a weekday into the week the person picked.
    func choose(week monday: String, store: DataStore) {
        chosenWeek = monday
        for index in items.indices where weekItems.contains(items[index].id) { items[index] = items[index].moved(toWeekOf: monday) }
        recheck(store: store, resetting: weekItems)
        Haptics.select()
    }

    /// The person picked the course ("" for none). The name on the page is remembered for next time.
    func pickCourse(_ courseID: String, for item: ScheduleItem, store: DataStore) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].courseID = courseID
        rememberCourse(for: items[index], store: store)
        recheck(store: store, resetting: [])
        let picked = items[index]
        if canAdd(picked), review(picked).group == .newItem || review(picked).group == .needsReview { decisions[picked.id] = .add }
        Haptics.select()
    }

    private func rememberCourse(for item: ScheduleItem, store: DataStore) {
        guard let courseID = item.courseID, !courseID.isEmpty else { return }
        let name = item.kind == .classItem ? item.title : item.courseLabel
        guard !name.isEmpty else { return }
        if item.kind != .classItem, MatchText.tokens(MatchText.withoutCode(name)).isEmpty {
            // Just a code ("BIO 101"). Worth remembering only when more than one course has it.
            guard let code = MatchText.canonicalCode(name),
                  store.courses.filter({ MatchText.canonicalCode($0.code) == code }).count > 1 else { return }
            ScanAliases.remember(MatchText.spacedCode(code), courseID: courseID, userID: store.userID)
            return
        }
        ScanAliases.remember(name, courseID: courseID, userID: store.userID)
    }

    // MARK: Saving

    /// The ticked new items, for first-run setup (nothing is saved here).
    var confirmedItems: [ScheduleItem] { visibleItems.filter { decisions[$0.id] == .add && canAdd($0) } }

    func save(store: DataStore) async {
        guard !saving else { return }
        let adds = visibleItems.filter { decisions[$0.id] == .add && canAdd($0) }
            .map { item -> (ScheduleItem, String?) in (item, item.courseID ?? review(item).course.courseID) }
        let updates = visibleItems.filter { decisions[$0.id] == .update }.map { ($0, review($0)) }
        guard !adds.isEmpty || !updates.isEmpty else { return }
        guard adds.count + updates.count <= ScanLimits.maxItemsPerImport else {
            message = "You can add up to \(ScanLimits.maxItemsPerImport) items at a time. Untick a few and try again."
            Haptics.warning()
            return
        }
        saving = true
        defer { saving = false }
        let result = await store.importScan(adds: adds, updates: updates, retry: attempts > 0)
        attempts += 1
        for (table, ids) in result.saved { imported.saved[table, default: []] += ids }
        imported.updated += result.updated
        let doneIDs = Set(result.saved.values.flatMap { $0 })
        let updatedItems = Set(updates.map(\.0.id)).subtracting(result.failed)
        added += adds.map(\.0).filter { doneIDs.contains($0.id.uuidString.lowercased()) }
        items.removeAll { doneIDs.contains($0.id.uuidString.lowercased()) || updatedItems.contains($0.id) }
        if result.failed.isEmpty {
            Haptics.success()
            image = nil          // finished: the picture isn't needed any more
            step = .done
        } else {
            Haptics.warning()
            recheck(store: store, resetting: [])
            let count = result.count
            message = (count > 0 ? "Saved \(count) item\(count == 1 ? "" : "s"). " : "") + (result.errorMessage ?? "Some items couldn't be added.")
        }
    }

    /// Removes only what this scan added, and puts back what it changed.
    func undoImport(store: DataStore) async -> Bool {
        guard imported.count > 0 else { return true }
        let ok = await store.undoScanImport(imported)
        if ok { imported = DataStore.ScanImport() }
        return ok
    }

    deinit {
        work?.cancel()
    }
}
