import Foundation

/// Persistence for the todo list.
///
/// Writes a plain JSON array to
/// `~/Library/Application Support/todo/todos.json`.
///
/// Design notes:
/// - Written after every mutation, atomically. The dataset is a handful of
///   short strings, so there is nothing to gain from debouncing and a lot to
///   lose: if the app is force-quit the list is never out of date.
/// - A corrupt or unreadable file is moved aside rather than deleted, so a
///   hand-edited or half-written file can never silently destroy your list.
@MainActor
final class TodoStore: ObservableObject {
    @Published private(set) var items: [TodoItem] = []
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var undoStack: [[TodoItem]] = []
    private var redoStack: [[TodoItem]] = []
    private let historyLimit = 100

    private let fileURL: URL

    private let now: () -> Date

    /// Something wrong with the data that the user has to be told about, or
    /// `nil`. The panel draws it; the log alone is somewhere nobody looks.
    var problem: String? { saveProblem ?? loadProblem }

    /// A failure to write. Cleared by the next write that works.
    @Published private var saveProblem: String?
    /// What `load()` found. Stays until dismissed: a later successful save does
    /// not make the old list come back.
    @Published private var loadProblem: String?

    /// Set when an unreadable list could not be moved out of the way. Writing
    /// would then destroy the only copy of it.
    private var savingBlocked = false

    func dismissProblem() {
        saveProblem = nil
        loadProblem = nil
    }

    /// How many daily copies of the list are kept.
    static let backupLimit = 7

    init(fileURL: URL = TodoStore.defaultURL(), now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL
        self.now = now
    }

    // MARK: - Locations

