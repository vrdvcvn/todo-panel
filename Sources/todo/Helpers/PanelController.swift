import AppKit
import SwiftUI

/// Owns the floating panel: creating it once, then showing, hiding and
/// positioning it.
///
/// Adapted from Medo's `View.openNewWindow(isTransparent:)` helper, with the
/// pieces that app did not need (a HUD window, `isMovableByWindowBackground`)
/// dropped and explicit show/hide added.
@MainActor
final class PanelController: NSObject {
    static var panelSize: NSSize {
        NSSize(width: 460, height: Theme.tall ? 720 : 540)
    }

    private let store: TodoStore
    private let model = PanelModel()
    private var window: KeyWindow?
    private var historyMonitor: Any?
    private var outsideClickMonitor: Any?

    /// A Space switch can deactivate the app without the user leaving the panel.
    /// Give the change notification a moment to arrive before dismissing, so a
    /// swipe to another desktop keeps the panel on screen.
    private var pendingDeactivationHide: DispatchWorkItem?
    private var lastSpaceChange = Date.distantPast

    /// How long after a Space change an app deactivation is still treated as
    /// part of that change rather than the user going to another app.
    private let spaceChangeGrace: TimeInterval = 0.5

    /// True while `hide()` is running.
    ///
    /// A click on another app can arrive as both a global mouse-down and an app
    /// deactivation. The two are serialized on the main thread, but this keeps
    /// a second signal from re-entering the cleanup if it ever lands while the
    /// first is still unwinding.
    private var isHiding = false

    init(store: TodoStore) {
        self.store = store
        super.init()
        model.onHeightChange = { [weak self] in
            guard let self, let window = self.window else { return }
            window.setContentSize(Self.panelSize)
            self.center(window)
        }
        installHistoryMonitor()
        installOutsideClickMonitor()
        installDeactivationMonitor()
        installSpaceChangeMonitor()
    }

    /// Undo, redo and select-all, in one place, for both the prompt and the list.
    ///
    /// A local event monitor rather than per-view key handling, because a local
    /// monitor sees the key before anything else does. Handling it in the list
    /// view would mean it silently did nothing whenever the caret happened to
    /// be in the prompt, which is where you are most of the time.
    ///
    /// It also handles the prompt's own ⌘A and text-undo, which the text field
    /// cannot do by itself: ⌘A is not reaching the field editor's
    /// `doCommandBy:` at all, and with no menu bar there is nothing above it in
    /// the responder chain that would pick the command up either.
    private func installHistoryMonitor() {
        historyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }

            // A hidden panel must not act on keys. It can be hidden while `todo`
            // is still the active app — clicking a menu-bar extra is the case
            // that matters — and a local monitor sees keys before anything else
            // does. ⌘Z would otherwise undo the list with nothing on screen to
            // show it.
            guard self.isVisible else { return event }

            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard modifiers.contains(.command) else { return event }

            let key = event.charactersIgnoringModifiers
            // ⇧⌘Z is the macOS spelling of redo; ⌘Y is what plenty of people
            // reach for out of habit. Both are accepted.
            let isRedo = key == "y" || modifiers.contains(.shift)

            switch key {
            case "v":
                return self.paste() ? nil : event

            // With no menu bar nothing else routes these to the text field.
            case "c" where self.fieldEditor != nil:
                self.fieldEditor?.copy(nil)
                return nil

            case "x" where self.fieldEditor != nil:
                self.fieldEditor?.cut(nil)
                return nil

            case "a" where self.fieldEditor != nil:
                self.fieldEditor?.selectAll(nil)
                return nil

            case "z", "y":
                // A drag in flight is preview-only; undo is about the list, so
                // the gesture that is not yet a change has to be dropped before
                // the history moves under it.
                self.model.cancelReorder()
                self.model.clearNotice()

                // A focused field with text in it means ⌘Z belongs to the text:
                // there are characters worth recovering, and losing them is
                // worse than making someone press undo twice.
                //
                // `focusedText` rather than `model.draft`, because the panel has
                // three kinds of field. While the caret was in a blank sub-task
                // row the root draft is empty — so the test below was false,
                // ⌘Z fell through to the task history, and one keystroke removed
                // a task instead of undoing the characters you had just typed.
                //
                // A title editor is always about the text, empty or not: it is
                // holding a task that already exists, and emptying it and asking
                // for it back must not delete it.
                if let editor = self.fieldEditor,
                   self.model.isEditingTitle || !self.model.focusedText.isEmpty {
                    isRedo ? editor.undoManager?.redo() : editor.undoManager?.undo()
                    return nil
                }
                if isRedo {
                    self.store.redo()
                } else {
                    self.store.undo()
                }
                return nil

            default:
                break
            }

