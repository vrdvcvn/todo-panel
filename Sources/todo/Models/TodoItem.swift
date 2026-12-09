import Foundation

/// A single todo entry.
///
/// This replaces Medo's Core Data `Task` entity. Core Data was dropped because
/// Swift Package Manager has no model compiler (`momc`), so a
/// `.xcdatamodeld` bundle simply cannot be built without Xcode installed.
/// A `Codable` struct gets us the same persistence in a fraction of the code
/// and noticeably less resident memory.
///
/// The `priority` attribute present in the Medo original was intentionally
/// dropped: the brief is a plain list, nothing more.
struct TodoItem: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var done: Bool
    var createdAt: Date

    /// When the task was ticked off, or `nil` while it is open.
    ///
    /// Needed because "newest" means different things for the two groups: an
    /// open task is newest by when you wrote it, but a finished one is newest
    /// by when you finished it. Sorting completed tasks by `createdAt` would
    /// bury the one you just finished under tasks finished days ago.
    var completedAt: Date?

    /// The task this one sits under, or `nil` for a top-level task.
    ///
    /// The list is stored flat and drawn as a tree, rather than nesting a
    /// `children` array inside each item. Flat storage keeps a multi-delete, an
    /// undo or a re-sort to a single array operation instead of a recursive
    /// rewrite of the document, and a subtask cannot end up in a cycle.
    var parentID: UUID?

    /// Whether this task has been opened to show its sub-tasks.
    ///
    /// The positive form, not "collapsed", because the state has three values
    /// and a Bool cannot hold them: never opened, opened, closed. A task that
    /// has never been opened has no sub-tasks *and* no blank row, which is
    /// exactly what a list of flat tasks should look like — so "closed" and
    /// "never opened" have to be different, and only `expanded` says which.
    var expanded: Bool

    /// Starred to the top of its group. See `TodoStore.topLevelOrder`.
    ///
    /// Called "pinned" in files written before the marker became a star. The
    /// decoder accepts both names; the next real change writes `starred`.
    var starred: Bool

    /// Where this task sits among its siblings, independent of done/starred.
    ///
    /// A rank, not a row number: it is deliberately fractional so inserting a
    /// task between two neighbours can give it a value halfway between theirs
    /// without rewriting the rest of the list. Top-level tasks start with
    /// descending keys (newest first); sub-tasks start with ascending ones
    /// (oldest first). Done/starred grouping still wins over this when drawing,
    /// so ticking a task off or starring it does not destroy the order.
    ///
    /// `nil` means "a file written before reordering existed". `TodoStore.load`
    /// fills those in from `createdAt` in memory, so an old file keeps the order
    /// it always had. It is only written back by the next real change.
    var sortKey: Double?

    /// When to remind, and whether only the day was given. See `Reminder`.
    var remindAt: Date?
    var remindAllDay: Bool

    var reminder: Reminder? {
        get { remindAt.map { Reminder(date: $0, allDay: remindAllDay) } }
        set {
            remindAt = newValue?.date
            remindAllDay = newValue?.allDay ?? false
        }
    }

    init(
        id: UUID = UUID(),
        title: String,
        done: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        parentID: UUID? = nil,
        expanded: Bool = false,
        starred: Bool = false,
        sortKey: Double? = nil,
        remindAt: Date? = nil,
        remindAllDay: Bool = false
    ) {
        self.id = id
        self.title = title
        self.done = done
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.parentID = parentID
        self.expanded = expanded
        self.starred = starred
        self.sortKey = sortKey
        self.remindAt = remindAt
        self.remindAllDay = remindAllDay
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, done, createdAt, completedAt, parentID, expanded, starred, sortKey, remindAt, remindAllDay
    }

    /// The old name for `starred`. Read only; the encoder never writes it.
    ///
    /// Kept as a second key set rather than a case on `CodingKeys`, because a
    /// `CodingKeys` case with no matching property makes the synthesized
    /// `Encodable` conformance disappear.
    private enum LegacyCodingKeys: String, CodingKey {
        case pinned
    }

    /// Tolerates files written before `completedAt` existed, and back-fills it
    /// from `createdAt` so an already-finished task still sorts sensibly.
    ///
    /// `parentID`, `expanded`, `starred` and `sortKey` are optional for the same
    /// reason: a list written by an earlier build is simply a list of top-level
    /// tasks, with nothing open. Reading it must not require the user to go
    /// through the settings screen and re-save to make the file look new, so
    /// `sortKey` is filled in by the store rather than demanded here. `pinned`
    /// is the old name for `starred`, read so an existing starred task does not
    /// lose its marker the first time this build opens the file.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        done = try container.decodeIfPresent(Bool.self, forKey: .done) ?? false
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        if done, completedAt == nil { completedAt = createdAt }
        parentID = try container.decodeIfPresent(UUID.self, forKey: .parentID)
        expanded = try container.decodeIfPresent(Bool.self, forKey: .expanded) ?? false
        starred = try container.decodeIfPresent(Bool.self, forKey: .starred)
            ?? decoder.container(keyedBy: LegacyCodingKeys.self)
                .decodeIfPresent(Bool.self, forKey: .pinned)
            ?? false
        sortKey = try container.decodeIfPresent(Double.self, forKey: .sortKey)
        remindAt = try container.decodeIfPresent(Date.self, forKey: .remindAt)
        remindAllDay = try container.decodeIfPresent(Bool.self, forKey: .remindAllDay) ?? false
    }
}