    nonisolated static func directoryURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("todo", isDirectory: true)
    }

    nonisolated static func defaultURL() -> URL {
        directoryURL().appendingPathComponent("todos.json")
    }

    /// Open items first, then completed — and within each group starred tasks
    /// first, then the order the user put them in.
    ///
    /// "The order the user put them in" starts as creation order: an open task
    /// is newest by when you wrote it, a finished one by when you ticked it. A
    /// star overrides only the group, not the group's internal order, so ticking
    /// a starred task still sinks it into the finished group.
    ///
    /// Finished tasks deliberately ignore `sortKey`: reordering is for the work
    /// still ahead, and a done row stays ordered by when it was finished. The
    /// key survives underneath, so unticking one returns it to the place it had
    /// among its siblings rather than to a new place at the top.
    ///
    /// The tie-break matters. Ticking several at once gives them all the same
    /// `completedAt`, and a comparator with nothing to separate them leaves the
    /// order down to the sort's internals — so ⌘A then Space would file the
    /// tasks into the finished group in an arbitrary order and they would appear
    /// to jump around. Falling back to `createdAt` keeps a batch exactly where
    /// it already was, which is what "they got checked, just not in order" is
    /// really describing.
    ///
    /// This is a flat, un-nested list: sub-tasks sit next to their parent and
    /// `visibleRows` is what groups them for display.
    var visibleItems: [TodoItem] {
        items.sorted(by: Self.topLevelOrder)
    }

    /// The order one level of the list is drawn in.
    ///
    /// Open before done, starred before unstarred, then `sortKey` for an open
    /// task and `completedAt` for a finished one.
    ///
    /// `newestFallback` is only for rows that have no sort key at all — a file
    /// written before reordering existed, read by a store that was never
    /// `load()`ed. Top level used to be newest-first, sub-tasks oldest-first,
    /// and that rule is kept so such a list still reads the way it used to.
    private static func displayOrder(
        _ lhs: TodoItem,
        _ rhs: TodoItem,
        newestFallback: Bool
    ) -> Bool {
        if lhs.done != rhs.done { return !lhs.done }
        if lhs.starred != rhs.starred { return lhs.starred }

        if lhs.done {
            let left = lhs.completedAt ?? lhs.createdAt
            let right = rhs.completedAt ?? rhs.createdAt
            if left != right { return left > right }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt > rhs.createdAt }
            return lhs.id.uuidString > rhs.id.uuidString
        }

        switch (lhs.sortKey, rhs.sortKey) {
        case let (left?, right?):
            if left != right { return left < right }
            return lhs.id.uuidString < rhs.id.uuidString
        case (nil, _?):
            // A keyed task is one this build has placed. Keeping every keyed
            // row before every unkeyed one makes the comparison total even for
            // a hand-edited file with one new row in it; `load()` normally
            // removes the mixed state altogether.
            return false
        case (_?, nil):
            return true
        case (nil, nil):
            break
        }

        if lhs.createdAt != rhs.createdAt {
            return newestFallback ? lhs.createdAt > rhs.createdAt : lhs.createdAt < rhs.createdAt
        }
        return newestFallback
            ? lhs.id.uuidString > rhs.id.uuidString
            : lhs.id.uuidString < rhs.id.uuidString
    }

    private static func topLevelOrder(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        displayOrder(lhs, rhs, newestFallback: true)
    }

    private static func childOrder(_ lhs: TodoItem, _ rhs: TodoItem) -> Bool {
        displayOrder(lhs, rhs, newestFallback: false)
    }

    /// Top-level tasks still to do.
    ///
    /// Sub-tasks are counted out. They are steps *inside* a task rather than
    /// tasks of their own, so including them made the footer disagree with the
    /// screen: a list showing eight open rows under one task with three
    /// sub-tasks read "11 open", and there was no way to tell from the number
    /// whether it counted something you could see.
    var openCount: Int {
        items.reduce(0) { $0 + ($1.done || $1.parentID != nil ? 0 : 1) }
    }

    /// Top-level tasks already finished.
    ///
    /// Counted the same way as `openCount` so the two halves of the footer mean
    /// the same thing: how many things, not how many lines.
    var doneCount: Int {
        items.reduce(0) { $0 + ($1.done && $1.parentID == nil ? 1 : 0) }
    }

    // MARK: - Nesting

    /// How deep a sub-task may go.
    ///
    /// Two levels: a task and its sub-tasks. Three was tried and dropped —
    /// with Shift+Enter appending into whatever is highlighted, a third level
    /// is one more thing to think about while writing, and one more indent
    /// eating the width a long title has to wrap into.
    static let maxDepth = 1

    /// A task together with the sub-tasks currently on screen beneath it.
    ///
    /// The tree is rebuilt from the flat list on every read rather than kept
    /// beside it. For a list of tens of items that costs nothing, and it means
    /// the two can never disagree — there is no second copy to go stale after a
    /// delete, a re-sort or an undo.
    struct Branch: Identifiable {
        let item: TodoItem
        let children: [Branch]
        /// 0 for a top-level task, 1 for its sub-tasks, and so on.
        let depth: Int

        var id: UUID { item.id }
    }

    /// The whole list as a tree.
    var branches: [Branch] {
        var childrenOf: [UUID: [TodoItem]] = [:]
        var topLevel: [TodoItem] = []

        for item in items {
            // Promoted to the top when its parent is missing, or when it sits
            // below the depth limit left over from a list written when there
            // were three levels. Losing a task to a dangling pointer — or to a
            // limit that has since moved — is worse than showing it at the
            // wrong level. `effectiveParent` is the one place that decides
            // this, so `rows`, reordering and sort-key migration cannot
            // disagree about which group a task belongs to.
            if let parentID = Self.effectiveParent(of: item, in: items) {
                childrenOf[parentID, default: []].append(item)
            } else {
                topLevel.append(item)
            }
        }

        func build(_ item: TodoItem, depth: Int) -> Branch {
            // At the depth limit a branch has no children to show, and must not
            // be treated as collapsible.
            let kids: [Branch] = depth < Self.maxDepth
                ? (childrenOf[item.id] ?? [])
                    .sorted(by: Self.childOrder)
                    .map { build($0, depth: depth + 1) }
                : []
            return Branch(item: item, children: kids, depth: depth)
        }

        return topLevel.sorted(by: Self.topLevelOrder).map { build($0, depth: 0) }
    }

    /// One row of the list as it is drawn: a task, or the blank row that asks
    /// for the next sub-task under an open branch.
    ///
    /// A row rather than an item because the blank row has no task behind it —
    /// it is a prompt — and the keyboard has to be able to land on it. It lives
    /// here rather than in the view so that "what is on screen" is a rule the
    /// self-test can reach. The view used to build its own copy of this walk,
    /// and the copy the tests asserted was not the one the user saw.
    enum Row: Identifiable {
        case task(Branch)
        case draft(parent: Branch)

        var id: UUID {
            switch self {
            case .task(let branch): return branch.item.id
            case .draft(let parent): return parent.item.id.draftRowID
            }
        }

        var depth: Int {
            switch self {
            case .task(let branch): return branch.depth
            case .draft(let parent): return parent.depth + 1
            }
        }

        /// The task this row belongs to — itself, or the task a blank row would
        /// add a sub-task to.
        var item: TodoItem {
            switch self {
            case .task(let branch): return branch.item
            case .draft(let parent): return parent.item
            }
        }
    }

    /// The rows on screen, in order.
    ///
    /// A closed task contributes itself and nothing else, so navigating never
    /// lands the caret on a row that is not there.
    ///
    /// `openDraftRows` is the set of branches currently showing their blank
    /// sub-task row. It is passed in rather than read from the model because it
    /// is UI state; the walk itself is not, and having two copies of it meant
    /// the assertions and the screen could disagree.
    func rows(openDraftRows: Set<UUID> = []) -> [Row] {
        var out: [Row] = []

        func walk(_ branch: Branch) {
            out.append(.task(branch))
            guard branch.item.expanded else { return }
            branch.children.forEach(walk)
            // The blank row comes last, after everything already saved, so it
            // reads as "the next one" rather than as the first. It belongs to
            // an *opened* task, not to one that happens to have children:
            // opening a task with nothing under it yet is how you ask for a
            // sub-task in the first place, so the row has to be there before
            // there is anything to show. It stops at the depth limit, where
            // there is no deeper level to add.
            if branch.depth < Self.maxDepth, openDraftRows.contains(branch.item.id) {
                out.append(.draft(parent: branch))
            }
        }

        branches.forEach(walk)
        return out
    }

    /// The task branches only, with no blank rows — the shape the arrow keys
    /// and the older assertions want.
    ///
    /// The same walk as `rows(openDraftRows:)`, so the two cannot drift.
    var visibleRows: [Branch] {
        rows().compactMap { row in
            if case .task(let branch) = row { return branch }
            return nil
        }
    }

    /// Whether a task has any sub-tasks at all, open or closed.
    func hasChildren(_ id: UUID) -> Bool {
        items.contains { $0.parentID == id }
    }

    /// Adds a sub-task under `parentID`, refusing past the depth limit.
    @discardableResult
    func addSubtask(_ title: String, under parentID: UUID, reminder: Reminder? = nil) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let parent = items.first(where: { $0.id == parentID }) else { return false }
        guard Self.depth(of: parent, in: items) < Self.maxDepth else { return false }

        let key = nextSortKey(forParent: parentID)
        perform {
            var item = TodoItem(title: trimmed, parentID: parentID, sortKey: key)
            item.reminder = reminder
            items.append(item)
            // Adding under a closed task would look like nothing happened, so
            // open it. Both in one history entry, or undo would leave the
            // sub-task behind with its parent shut.
            if let index = items.firstIndex(where: { $0.id == parentID }) {
                items[index].expanded = true
            }
        }
        return true
    }

    /// Opens or closes a task's sub-tasks, recording the change.
    ///
    /// Deliberately not the path Return and Tab take to open a branch. Those
    /// open one so the caret can drop into a row underneath, and that row is
    /// very likely to be left empty — and "opened a branch, typed nothing, walked
    /// away" is not something the user did, so it must not cost a ⌘Z press.
    /// `openWithoutHistory(id:)` is the other half of that pair: use it when the
    /// open is in service of typing, and this one when the open *is* the change
    /// — the disclosure triangle, which someone pressed on purpose and expects
    /// ⌘Z to take back.
    ///
    /// A task that was never opened becomes "closed" the first time Tab
    /// closes it, which is the same thing as never having been opened again —
    /// so closing one and leaving it is indistinguishable from not having
    /// touched it, and the list goes back to looking flat.
    func setExpanded(_ expanded: Bool, id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        guard items[index].expanded != expanded else { return }
        perform { items[index].expanded = expanded }
    }

    /// Puts "opened" back to "never opened" on a task with nothing under it.
    ///
    /// The single-task spelling, kept because it is what every caller wants and
    /// what the tests read better than. The rule itself, and the reason it is
    /// not an undo step, live on `collapseChildlessParents(_:)`.
    func collapseIfChildless(id: UUID) {
        collapseChildlessParents([id])
    }

    /// Closes every task in `parents` left with nothing under it.
    ///
    /// Deliberately *not* an undo step, for the reason it exists at all: this is
    /// tidying up after a change, not a change of its own. "Looked at a blank row
    /// and walked away" is not something the user did, and "deleted the last
    /// sub-task" is a delete — a history entry here would mean the first ⌘Z after
    /// a delete restored nothing visible and the second was needed to undo it.
    /// `openWithoutHistory(id:)` is careful not to record one either, so the pair
    /// costs nothing at all.
    ///
    /// Returns the ones it closed, so a caller can tell a no-op from a change.
    @discardableResult
    func collapseChildlessParents(_ parents: [UUID]) -> [UUID] {
        var closed: [UUID] = []
        for parent in parents where !closed.contains(parent) {
            guard let index = items.firstIndex(where: { $0.id == parent }) else { continue }
            guard items[index].expanded, !hasChildren(parent) else { continue }
            items[index].expanded = false
            closed.append(parent)
        }
        if !closed.isEmpty { persist() }
        return closed
    }

    /// Opens a branch so the caret can drop into a row under it, *without*
    /// recording a history step.
    ///
    /// The counterpart to `collapseIfChildless`, and for the same reason:
    /// opening a branch to type into it is not a change to the list yet. Leave
    /// the row empty and nothing happened — so nothing may be left in the undo
    /// history either. Otherwise "add a task, Return, Escape" leaves an entry
    /// in the stack identical to the state before it, and the ⌘Z after that does
    /// nothing at all: it takes two presses to remove the task, which is the one
    /// thing adding a task must never cost.
    ///
    /// The disclosure triangle deliberately does *not* come through here: that
    /// is a change to the list made on purpose, and meant to be undoable.
    func openWithoutHistory(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        guard !items[index].expanded else { return }
        items[index].expanded = true
        persist()
    }

    /// The task a given item hangs under, or `nil` for a top-level one.
    func parentID(of id: UUID) -> UUID? {
        items.first { $0.id == id }?.parentID
    }

    /// Changes a task's title. One undo step, like everything else.
    @discardableResult
    func rename(id: UUID, to title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        guard items[index].title != trimmed else { return false }
        perform { items[index].title = trimmed }
        return true
    }

    /// How far below the top a task sits.
    private static func depth(of item: TodoItem, in items: [TodoItem]) -> Int {
        var depth = 0
        var current = item
        // Bounded by the item count: a hand-edited file can hold a cycle (a
        // parented to b, b to a) and this has to terminate rather than hang.
        var budget = items.count
        while let parentID = current.parentID, budget > 0 {
            budget -= 1
            guard let parent = items.first(where: { $0.id == parentID }) else { break }
            depth += 1
            current = parent
        }
        return depth
    }

    /// The parent a task is actually drawn under, or `nil` when it is drawn at
    /// the top.
    ///
    /// A task whose parent has gone missing, or which sits below the depth
    /// limit from a file written when there were three levels, is promoted to
    /// the top rather than hidden. `branches`, `rows` and the sort-key migration
    /// all have to agree about that, so they all ask here.
    private static func effectiveParent(of item: TodoItem, in items: [TodoItem]) -> UUID? {
        guard let parentID = item.parentID,
              depth(of: item, in: items) <= maxDepth,
              items.contains(where: { $0.id == parentID })
        else { return nil }
        return parentID
    }

    /// Whether Tab has anything to open or close on this task.
    ///
    /// False for a sub-task, which is at the depth limit and so has no branch
    /// of its own. Toggling one anyway flips a flag that nothing draws, which
    /// spends a ⌘Z press on a keystroke that changed nothing on screen.
    func canToggleExpanded(id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        return Self.depth(of: item, in: items) < Self.maxDepth
    }

    /// Tab's whole job: open a task's sub-tasks, or close them again.
    ///
    /// It also used to *create* a sub-task when the task had none, which made one
    /// key do two unrelated things, and the only way to tell which had happened
    /// was to look at the screen. Creating is Shift+Return's job, so this is a
    /// single verb.
    ///
    /// Returns the new state, so the caller can drop a blank row when the branch
    /// closes. One history entry, so undo takes a toggle back in one press.
    /// Refuses on a task at the depth limit — see `canToggleExpanded`.
    @discardableResult
    func toggleExpanded(id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        guard Self.depth(of: items[index], in: items) < Self.maxDepth else { return false }
        let now = !items[index].expanded
        perform { items[index].expanded = now }
        return now
    }

    /// Where a new sub-task would go for a given task.
    ///
    /// Under the task itself when it is top level, and under its parent when it
    /// is already a sub-task — so adding from a sub-task adds a *sibling*.
    /// Nesting stops at two levels, so a sub-task cannot take one of its own.
    ///
    /// This lived in the view, where no test could reach it, and returned nil
    /// for a sub-task. Every caller then treated that as "nothing to do" and
    /// fell back to the top prompt, so the shortcut silently did nothing on
    /// exactly the rows where it should have been most obvious.
    func parentForNewSubtask(of id: UUID) -> UUID? {
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        return item.parentID ?? item.id
    }

    /// The parent a blank sub-task row belongs to, or `nil` if the id is a
    /// real task. The inverse of `draftRowID`, and needs the same test.
    func parentOfDraftRow(_ id: UUID) -> UUID? {
        items.first { $0.id.draftRowID == id }?.id
    }

    /// A task plus every sub-task beneath it, at any depth.
    func subTree(of id: UUID) -> Set<UUID> {
        var found: Set<UUID> = [id]
        var grew = true
        while grew {
            grew = false
            for item in items {
                guard let parentID = item.parentID,
                      found.contains(parentID),
                      !found.contains(item.id) else { continue }
                found.insert(item.id)
                grew = true
            }
        }
        return found
    }

    // MARK: - History

    /// Undo works by snapshotting the whole list rather than by recording an
    /// inverse for each operation. The list is a handful of short strings, so
    /// the memory is nothing, and it means every operation is undoable by
    /// construction — including combinations and multi-task edits — instead of
    /// only the ones someone remembered to write an inverse for.
    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(items)
        items = previous
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        persist()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(items)
        items = next
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
        persist()
    }

    private func perform(_ change: () -> Void) {
        undoStack.append(items)
        if undoStack.count > historyLimit {
            undoStack.removeFirst(undoStack.count - historyLimit)
        }
        redoStack.removeAll()
        change()
        canUndo = true
        canRedo = false
        persist()
    }

    // MARK: - Mutations

    /// Adds a top-level task and hands back its id.
    ///
    /// Closed, with nothing under it, because that is what "a task" means: a
    /// task that has been opened but has nothing in it is a branch with nothing
    /// in it, and it draws an arrow claiming there is something underneath.
    /// Adding is one `perform`, so one ⌘Z removes it.
    @discardableResult
    func add(_ title: String, reminder: Reminder? = nil) -> UUID? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var item = TodoItem(title: trimmed, sortKey: nextSortKey(forParent: nil))
        item.reminder = reminder
        perform { items.append(item) }
        return item.id
    }

    /// Adds several tasks as one undo step, reading in the order given. Under
    /// `parentID` they are appended as sub-tasks. Returns how many were added.
    @discardableResult
    func addMany(_ titles: [String], under parentID: UUID?, readingTimes: Bool = false) -> Int {
        let trimmed = titles
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmed.isEmpty else { return 0 }
        if let parentID {
            guard let parent = items.first(where: { $0.id == parentID }),
                  Self.depth(of: parent, in: items) < Self.maxDepth
            else { return 0 }
        }

        // A single new task goes above the top level, or below its siblings. A
        // batch takes that slot as a block, so it does not arrive reversed.
        var first = nextSortKey(forParent: parentID)
        if parentID == nil { first -= Double(trimmed.count - 1) }

        perform {
            for (offset, title) in trimmed.enumerated() {
                let read = readingTimes ? WhenParser.split(title) : nil
                var item = TodoItem(
                    title: read?.title ?? title,
                    parentID: parentID,
                    sortKey: first + Double(offset)
                )
                item.reminder = read?.reminder
                items.append(item)
            }
            if let index = items.firstIndex(where: { $0.id == parentID }) {
                items[index].expanded = true
            }
        }
        return trimmed.count
    }

    /// Sets or removes a task's time. One undo step.
    func setReminder(_ reminder: Reminder?, id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].reminder != reminder else { return }
        perform { items[index].reminder = reminder }
    }

    /// What the time field holds: empty removes the time. Returns `false`, and
    /// changes nothing, when the words are not a time.
    @discardableResult
    func setReminder(
        from text: String, id: UUID, now: Date = Date(), calendar: Calendar = .current
    ) -> Bool {
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            setReminder(nil, id: id)
            return true
        }
        guard let reminder = WhenParser.when(text, now: now, calendar: calendar) else { return false }
        setReminder(reminder, id: id)
        return true
    }

    func toggle(id: UUID) {
        toggle(ids: [id])
    }

    /// Ticks every given task. `true` marks them all done, `false` un-marks
    /// them — decided by the first one, so a mixed selection moves together.
    ///
    /// Refuses on ids that are not on the list at all, so nothing is recorded
    /// for a tick that cannot happen. There is no other no-op: `target` is the
    /// opposite of the first task's state, so at least one always moves.
    func toggle(ids: [UUID]) {
        let wanted = ids.compactMap { id in items.first(where: { $0.id == id })?.done }
        guard !wanted.isEmpty else { return }
        let target = !wanted[0]
        let stamp = Date()
        perform {
            for index in items.indices where ids.contains(items[index].id) {
                items[index].done = target
                items[index].completedAt = target ? stamp : nil
            }
        }
    }

    func toggleStarred(id: UUID) {
        toggleStarred(ids: [id])
    }

    /// Stars or unstars every given task, the same way `toggle(ids:)` ticks them:
    /// decided by the first one, so a mixed selection moves together.
    ///
    /// Refuses on ids that are not on the list at all, so nothing is recorded
    /// for a change that cannot happen. One `perform`, so a whole batch undoes
    /// in one ⌘Z.
    func toggleStarred(ids: [UUID]) {
        let wanted = ids.compactMap { id in items.first(where: { $0.id == id })?.starred }
        guard !wanted.isEmpty else { return }
        let target = !wanted[0]
        perform {
            for index in items.indices where ids.contains(items[index].id) {
                items[index].starred = target
            }
        }
    }

    func delete(id: UUID) {
        delete(ids: [id])
    }

    /// One history entry for the whole batch, so undo brings back everything
    /// that was deleted at once rather than one task per press.
    ///
    /// Deleting a task also deletes everything under it. Leaving the children
    /// behind would strand them at the top of the list with no way to tell what
    /// they belonged to — and "buy banana" surviving the deletion of "go market"
    /// is not a state anyone would ask for.
    ///
    /// Branches the delete empties are closed afterwards, so the row above is
    /// never left holding an arrow over an empty space. The parents are resolved
    /// *before* the removal: afterwards the items are gone, and with them the
    /// only record of what they hung under.
    func delete(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let doomed = ids.reduce(into: Set(ids)) { all, id in
            all.formUnion(subTree(of: id))
        }
        // `doomed` is never empty once `ids` is, so the old guard here was
        // vacuous. What actually matters is whether anything on the list matches:
        // deleting ids that are not there has to be a no-op rather than an undo
        // entry that appears to do nothing when it is taken back.
        guard doomed.contains(where: { id in items.contains { $0.id == id } }) else { return }
        let parents = doomed.compactMap { parentID(of: $0) }
        perform { items.removeAll { doomed.contains($0.id) } }
        collapseChildlessParents(parents)
    }

    /// Ticks the top of each selected branch and nothing below it.
    ///
    /// Selection deliberately covers whole sub-trees, so that a delete takes a
    /// whole branch. Ticking is the opposite: ticking "go market" and finding
    /// that "buy banana" ticked itself too is a surprise, and a parent can
    /// perfectly well be finished while something under it is still outstanding.
    /// So the selection is trimmed to the items that have no selected ancestor
    /// before anything is ticked.
    func toggleRoots(ids: [UUID]) {
        let selected = Set(ids)
        guard !selected.isEmpty else { return }

        // Built by hand rather than with `Dictionary(uniqueKeysWithValues:)`,
        // which *traps* on a duplicate key. `todos.json` is advertised as
        // hand-editable, so two entries sharing an id is a state the file can
        // easily be put into — and a crash on the way in loses whatever the
        // user was in the middle of. First one wins, same as everywhere else.
        var byID: [UUID: TodoItem] = [:]
        for item in items where byID[item.id] == nil {
            byID[item.id] = item
        }

        func hasSelectedAncestor(_ id: UUID) -> Bool {
            var current = byID[id]
            var budget = items.count
            while let parentID = current?.parentID, budget > 0 {
                budget -= 1
                if selected.contains(parentID) { return true }
                current = byID[parentID]
            }
            return false
        }

        toggle(ids: selected.filter { !hasSelectedAncestor($0) })
    }

    /// Removes every finished task, as one undoable step.
    ///
    /// Ticking is one keystroke and clearing was impossible, so a list that was
    /// actually being used filled up with struck-through rows that pushed the
    /// work still to do off the bottom of the panel. The only route was picking
    /// each finished task out one at a time and deleting it.
    ///
    /// Clearing never throws away a sub-task that is still outstanding, whether
    /// or not the task above it has been ticked. See `clearableIDs`.
    func clearCompleted() {
        delete(ids: clearableIDs)
    }

    /// How many rows `clearCompleted` would remove.
    var clearableCount: Int { clearableIDs.count }

    /// Finished tasks with nothing outstanding beneath them.
    ///
    /// A delete takes the whole branch, so a finished task that still has an
    /// open sub-task is left where it is. Its finished sub-tasks still go.
    private var clearableIDs: [UUID] {
        let open = Set(items.filter { !$0.done }.map(\.id))
        return items
            .filter { $0.done && subTree(of: $0.id).isDisjoint(with: open) }
            .map(\.id)
    }

    // MARK: - Reordering

    /// The siblings that share a task's done/starred section and can therefore
    /// be reordered against one another, in display order.
    ///
    /// Reordering is deliberately local: an open task cannot be dragged into
    /// the finished group, an unstarred one cannot cross the star line, and a
    /// sub-task cannot leave its parent. Those are state changes — tick, star,
    /// reparent — not a place in a list.
    ///
    /// Done tasks have no reorderable siblings at all. Their order is when they
    /// were finished, which is a fact rather than a preference, and letting a
    /// drag move one would make unticking it land somewhere arbitrary.
    func reorderableSiblings(of id: UUID) -> [UUID] {
        guard let item = items.first(where: { $0.id == id }), !item.done else { return [] }
        let parent = Self.effectiveParent(of: item, in: items)
        let comparator: (TodoItem, TodoItem) -> Bool =
            parent == nil ? Self.topLevelOrder : Self.childOrder
        return items
            .filter {
                Self.effectiveParent(of: $0, in: items) == parent
                    && $0.done == item.done
                    && $0.starred == item.starred
            }
            .sorted(by: comparator)
            .map(\.id)
    }

    /// Whether a task has anywhere to move at all.
    ///
    /// A single task in its section has no up or down, so the key and the drag
    /// both decline rather than recording an undo step for a change that is not
    /// there.
    func canMove(id: UUID) -> Bool {
        reorderableSiblings(of: id).count > 1
    }

    /// Moves a task to a new place in its reorderable section.
    ///
    /// One `perform`, so a drag or a keyboard nudge is one ⌘Z. `sortKey` is
    /// fractional on purpose: the moved task gets a value between its new
    /// neighbours and nothing else is rewritten. If the neighbours' keys are too
    /// close to divide, the whole sibling group is renumbered first.
    ///
    /// `index` is the final position in the section, clamped. A drag past the
    /// end of a section therefore lands at the end rather than being refused.
    @discardableResult
    func move(id: UUID, toSectionIndex index: Int) -> Bool {
        let section = reorderableSiblings(of: id)
        guard section.count > 1,
              let from = section.firstIndex(of: id),
              let item = items.first(where: { $0.id == id })
        else { return false }

        let target = min(max(0, index), section.count - 1)
        guard target != from else { return false }

        let reordered = Reorder.section(section, moving: id, to: target)
        let previousID = target > 0 ? reordered[target - 1] : nil
        let nextID = target < reordered.count - 1 ? reordered[target + 1] : nil

        func key(_ id: UUID?) -> Double? {
            guard let id else { return nil }
            return items.first(where: { $0.id == id })?.sortKey
        }

        func keyBetweenNeighbours() -> Double? {
            if let previous = key(previousID), let next = key(nextID) {
                guard next - previous > 0.000000001 else { return nil }
                return (previous + next) / 2
            }
            if let previous = key(previousID) { return previous + 1 }
            if let next = key(nextID) { return next - 1 }
            return nil
        }

        var newKey = keyBetweenNeighbours()

        if newKey == nil || newKey == key(id) {
            // Either a key is missing (a mixed hand-written file) or the
            // fractional gap has closed. Renumbering makes every key an exact
            // integer again, after which the same arithmetic always works.
            renumberSortKeys(in: Self.effectiveParent(of: item, in: items))
            newKey = keyBetweenNeighbours()
        }

        guard let newKey,
              let index = items.firstIndex(where: { $0.id == id }),
              items[index].sortKey != newKey
        else { return false }

        perform { items[index].sortKey = newKey }
        return true
    }

    /// Where a brand-new task belongs among its siblings.
    ///
    /// Top level is newest-first, so a new task goes above everything: the
    /// smallest key minus one. Sub-tasks are written in order, so a new one goes
    /// at the bottom. Both keep working after manual reordering because they
    /// only look at the extreme of the current keys.
    private func nextSortKey(forParent parentID: UUID?) -> Double {
        let keys = items.compactMap { item -> Double? in
            guard Self.effectiveParent(of: item, in: items) == parentID else { return nil }
            return item.sortKey
        }
        guard let extreme = parentID == nil ? keys.min() : keys.max() else { return 0 }
        return parentID == nil ? extreme - 1 : extreme + 1
    }

    /// Rewrites a sibling group's keys as consecutive integers, keeping the
    /// order they are already in.
    ///
    /// The key is a total order across every done/starred section, not just the
    /// one being moved, so renumbering does not change which task an unstar or an
    /// untick comes back next to.
    private func renumberSortKeys(in parentID: UUID?) {
        let indices = items.indices.filter {
            Self.effectiveParent(of: items[$0], in: items) == parentID
        }
        let ordered = indices.sorted { left, right in
            let lhs = items[left]
            let rhs = items[right]
            switch (lhs.sortKey, rhs.sortKey) {
            case let (left?, right?):
                if left != right { return left < right }
                return lhs.id.uuidString < rhs.id.uuidString
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            case (nil, nil):
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        var updated = items
        for (rank, index) in ordered.enumerated() {
            updated[index].sortKey = Double(rank)
        }
        items = updated
    }

    // MARK: - Disk

    func load() {
        ensureDirectory()

        // A reload starts a fresh session of history. Carrying the stacks over
        // would make ⌘Z walk backwards through whatever happened before the
        // panel was opened, which is not what undo is for here.
        undoStack.removeAll()
        redoStack.removeAll()
        canUndo = false
        canRedo = false

        savingBlocked = false
        saveProblem = nil
        loadProblem = nil

        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            items = []
            return
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let decoded = try JSONDecoder.todo.decode([TodoItem].self, from: data)
            let (kept, droppedDuplicates) = Self.deduplicated(decoded)
            items = Self.withSortKeys(Self.withoutStaleExpansion(kept))
            // Only written back when reading actually changed the *list*.
            //
            // The tempting version is "re-encode and write if the bytes differ",
            // and it quietly throws away anything `TodoItem` does not model —
            // every key somebody added by hand, and their formatting — on the
            // next launch. The file is advertised as hand-editable, so it is
            // their file. Duplicates are the one case where rewriting is the
            // only way the change survives.
            if droppedDuplicates > 0 { persist() }
        } catch {
            quarantineCorruptFile(reason: String(describing: error))
            items = []
        }
    }

    /// Throws away repeated ids, keeping the first occurrence.
    ///
    /// Ids are the list's only identity: they key the `ForEach` in the panel,
    /// the selection set, and the walk `subTree` does. Two rows sharing one id
    /// hand SwiftUI a duplicate id and make every selection operation address
    /// two rows at once, so the file is worth sanitising on the way in rather
    /// than defending against everywhere else afterwards.
    ///
    /// Returns how many were dropped alongside the survivors, so the caller can
    /// tell a file that needed fixing from one that did not.
    /// Drops "opened" from any task that has nothing under it.
    ///
    /// Adding a task opens it — that is what lets the caret drop straight into a
    /// row beneath it — and for a long time nothing took it back. So every task
    /// ever added carried a permanent green `v` and an `"expanded": true`,
    /// including the great majority that never had a sub-task. A list of thirty
    /// reminders looked like a tree, and the marker claimed there was something
    /// in here when there was not.
    ///
    /// Applied on the way *in*, in memory only. Tidying up as rows are dismissed
    /// fixes it going forward but never reaches the tasks already on disk, and
    /// this is exactly the state a list written by an older build is in.
    ///
    /// Deliberately not written back on its own: rewriting a file just because
    /// it decoded into something slightly different would throw away anything
    /// the user has added by hand, and this file is advertised as editable. The
    /// next change to the list writes the tidied version out in the ordinary way.
    private static func withoutStaleExpansion(_ loaded: [TodoItem]) -> [TodoItem] {
        let parents = Set(loaded.compactMap(\.parentID))
        return loaded.map { item in
            guard item.expanded, !parents.contains(item.id) else { return item }
            var tidied = item
            tidied.expanded = false
            return tidied
        }
    }

    /// The order a file written before `sortKey` existed was drawn in.
    ///
    /// Top level newest-first, sub-tasks oldest-first. Used only to number such
    /// a file on the way in, never as the live order once keys exist.
    private static func creationOrder(
        _ lhs: TodoItem,
        _ rhs: TodoItem,
        newestFirst: Bool
    ) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return newestFirst ? lhs.createdAt > rhs.createdAt : lhs.createdAt < rhs.createdAt
        }
        return newestFirst
            ? lhs.id.uuidString > rhs.id.uuidString
            : lhs.id.uuidString < rhs.id.uuidString
    }

    /// Fills in a sort key for every task that does not have one.
    ///
    /// Files written before reordering existed have none. They are numbered in
    /// the order the old build drew them, so opening an existing list changes
    /// nothing on screen.
    ///
    /// In memory only. `load()` promises not to rewrite a hand-edited file just
    /// because it read it, and adding a field is not a change the user made. The
    /// next real change writes the keys out with everything else.
    private static func withSortKeys(_ loaded: [TodoItem]) -> [TodoItem] {
        // Effective parent, not `parentID`: a dangling child or one below the
        // depth limit is drawn at the top, and its key has to be in that group.
        var children: [UUID: [Int]] = [:]
        var topLevel: [Int] = []
        for (index, item) in loaded.enumerated() {
            if let parent = effectiveParent(of: item, in: loaded) {
                children[parent, default: []].append(index)
            } else {
                topLevel.append(index)
            }
        }

        var out = loaded

        func fill(_ indices: [Int], newestFirst: Bool) {
            let missing = indices.filter { out[$0].sortKey == nil }
            guard !missing.isEmpty else { return }

            if missing.count == indices.count {
                let ordered = indices.sorted {
                    creationOrder(out[$0], out[$1], newestFirst: newestFirst)
                }
                for (rank, index) in ordered.enumerated() {
                    out[index].sortKey = Double(rank)
                }
                return
            }

            // A mixed group is a hand-edited modern file: keep the keys the
            // user already has and put the unkeyed rows at the edge a brand-new
            // task would arrive at, so the existing manual order survives.
            let existing = indices.compactMap { out[$0].sortKey }
            if newestFirst {
                var next = (existing.min() ?? 0) - 1
                for index in missing.sorted(by: {
                    creationOrder(out[$0], out[$1], newestFirst: true)
                }) {
                    out[index].sortKey = next
                    next -= 1
                }
            } else {
                var next = (existing.max() ?? 0) + 1
                for index in missing.sorted(by: {
                    creationOrder(out[$0], out[$1], newestFirst: false)
                }) {
                    out[index].sortKey = next
                    next += 1
                }
            }
        }

        fill(topLevel, newestFirst: true)
        for indices in children.values { fill(indices, newestFirst: false) }
        return out
    }

    private static func deduplicated(_ loaded: [TodoItem]) -> ([TodoItem], Int) {
        var seen: Set<UUID> = []
        var out: [TodoItem] = []
        out.reserveCapacity(loaded.count)
        for item in loaded where seen.insert(item.id).inserted {
            out.append(item)
        }
        let dropped = loaded.count - out.count
        if dropped > 0 {
            Diag.log("todos.json had \(dropped) duplicate id(s); dropped")
        }
        return (out, dropped)
    }

    private func persist() {
        guard !savingBlocked else {
            saveProblem = "your list is not being saved: \(fileURL.lastPathComponent) "
                + "could not be read. Move it, then restart todo."
            return
        }
        ensureDirectory()
        backUpOncePerDay()
        do {
            let data = try JSONEncoder.todo.encode(items)
            try data.write(to: fileURL, options: .atomic)
            saveProblem = nil
        } catch {
            Diag.log("failed to write \(fileURL.path): \(error)")
            saveProblem = "could not save your list. \(error.localizedDescription)"
        }
    }

    // MARK: - Backups

    /// Copies the list aside before the first write of each day, so what is
    /// kept is the list as it stood before anything changed that day.
    ///
    /// A failure here is logged and nothing more: it must not stop the save.
    private func backUpOncePerDay() {
        let files = FileManager.default
        guard files.fileExists(atPath: fileURL.path) else { return }

        let directory = fileURL.deletingLastPathComponent()
            .appendingPathComponent("backups", isDirectory: true)
        let prefix = fileURL.deletingPathExtension().lastPathComponent + "-"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = directory.appendingPathComponent("\(prefix)\(formatter.string(from: now())).json")
        guard !files.fileExists(atPath: today.path) else { return }

        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            try files.copyItem(at: fileURL, to: today)
            let kept = try files.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
                .sorted()
            for name in kept.dropLast(Self.backupLimit) {
                try files.removeItem(at: directory.appendingPathComponent(name))
            }
        } catch {
            Diag.log("backup failed: \(error)")
        }
    }

    /// Creates the directory *this store's* file lives in.
    ///
    /// Derived from `fileURL` rather than hard-wired to the application support
    /// folder: the self-test points a store at a temporary file, and creating
    /// the real data directory on its behalf would be a side effect of running
    /// a test.
    private func ensureDirectory() {
        let directory = fileURL.deletingLastPathComponent()
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            Diag.log("failed to create \(directory.path): \(error)")
        }
    }

    private func quarantineCorruptFile(reason: String) {
        let stamp = Int(now().timeIntervalSince1970)
        let stem = fileURL.deletingPathExtension().lastPathComponent
        let backup = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(stem)-corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: fileURL, to: backup)
            Diag.log("todos.json unreadable (\(reason)); moved to \(backup.lastPathComponent)")
            loadProblem = "your list could not be read. It was kept as \(backup.lastPathComponent)."
        } catch {
            Diag.log("todos.json unreadable (\(reason)) and could not be moved: \(error)")
            savingBlocked = true
            saveProblem = "your list is not being saved: \(fileURL.lastPathComponent) "
                + "could not be read. Move it, then restart todo."
        }
    }
}

extension JSONEncoder {
    static var todo: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var todo: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