            // Everything else — ⌘A over the list, for one — belongs to whoever
            // has the keyboard.
            return event
        }
    }

    /// ⌘V. Several lines become several tasks; anything else is an ordinary
    /// paste into the field that has the caret. Returns whether it was used.
    private func paste() -> Bool {
        guard !model.showingSettings, !model.showingHelp,
              let text = NSPasteboard.general.string(forType: .string)
        else { return false }

        let titles = PastedLines.titles(in: text)
        let editor = fieldEditor

        // A title being corrected is one task however many lines arrive.
        if let editor, model.isEditingTitle || titles.count < 2 {
            let lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
            editor.insertText(lines.joined(separator: " "), replacementRange: editor.selectedRange())
            return true
        }

        // With the keyboard in the list, even one line is a new task.
        model.cancelReorder()
        // No notice: the new rows are the notice.
        store.addMany(
            titles, under: editor == nil ? nil : model.focusedDraftParent, readingTimes: true
        )
        return true
    }

    /// The literal half of "click anywhere else".
    ///
    /// App deactivation catches another app taking over, but not system UI that
    /// never activates an app — a menu-bar extra, Control Center, a notification.
    /// A global mouse monitor sees those clicks as well. Only mouse events are
    /// monitored, which is not gated behind Accessibility or Input Monitoring, and
    /// the handler returns at once while the panel is hidden. The event is
    /// observed, never swallowed, and its coordinates are not read.
    private func installOutsideClickMonitor() {
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            guard let self, self.isVisible else { return }
            // Event monitors are always called on the main thread. No async hop,
            // so a click that lands while the panel is hidden cannot race a show
            // that happens on the next turn.
            self.hide(restoringFocus: false, reason: "click outside")
        }
    }

    /// The precise "the user went elsewhere" signal.
    ///
    /// Deliberately not `windowDidResignKey`: a window can lose key without the app
    /// losing activation — the emoji picker and menu tracking do this — and hiding
    /// then would take the panel away while the user is still working in it.
    ///
    /// Selector-based rather than block-based. The block API is `@Sendable`, so it
    /// would need a hop to the main actor; the selector runs synchronously on the
    /// main thread, so the dismissal happens in the same runloop turn rather than a
    /// task later.
    private func installDeactivationMonitor() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidResignActive(_:)),
            name: NSApplication.didResignActiveNotification,
            object: nil
        )
    }

    /// Keeps the panel through a Space change.
    ///
    /// Swiping to a desktop whose front app is not `todo` deactivates the app,
    /// which otherwise looks exactly like the user going to another app. The
    /// panel belongs to every Space, so it should arrive on the new one rather
    /// than being put away. A click on another app on the same Space still
    /// dismisses it.
    private func installSpaceChangeMonitor() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(spaceDidChange(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
    }

    @objc private func spaceDidChange(_ notification: Notification) {
        // A change while the panel is hidden cannot have dismissed anything, and
        // recording it would make the next app switch fall inside the grace
        // window for no reason.
        guard let window, window.isVisible else { return }
        lastSpaceChange = Date()
        cancelPendingDeactivationHide()
    }

    private func cancelPendingDeactivationHide() {
        guard let pendingDeactivationHide else { return }
        pendingDeactivationHide.cancel()
        self.pendingDeactivationHide = nil
        Diag.log("kept panel open (space changed)")
    }

    @objc private func appDidResignActive(_ notification: Notification) {
        // `window.isVisible`, not `isVisible`: a Space switch can make the panel
        // momentarily report that it is not on the active one, and this is
        // exactly the case where it must stay put rather than be missed.
        guard let window, window.isVisible else { return }

        // A Space change that has already completed is not the user leaving the
        // panel. This is the common path: the notification arrives first.
        guard Date().timeIntervalSince(lastSpaceChange) > spaceChangeGrace else {
            Diag.log("kept panel open (space changed)")
            return
        }

        // It can also arrive just after deactivation, so wait one beat before
        // hiding. A real app switch has no Space change to cancel it, and the
        // wait is short enough not to read as the panel staying put.
        pendingDeactivationHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingDeactivationHide = nil
            if Date().timeIntervalSince(self.lastSpaceChange) <= self.spaceChangeGrace {
                Diag.log("kept panel open (space changed)")
                return
            }
            self.hide(restoringFocus: false, reason: "app deactivated")
        }
        pendingDeactivationHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    /// The field editor behind the prompt, but only while the prompt actually
    /// holds the keyboard.
    ///
    /// Deliberately keyed off real focus rather than `model.mode`: those can
    /// disagree — clicking into the prompt with a draft already typed leaves
    /// the mode on `.list` — and a command that is silently dropped is worse
    /// than one routed to the wrong place. Over the list the first responder is
    /// the key catcher, an `NSView` that matches neither case, so this is nil
    /// and the list gets the key instead.
    private var fieldEditor: NSTextView? {
        if let view = window?.firstResponder as? NSTextView { return view }
        guard let field = window?.firstResponder as? NSTextField else { return nil }
        return field.currentEditor() as? NSTextView
    }

    /// Whether the panel is showing *where the user is looking*.
    ///
    /// `NSWindow.isVisible` alone is not good enough, and the difference is
    /// exactly the fullscreen case. It answers "is this window showing
    /// somewhere", across every Space — so a panel left open on the desktop
    /// still reports `true` while you are looking at a fullscreen app, which
    /// has its own Space and no copy of it. `toggle()` then hid the panel
    /// instead of showing it, and the keypress appeared to do nothing: you
    /// pressed ⌥Space, nothing came up, and the panel you could see on the
    /// desktop was gone too.
    ///
    /// `isOnActiveSpace` is the other half of the question, and asking both
    /// means the hotkey does the only thing that makes sense from wherever the
    /// user happens to be: if you cannot see it here, show it here.
    var isVisible: Bool {
        guard let window else { return false }
        return window.isVisible && window.isOnActiveSpace
    }

    /// Opens the panel on one task, as a clicked notification does.
    func show(highlighting id: UUID) {
        show()
        guard store.items.contains(where: { $0.id == id }) else { return }
        if let parent = store.parentID(of: id) { store.openWithoutHistory(id: parent) }
        model.select(id)
        model.enterList()
        model.noteKeyboardMove(to: id)
    }

    /// A reminder fired while the panel is up: shake its time, three times over.
    func nudge(_ id: UUID) {
        guard isVisible, let item = store.items.first(where: { $0.id == id }) else { return }
        Task { [weak self] in
            for _ in 0..<3 {
                withAnimation(.linear(duration: 0.6)) { self?.model.ring(id, title: item.title) }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Lets the scheduler put its warning in the panel.
    func showReminderWarning(_ text: String?) {
        model.reminderWarning = text
    }

    func toggle() {
        isVisible ? hide() : show()
    }

    func setSettingsOpen(_ open: Bool) {
        // `show()` resets to the input screen, so the flag is set afterwards.
        if !isVisible { show() }
        model.showingSettings = open
        focusForCurrentScreen()
    }

    func show() {
        // A deactivation hide that is still waiting must not take down a panel
        // the user has just asked for again.
        pendingDeactivationHide?.cancel()
        pendingDeactivationHide = nil

        // Always come back to a clean "add a task" prompt, never to whatever
        // screen or selection was live when the panel was last hidden.
        model.resetToInput()

        if let old = self.window {
            Diag.log("show (visible=\(old.isVisible) onActiveSpace=\(old.isOnActiveSpace))")
        } else {
            Diag.log("show (first)")
        }

        // A panel that is not in front of the user is thrown away and built
        // again, never ordered back in. In a process that has been up for days a
        // window can lose its place in every Space: AppKit goes on reporting it
        // visible, the window server draws it nowhere, and neither `orderOut`
        // nor `orderFrontRegardless` brings it back — only quitting did. A new
        // window joins the Spaces afresh. Nothing is lost with the old one,
        // because everything worth keeping lives in the store and the model.
        if !isVisible {
            self.window?.close()
            self.window = nil
        }

        let window = self.window ?? makeWindow()
        self.window = window

        center(window)

        // Activate *before* ordering front. The other order leaves the panel
        // behind the app it was summoned over for a runloop turn, which is long
        // enough to see.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // Belt and braces: `makeKeyAndOrderFront` is a request, and a window
        // that has just been moved between Spaces can be refused by an app that
        // is still animating. This one is not a request.
        window.orderFrontRegardless()
        window.makeKey()

        focusForCurrentScreen()

        // SwiftUI applies `updateNSView` during the next layout pass. Asking a
        // second time on the next runloop turn guarantees the right view really
        // is first responder by the time the user's fingers are on the keyboard,
        // rather than only usually being so.
        DispatchQueue.main.async { [weak self] in
            guard let self, window.isVisible else { return }
            self.focusForCurrentScreen()
        }
    }

    /// Puts the keyboard where the screen that is currently showing wants it.
    ///
    /// The settings drawer is the reason this is not just `model.mode`: it has
    /// no text field at all, so the caret cannot go anywhere and Escape needs
    /// the list key catcher to arrive. Routing on the mode alone sent focus to
    /// the prompt behind the drawer — a field that is not on screen, and is
    /// disabled while the drawer is open, so it refuses first responder and
    /// Escape goes nowhere. That is the state `todo --settings` opens in, which
    /// is the only way a script can reach the drawer at all.
    /// Saves an open title edit, if there is one.
    ///
    /// Closing the panel in the middle of a correction is not a reason to throw
    /// the correction away — it is the same as walking away from a half-typed
    /// task, which is kept on purpose.
    private func commitEdit() {
        guard let id = model.editing else { return }
        let text = model.editDraft
        model.finishEditing()
        store.rename(id: id, to: text)
    }

    private func focusForCurrentScreen() {
        if model.showingSettings || model.showingHelp {
            model.enterList()
            return
        }
        switch model.mode {
        case .input: model.requestInputFocus()
        case .list: model.enterList()
        }
    }

    /// Closes the panel at the user's request — Escape, the close hook, the
    /// hotkey. These paths hand focus back the way they always have.
    func hide() {
        hide(restoringFocus: true, reason: "explicit")
    }

    /// The one way the panel is put away.
    ///
    /// Click-away and app-switch dismissal differ only in whether focus should be
    /// returned to the app we came from: when the user has already given focus
    /// away, activating `todo` again would be fighting the click that dismissed the
    /// panel. Everything else — committing an open edit, disarming the recorder,
    /// dropping unused sub-task rows — has to happen on every route.
    private func hide(restoringFocus: Bool, reason: String) {
        guard !isHiding else { return }
        guard let window, window.isVisible else { return }

        isHiding = true
        defer { isHiding = false }
        Diag.log("hide (\(reason))")

        // A drag that is still in flight is preview-only and writes nothing to
        // the store, so all that is needed is to throw the preview away. Left
        // behind, it would come back floating over the list the next time the
        // panel opened.
        model.cancelReorder()

        // A recorder that is still armed must be disarmed here. The capture
        // view asks for the keyboard a runloop turn after it is armed, so if
        // the panel is hidden in that window it was never first responder and
        // nothing else will ever bring the recorder back down — leaving
        // `HotKeyCenter` in recording mode, where it goes on ignoring the
        // panel's own hotkey. ⌥Space would then do nothing at all, silently.
        HotKeyCenter.shared.endRecording()

        // The same for a time: saved if it reads as one, dropped if not.
        if let id = model.timing {
            store.setReminder(from: model.timeDraft, id: id)
            model.endTiming()
        }

        // An open edit would otherwise be abandoned mid-word with the caret no
        // longer anywhere, and the next one would start from a half-typed title.
        if model.editing != nil { commitEdit() }

        // Closing the panel is a way of leaving a blank sub-task row, and the
        // rule for that — take the row, and with it the "opened" flag — lives
        // in `PanelView.hideDraftRow(for:)`. This is the one route the view
        // cannot see, because the panel is on its way out and nothing is
        // driving it. The loop stays; the rule does not get restated.
        for parent in model.discardUnusedDraftRows() {
            store.collapseIfChildless(id: parent)
        }

        window.orderOut(nil)
        window.resignKey()

        if restoringFocus {
            // Hand focus back to whatever was in front. `NSApp.hide` would also
            // work but it changes the app's own visibility state, which an agent
            // app has no use for.
            NSApp.keyWindow?.makeFirstResponder(nil)
            NSApp.activate(ignoringOtherApps: false)
        }
    }

    // MARK: - Window

    private func makeWindow() -> KeyWindow {
        let window = KeyWindow(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )

        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // Above the normal window level, which is what `.floating` already
        // gave us — and still not high enough. Apps that go fullscreen often
        // raise their own window, and the panel then lands *behind* the very
        // thing it was summoned over: invisible on a fullscreen app, perfectly
        // visible on the desktop, which is a maddening combination to tell from
        // the outside. `.statusBar` clears the levels apps reach for while
        // presenting, without floating over the menu bar itself.
        window.level = .statusBar

        // Belongs to every Space, so the hotkey behaves the same from a
        // fullscreen app as from the desktop. `.fullScreenAuxiliary` is what
        // allows it to be drawn there at all; without it the window exists in
        // that Space's terms but is never shown. `.stationary` keeps it from
        // animating across during a Space switch.
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        window.contentView = NSHostingView(
            rootView: PanelView(
                store: store,
                model: model,
                onClose: { [weak self] in self?.hide() }
            )
        )

        return window
    }

    /// Puts the panel in the middle of the display, wherever the pointer is.
    ///
    /// Centred on `frame`, not on `visibleFrame` — and the difference is 16.5pt
    /// on this Mac. `visibleFrame` reserves the menu bar *even when it is set to
    /// auto-hide and is not on screen*, so centring in it pushed the panel below
    /// the middle of the display every time, for a menu bar nobody can see.
    /// Measured: the window was landing at y 238 when the middle is y 221.
    ///
    /// Clamped afterwards so centring can never put the panel where something
    /// would cover it. A Dock, or a menu bar that *is* showing, eats into the
    /// usable area, and a panel behind the Dock is worse than one notch off
    /// centre. On a screen too small to hold it, the clamp gives up and lets it
    /// overflow rather than shoving it somewhere arbitrary.
    private func center(_ window: NSWindow) {
        guard let screen = activeScreen() else { return }
        let size = window.frame.size

        var x = screen.frame.midX - size.width / 2
        var y = screen.frame.midY - size.height / 2

        let visible = screen.visibleFrame
        x = min(max(x, visible.minX), max(visible.minX, visible.maxX - size.width))
        y = min(max(y, visible.minY), max(visible.minY, visible.maxY - size.height))

        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    /// Prefers the display the pointer is on, so the panel appears where the
    /// user is looking on a multi-monitor setup.
    private func activeScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}
