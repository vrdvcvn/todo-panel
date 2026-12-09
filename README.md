# todo

A to-do list on your Mac that lives in the background and answers to one
keystroke.

- **⌥Space** — show the list, or put it away if it is already up
- **⌃⌥⌘Q** — quit

No Dock icon. No menu bar icon. Nothing to click. It runs, it costs about 8 MB,
and it gets out of the way.

## Install

Needs macOS 14 or later, on Apple Silicon or Intel.

1. Download `todo-<version>.dmg` from the
   [latest release](https://github.com/vrdvcvn/todo-panel/releases/latest).
2. Open it and drag `todo` onto `Applications`.
3. Open `todo` from Applications. macOS will block it the first time, because
   the app is not notarized by Apple. Go to System Settings ▸ Privacy &
   Security, scroll down and click **Open Anyway**.
4. Press **⌥Space**. Opening the app shows nothing by itself: there is no Dock
   icon and no menu bar icon.

It starts at login from then on; the gear in the panel turns that off.

**To remove it:** turn off *start at login* in the gear menu, quit with
**⌃⌥⌘Q**, run `pkill -x todo-keep` in Terminal (the small watcher that keeps
⌥Space working while the app is closed), then drag `todo` to the Trash. Your
list stays in `~/Library/Application Support/todo`.

### Building it yourself

You need the Command Line Tools (`xcode-select --install`) with Swift 5.9 or
later. No Xcode required.

```bash
./build-app.sh --install   # compile and install into /Applications
./make-dmg.sh              # or package build/todo-<version>.dmg
```

To remove a copy installed this way, run `./uninstall.sh` (add `--purge` to
delete your list too).

## Using it

The panel opens centred on whichever screen your pointer is on, with the caret
already in the input.

**Every time you open it, it comes back to a blank prompt** — never to the
settings screen, and never with a task still selected. Resuming where you left
off is the wrong default: the first keypress lands somewhere you did not
expect, and Space would tick a task you had forgotten about instead of doing the
thing you opened the panel for.

A half-typed draft is deliberately *kept*, though. Reopening the panel is no
reason to throw away something you already typed.

The panel is a popover, not a window that stays where you put it: click
anywhere outside it — the desktop, another app, the menu bar — and it puts
itself away, as it does when you switch to another app with ⌘Tab. It hides
rather than quits. The process, the hotkey and the list are still there, and
⌥Space brings the panel straight back with a half-typed task still in the
prompt.

| Key | Does |
|---|---|
| type, then **Return** | add a task, and stay in the bar for the next one |
| **⌘A** | select all the text you have typed |
| **↓** | move focus into the list |
| **↑** | from the prompt, jump to the bottom of the list |
| **↑ ↓** | move the selection |
| **Return** | add a sub-task under whatever is highlighted |
| **⇧Return** | edit the highlighted task's title, caret at the end |
| **← →** | edit the highlighted task's title, caret at the start / end |
| **Tab** | on a task with sub-tasks, open or close them; on one with none, turn it into a list |
| **⇧↑ ⇧↓** | extend the selection to the next task |
| **⌘A** | select every task on screen, sub-tasks included |
| **Space** | tick the selected task off (or back on), then move to the next |
| **⌥S** | star the highlighted task to the top, or unstar it |
| **⌥R** | set, change or remove a reminder |
| **→ →** | edit the title, then its reminder |
| **⌥↑ ⌥↓** | move the highlighted task up or down within its group |
| **Delete** / **⌫** | remove the selected task |
| **⇧⌫** | throw away everything already finished |
| **⌘V** | paste; several lines become several tasks |
| **?** | show every key (from the list, or an empty prompt) |
| **⌘Z** | undo — bring back a deleted task, or untick a ticked one |
| **⇧⌘Z** or **⌘Y** | redo |
| **Esc** | back to the input field |
| **Esc** | close the panel |
| **⌥Space** | close the panel from anywhere |

**Space** moves on to the next task afterwards. Ticking is the action you repeat
most — working down a day's list, Space, Space, Space — and a ticked task sinks
to the finished group at the bottom, so leaving the highlight on it would throw
you to the bottom of the list once per task and then throw you straight back.
The highlight goes to whatever row took its place instead, which is also what
deleting already did. Tick several at once with **⌘A** and the selection stays
put, because after a mass tick there is no "next".

**⌥S** stars the highlighted task to the top of its group, or unstars it.
Starred tasks sort above the rest of their group and keep their own order among
themselves; a star beats the group's order but not "open before done", so ticking
a starred task still sinks it into the finished group, above the other finished
tasks. Starring a whole multi-selection moves it together as one undo step, and
the highlight stays on the row you starred instead of moving on the way it does
after a tick — starring is a deliberate promotion, so the thing you promoted is
the thing you want to keep looking at. The `★` at the right of the row is the
marker: filled and green while starred, and a gray `☆` appears when you hover an
unstarred row, which is also the click that stars it.

**⌥↑** and **⌥↓** move the highlighted task one place within its group, and
dragging a row does the same with the pointer. The row lifts, the rest of the
list opens a gap where it will land, and the drop is one undo step. The order is
written with the list, so it is where you left it next time. The list's default
order is still capture order — the thing you just wrote is the thing you can see
— and a new task still arrives at the top, with a new sub-task at the bottom.

Reordering stays inside the group you can see. An open task cannot be moved into
the finished group, an unstarred task cannot cross into the starred group, and a sub-task
stays inside its parent: those are state changes (tick, star, reparent), not a
place in a list. Finished tasks keep the order you finished them in, and
unticking one returns it to the place it had among its siblings. A drag moves
the row under the pointer, not the whole selection.

**⇧⌫** clears the finished tasks in one go. A finished task that still has an
open sub-task is kept, so nothing outstanding is thrown away; its finished
sub-tasks are cleared. Without it the list fills with
struck-through rows and the work still to do gets pushed off the bottom of the
panel; the only other route was picking each finished task out one at a time.
It appears in the footer as soon as there is anything to clear.

**Tab** opens and closes a task's sub-tasks. On a task that already has some it
opens the branch and closes it again on the next press. On a task with nothing
under it there is no branch to open or close, so it turns the task into a list:
branch open, blank `> add a sub task` row under it, caret in the row. That is
what **Return** does too — two roads to one place, rather than one key doing
two unrelated jobs and the only way to tell which had happened being to look at
the screen. The `>` at the right of a task points down while it is open, and
only appears on a task that has something under it: a task nobody has put a
sub-task under is just a task, and a column of arrows down a flat list of
reminders says otherwise.

**Return** at the top prompt adds a task and leaves the caret where it is. It
used to add the task *and* open it *and* drop you into a sub-task row beneath
it, so writing three reminders left three opened branches with nothing in them,
an arrow on every row, and the keyboard somewhere nobody had asked it to be.
Return is "one more thing", so the next Return is the next thing.

**Return** in the list adds a sub-task: it opens the highlighted task's branch
and puts a blank row under it, caret and all. On a sub-task it resolves through
to the parent, so it adds a *sibling*. The blank row only appears when you ask
for it — it used to sit under every open branch, which is clutter to read past
— and a row you look at and then leave without typing in is taken away
completely, leaving nothing behind for **⌘Z** to undo.

**⇧Return**, and **←** and **→**, correct the highlighted task's title where it
stands. ⇧Return puts the caret at the end, ← or → at whichever end you point at,
because that is the decision you are making: a word missing from the end, or a
misspelling at the front. **Return** keeps the new title, **Esc** puts the old
one back, and the keyboard goes back to the list with the row still selected —
so fixing a spelling and carrying on with the day is one movement.

Once you are in one:

- **Return** saves the sub-task and leaves a fresh blank row underneath, for
  writing several in a row. **⇧Return** does exactly the same thing: it used to
  be the only key that kept you in the row, so it is an alias now rather than a
  second verb.
- **Return** on an *empty* row is the way out: the row is taken away and the
  caret goes back to the add-a-task bar.
- **↑ ↓** step through the list from that row, and moving away takes an unused
  blank row with it. One you have typed into stays.
- **Delete** on it takes the row away; the sub-tasks and the branch stay.
- **Esc** takes an unused row away too, and leaves one you have typed into.
- Clicking it puts the caret in it.

The list is a loop you can walk out of at either end: **↑** off the top task and
**↓** off the bottom task both return to the add-a-task bar, and so does **Esc**
from anywhere in the list.

Picking is one task at a time. **↓** onto a parent highlights that parent and
nothing else, and a plain click does the same, even when there are sub-tasks
underneath. Branches only come in when you ask: **⌘-click** adds or removes a
single row, **⇧-click** takes every row the range crosses including nested ones,
and **⌘A** selects everything on screen. Deleting a task still takes its
sub-tasks with it.

The `>` prompt markers are always green — they mark a place you can type, not a
place you currently are. The one marker that carries state is a task's `v`,
which is green while its sub-tasks are open and grey while they are closed.

Nesting is two levels: a task and its sub-tasks. A third was tried and dropped —
with **Return** appending into whatever is highlighted, one more level is one
more thing to think about while writing, and one more indent eating the width a
long title has to wrap into.

Sub-tasks are marked by an indent *and* a guide line down it. Indent alone was
not enough: by the third sub-task the parent is off the top of what you are
looking at, and the rows read as loose items that happen to sit a little
further right. The line is continuous, so membership is read from the line
rather than measured off the text.

A task only grows a `v` once it has something under it, and loses it again
when the last of that goes. Adding a task used to open it as well, so the caret
could drop straight into a sub-task row beneath it, and that state stuck: every
task ever added kept a permanent green arrow and an `"expanded": true` in the
file, including the great majority that never had a sub-task, so a plain list of
reminders looked like a tree.

Sub-tasks are listed oldest first, the opposite of the top level, so a list you
write down reads back in the order you wrote it.

More than one task can be picked at once, so Space and Delete apply to all of
them and a mass delete is undone by a single **⌘Z**. Picking a task picks its
sub-tasks with it, so a delete takes a whole branch. **Space** is the
exception: it ticks the task and leaves what is under it alone, because a
parent can be finished while something beneath it is still outstanding.

**⌘Z** picks its target by what you are touching. With the caret in the input
field it undoes your typing, because losing the characters you just typed is
worse than pressing it twice. With the field empty, or the keyboard in the
list, it undoes the last thing you did to the tasks.

Open tasks sit at the top, ticked-off ones sink to the bottom. The footer
counts top-level tasks only — a sub-task is a step *inside* a task, so
counting them made the number disagree with the rows on screen — and it spells
"sub task" as two words, which is the same as the placeholders. Once anything
is finished the hint adds `⇧⌫ clear N`: the same number **⇧⌫** is about to
throw away. The footer always tells you which keys are live right now.

Clicking `todo` in Spotlight while it is already running re-opens the panel
rather than doing nothing.

The panel belongs to every Space, so **⌥Space** works the same over a fullscreen
app as on the desktop, and swiping to another desktop leaves it open rather than
putting it away. It is raised well above the normal window level so apps that
raise their own window to go fullscreen cannot cover it.

## With the mouse

- **Click a task** — selects it and hands the keyboard to the list, so Space
  and Delete then act on whatever you just picked. Clicking never scrolls the
  list: the pointer has already put the row in front of you
- **Drag a task** — moves it up or down within its group, with the row following
  the pointer and the rest of the list sliding out of the way. Drag from the
  title or the space around it; the tick box and disclosure arrow keep their own
  click actions. Near the top or bottom edge the list scrolls with you, and
  **Esc** puts the row back without moving anything
- **⌘-click** — add or remove that one task and its sub-tasks from the
  selection, leaving the others alone
- **⇧-click** — select everything between the last pick and this one
- **Click the `[]` / `[x]`** — ticks that task off, and leaves the selection
  where it was
- **Click a highlighted task** — edits its title in place, caret at the end
- **Right-click a task** — mark done, edit title, move up or down, star, or delete
- **The gear** — opens the settings screen

Editing a title in place is the fix for a typo. The only way to correct one
used to be deleting the task and typing it again, which lost its place in the
list *and* every sub-task under it over one wrong letter. It is on the row you
already have highlighted rather than behind a double-click: a second click on a
selected row is one movement, and a double-click is not something a trackpad
offers by accident. **Return** keeps the
new title, **Esc** puts the old one back, and the keyboard goes back to the
list with the row still selected — so fixing a spelling and carrying on with
the day is one movement. Clicking elsewhere or closing the panel keeps what
you typed, the same as a half-written task.

The selection is the row with a green edge, and it is always the row the next
keystroke will act on. Ticking one off hands the highlight to whatever slid into
the gap — a ticked task sinks to the bottom, so staying on it would throw you
there once and then, on the next Space, straight back. Deleting does the same.
Several tasks can be picked at once, and the highlight cannot wander onto the
wrong one when the list re-sorts underneath it, because the selection is a set
of tasks rather than a row number.

Clicking does not steal the keyboard while you are part-way through typing —
in the add-a-task bar or in a sub-task row. The hand-off only happens when the
field you are in is empty, so clicking a task mid-sentence will not swallow the
next keypress.

Your list is plain JSON at
`~/Library/Application Support/todo/todos.json` — readable, hand-editable, and
safe to delete. The order is the `sortKey` on each task: fractional, so moving
one task does not renumber the rest. Files written before reordering existed
have no key and are read in their old order; the next change adds them. Files
written before the marker became a star call it `pinned`; those load as starred
and the next change writes `starred`. A copy of the run log lives beside it at
`todo.log`.

Deleting or clearing shows a short **deleted N tasks · ⌘Z to undo** line in
the footer. Deleting a task's last sub-task highlights the task
itself.

Pasting several lines into the prompt adds one task per line, as a single undo
step, with bullets and tick boxes stripped. In a sub-task row they become
sub-tasks.

If the list cannot be read or saved, the panel says so in red above the footer,
with **show** to open the data folder. An unreadable file is kept beside the
original as `todos-corrupt-<time>.json`. If it cannot even be moved, nothing is
written over it.

A copy of the list is put in `backups/` in the same folder before the first
change of each day, and the last seven are kept. To go back to one, quit todo,
copy it over `todos.json`, and open todo again.

## Reminders

A task can have one time. Type it with the task, at the start or the end:
`football tomorrow 5pm`, `pay rent friday`, `tea in 2 hours`,
`yarın 17:00 futbol`. The words are underlined as you type; **↵** saves the
reminder and **⌥↵** keeps them as text.

Understood: `today`, `tomorrow`, day names, `25 dec`, `25/12`, `in N
minutes/hours/days/weeks`, `5pm`, `17:00`, and `bugün`, `yarın`, `pazartesi`
to `pazar`. A bare number is never a time. A day with no time notifies at
09:00.

To change it, press **→** twice on a task (title, then time), press **⌥R**, or
click the small time left of the star. An empty field removes it. The
right-click menu has ready-made times.

The row shows the time over the day, or the date over the day if there is no
time, in red once it has passed. Notifications arrive even when todo is closed,
and have **Done** and **Snooze 1 hour** buttons. macOS asks for permission the
first time.

## Settings

The gear in the bottom-right of the footer opens:

- **tall panel** — 720 points high instead of 540.
- **text size** — normal, large or larger.
- **start at login** — via `SMAppService`, so it appears as a normal switch in
  System Settings ▸ General ▸ Login Items that you can also turn off there.
  Enabled automatically the first time the app runs.
- **open todo** / **quit todo** — click a box and press any combination you
  like. It registers immediately, so you can try one and feel it straight away.
  `Esc` cancels. A combination needs at least one modifier, otherwise it would
  swallow that key system-wide — a global shortcut for bare Space would break
  typing in every app. If the combination is already owned by something else,
  the old one is restored and the box says so.

## The shortcut works when the app is closed

⌥Space starts todo whether or not it is already running. macOS only delivers a
global hotkey to a process that registered it, and those registrations die with
the process — so a running-out-of-hotkey is the default behaviour of any app
that quits itself.

`todo-keep` fixes that. It is a small watcher bundled inside
`todo.app/Contents/Library/LoginItems/`, and it holds the shortcut **only while
the app is closed**. The two hand off in both directions:

- todo quits → it starts `todo-keep`
- `todo-keep` sees todo running → it exits
- ⌥Space while closed → `todo-keep` releases the shortcut, starts todo with
  `--show`, and exits

Releasing the shortcut *before* starting todo is deliberate. If both held it,
one keystroke would arrive twice and the panel would open and shut again.

Because exactly one of the two is alive at any moment, this costs nothing while
you are using the app, and while the app is closed you are paying for the
watcher instead of it.

One gap: a **force-quit** (⌘⌥Esc, or "Quit" from Activity Monitor) kills todo
without `applicationWillTerminate` running, so no watcher is started and the
shortcut stays dead until todo is launched once more. Quitting with **⌃⌥⌘Q**,
or Spotlight ▸ Quit, is the path that hands over properly.

If the shortcut ever stops working, `todo-keep.log` next to `todo.log` says why.

## How heavy is it

Measured on this Mac with `footprint(1)`, which is what macOS itself uses for
memory pressure:

| | Physical footprint |
|---|---|
| App closed, `todo-keep` holding the shortcut | **8.5 MB** |
| App running, panel closed | **8.4 MB** |
| Panel open | **19 MB** |

Activity Monitor will show something closer to 80 MB. That number counts
framework pages this app shares with every other SwiftUI app on your machine
and is not what the app actually occupies — `phys_footprint` is the one that
decides whether your machine feels slow.

## Rebuilding after a change

```bash
./build-app.sh --install   # compile, bundle, sign, install
./verify.sh                # self-test, then smoke test: launch, hotkeys, memory, stop
./verify.sh --screenshot   # ...and write build/panel.png
swift Tools/make-icon.swift && iconutil -c icns Resources/todo.iconset -o Resources/todo.icns
```

`todo --selftest` checks the rules that are easy to break quietly and cannot be
confirmed by looking at the screen: undo and redo, mass tick and mass delete,
every way of selecting more than one task, and the sub-task tree — cascade
delete, the depth limit, where the blank sub-task row lands in the tree, a
sub-task whose parent has gone missing, and a list file written before
sub-tasks existed. It also covers which field the caret is
in, where the caret lands when a title opens (counted in characters, not UTF-16
units), correcting a title and abandoning the correction, where the highlight
lands after a tick or a delete, an action that changes nothing not costing a
⌘Z, and opening a branch to type into it not costing one either. Reordering has
its own block: moving up and down, the group and parent limits, one-step undo,
where a new task goes after a manual order, the fractional-key renumbering
fallback, the pure drag-index arithmetic, a file written before `sortKey`
existed loading in its old order without being rewritten, and a file that still
calls the flag `pinned` loading as starred. It also checks that clearing
finished tasks keeps open sub-tasks, that read and save failures are reported,
and that daily backups are taken and pruned. It also covers where the highlight
goes after the last sub-task is deleted, splitting pasted lines, and remembering
the text size and panel height. For reminders it covers the row stamp, the
words that are and are not read as times, saving and removing them, and which
notifications should be pending. `verify.sh` runs it
first, so a failure there is reported before anything is installed.

It lives inside the executable rather than in a test target on purpose. This
machine has the Command Line Tools and no full Xcode, so there is no XCTest to
link against — and a test suite that cannot run is worse than none, because it
looks like coverage while checking nothing.

`todo --show` opens the panel at launch, which is what makes scripted testing
possible — otherwise the only way in is the hotkey. `todo --settings` opens the
settings popover on launch, for the same reason.

## Working on this

See [CONTRIBUTING.md](CONTRIBUTING.md) for the checks to run, the git
convention, and how a release is cut.

## Layout

```
Sources/todo/
├── main.swift                 AppKit entry point, .accessory activation policy
├── SelfTest.swift             `todo --selftest` — undo, redo, multi-select
Sources/todo-keep/
└── main.swift                 holds the shortcut while the app is closed
├── AppDelegate.swift          hotkey registration, Spotlight reopen handling
├── HotKey/GlobalHotKey.swift  Carbon RegisterEventHotKey wrapper
├── HotKey/Shortcut.swift      a shortcut, its display string, persistence
├── HotKey/HotKeyCenter.swift  registration + re-registering on change
├── Models/TodoItem.swift      Codable task, with its parent and whether it is open
├── Models/Reorder.swift       the pure move / drop-index arithmetic
├── Models/UUID+DraftRow.swift a stable identity for a blank sub-task row
├── Store/TodoStore.swift      JSON persistence, undo history, the task tree
├── Helpers/KeyWindow.swift    window that can take focus while an agent app
├── Helpers/PanelController.swift  show / hide / centre, click-away dismissal, and the ⌘A ⌘Z ⌘Y monitor
├── Helpers/HotKeyKeeper.swift  hand-off to todo-keep on quit
├── Helpers/Diag.swift         run log
├── Services/LoginItem.swift   SMAppService launch at login
└── Views/                     panel, prompt field, key catcher, recorder, theme,
                               and the drag preview / autoscroll helper
```

## Licence

GPL-3.0, inherited from Medo. See `LICENSE` and `NOTICE.md`.