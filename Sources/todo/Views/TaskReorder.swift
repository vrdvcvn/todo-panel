import AppKit
import SwiftUI

/// A drag in progress, before anything has been written to the store.
///
/// The store is deliberately untouched until the mouse comes up: the list on
/// screen is a preview built from this value, so Escape or hiding the panel can
/// throw the whole gesture away without an undo step to clean up.
struct DragSession {
    /// The task being dragged. Its whole branch follows it.
    let taskID: UUID
    /// Its indent, so the floating copy sits where the row sat.
    let depth: Int
    /// A snapshot for the floating copy, so the preview cannot disagree with
    /// the store halfway through a move.
    let item: TodoItem
    /// The siblings it can move among, in display order when the drag started.
    let scope: [UUID]
    /// Where inside the row the pointer grabbed it. Keeps the copy under the
    /// pointer instead of snapping its centre there.
    let grabOffset: CGFloat
    /// The row's height, used for the gap it leaves behind.
    let rowHeight: CGFloat

    var pointer: CGPoint
    /// The final index in `scope` the row would land at.
    var targetIndex: Int
}

/// Row frames for the drag target, written by a preference as the list lays out.
///
/// A reference type on purpose: measuring is not a state change. Publishing a
/// new dictionary on every scroll tick would redraw the whole panel for a value
/// only a drag reads.
final class RowFrameStore {
    var frames: [UUID: CGRect] = [:]
}

/// Collects each task row's frame in the list's content space.
struct RowFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// The `NSScrollView` SwiftUI put around the list, found from a view inside it.
///
/// Needed only for edge autoscroll during a drag: SwiftUI's `ScrollView` gives
/// no way to nudge its offset by a few points, and `ScrollViewReader` can only
/// jump to a whole row. Scrolling the clip view directly is what keeps the drag
/// feeling like the native lists this copies.
final class ScrollBox {
    weak var scrollView: NSScrollView?
}

struct ScrollViewResolver: NSViewRepresentable {
    let box: ScrollBox

    func makeNSView(context: Context) -> NSView {
        let view = ResolverView()
        view.onResolve = { [weak box] scrollView in
            box?.scrollView = scrollView
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let view = view as? ResolverView else { return }
        view.onResolve = { [weak box] scrollView in
            box?.scrollView = scrollView
        }
    }

    private final class ResolverView: NSView {
        var onResolve: ((NSScrollView?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // The enclosing scroll view is not there until this view has been
            // inserted, and SwiftUI asks for the view before that.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.onResolve?(self.enclosingScrollView)
            }
        }
    }
}

/// The ☆ / ★ marker, in the row and in the floating copy.
///
/// One view for both so the two cannot drift. The small upward nudge is visual
/// only: the star glyph sits a touch lower than the `v` it shares a first
/// baseline with, and `offset` is not allowed to change the row's height.
struct StarGlyph: View {
    let starred: Bool
    var visible: Bool = true

    var body: some View {
        Text(starred ? "★" : "☆")
            .font(Theme.starFont)
            .foregroundStyle(starred ? Theme.accent : Theme.dim)
            .frame(width: 12 * Theme.scale, alignment: .trailing)
            .offset(y: -1)
            .opacity(visible ? 1 : 0)
    }
}

/// The row that follows the pointer while a drag is in progress.
///
/// A copy of the row's visual parts, deliberately without the checkbox and
/// disclosure buttons and without any gestures: it is a picture of the task,
/// not a second interactive row.
struct DragPreviewRow: View {
    let item: TodoItem
    let depth: Int
    let hasChildren: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(item.done ? "[x]" : "[]")
                .foregroundStyle(item.done ? Theme.accent : Theme.dim)
                .frame(width: Theme.markerWidth, alignment: .leading)

            Text(item.title)
                .strikethrough(item.done, color: Theme.dim)
                .foregroundStyle(item.done ? Theme.dim : Theme.primary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)

            if hasChildren {
                Text(item.expanded ? "v" : ">")
                    .foregroundStyle(item.expanded ? Theme.accent : Theme.dim)
                    .frame(width: 12 * Theme.scale, alignment: .trailing)
            }

            // The star is shown in both states here: the row is being dragged,
            // so the pointer is on it, and hiding the empty one would make the
            // copy differ from the row it lifted.
            StarGlyph(starred: item.starred)

            if let reminder = item.reminder, !item.done {
                ReminderStamp(reminder: reminder)
            }
        }
        .font(Theme.monospaced)
        .padding(.leading, 16 + CGFloat(depth) * Theme.indentWidth)
        .padding(.trailing, 16)
        .padding(.vertical, 6)
        .background(Theme.raised)
        // The indent guide a sub-task row carries, so the lifted copy still
        // reads as a sub-task rather than as a top-level row that happens to be
        // indented.
        .overlay(alignment: .leading) {
            if depth > 0 {
                Rectangle()
                    .fill(Theme.border)
                    .frame(width: 1)
                    .padding(.leading, 16 + CGFloat(depth - 1) * Theme.indentWidth + 6)
            }
        }
        // A lift, not a shadow. The panel window is exactly the panel's size,
        // so a shadow would be clipped against its own edge and displace the
        // content instead of falling outside it — the same reason the panel
        // itself has a hairline rather than a shadow.
        .overlay(alignment: .leading) {
            Rectangle().fill(Theme.accent).frame(width: 2)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

/// The space left where the dragged row will land.
struct DropGap: View {
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            Rectangle()
                .fill(Theme.accent)
                .frame(height: 2)
                .padding(.horizontal, 16)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}
