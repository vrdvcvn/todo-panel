import CoreGraphics
import Foundation

/// The arithmetic behind reordering, kept out of the panel so the self-test can
/// reach it without a window server.
///
/// Both functions are pure: they take an ordered section and hand back a new
/// order or an index. The view only supplies the pointer and the measured row
/// frames.
enum Reorder {
    /// `section` with `id` taken out and put back at `index`.
    ///
    /// `index` is the final position, not an insertion point in the shortened
    /// array. Out-of-range values clamp, which is what a drag past the end of a
    /// section relies on.
    static func section(_ section: [UUID], moving id: UUID, to index: Int) -> [UUID] {
        guard let from = section.firstIndex(of: id) else { return section }
        var out = section
        out.remove(at: from)
        out.insert(id, at: min(max(0, index), out.count))
        return out
    }

    /// The index a dragged task should land at, given the pointer and the
    /// measured frames of its section's rows.
    ///
    /// The rule is the one every reorderable list uses: whatever row the pointer
    /// is over, put the dragged row before it when the pointer is in its top
    /// half and after it in the bottom half. A pointer over the gap, or over a
    /// row outside this section, keeps `currentTarget` — the drop target only
    /// moves when the pointer is actually over somewhere the row could go.
    ///
    /// That "keep it" case is what makes it stable. Every time the target
    /// changes, the rows shift and the gap moves under the pointer, so the
    /// pointer is no longer over a row and nothing flips back. The result is
    /// computed from the same live frames the user sees, not from where the rows
    /// were when the drag began.
    ///
    /// The dragged row's own frame is ignored: it is in the list as the gap, and
    /// reading its old position would make the row argue with itself.
    static func targetIndex(
        pointerY: CGFloat,
        section: [UUID],
        moving id: UUID,
        frames: [UUID: CGRect],
        currentTarget: Int
    ) -> Int {
        guard section.count > 1, section.contains(id) else { return currentTarget }

        // A single task moving does not change how the others sit relative to
        // one another. `rest` is the visual order of everybody else, so an index
        // in it converts directly to the target index in `section`.
        let rest = section.filter { $0 != id }
        for (index, other) in rest.enumerated() {
            guard let frame = frames[other],
                  pointerY >= frame.minY,
                  pointerY < frame.maxY
            else { continue }
            return pointerY < frame.midY ? index : index + 1
        }
        return currentTarget
    }
}
