# Reminders

## Why
Tasks with a time need to be quick to set and readable at a glance, without
opening anything and without crowding long titles.

## Goals
- One optional time per task. A notification fires at that time.
- Visible on every row that has one, in the space of a few characters.
- Settable by typing, while adding or later.

## Not in this version
Separate due date and reminder, repeating reminders, calendar or iPhone sync,
sorting by time.

## Row stamp (the "plain block" style)
Left of the star: two lines, no border or fill, 9pt semibold monospaced, both
spread to the same width. Rows without a time show nothing.

| | Top (bright) | Bottom (grey) |
|---|---|---|
| has a time | `17:00` | `TODAY`, `TMRW`, `MON` (within a week), else `25/12` |
| no time | `25/12` | `TODAY`, `TMRW`, weekday, or the year if it is a later year and more than a week away |

- Overdue: both lines red. A day without a time is overdue the day after.
- Ticked tasks hide the stamp and cancel the notification. Unticking restores
  both if the time is still ahead.
- Scales with the text size setting. Hovering shows the full date and time.

## While adding
`football tomorrow 5pm`: the time words are underlined as you type, and a line
under the prompt reads `reminder: tomorrow 17:00 · ⌥↵ keep as text`.
Return saves "football" with the reminder. ⌥Return saves the text as typed.

Understood, at the start or end of a task only:
- `today`, `tomorrow`, weekday names, `25 dec`, `25/12`, `in 2 hours`
- `5pm`, `17:00`
- Turkish: `bugün`, `yarın`, `pazartesi` … `pazar`

A bare number is never a time. A time with no day means the next time it comes
round. A day with no time stays date-only and notifies at 09:00.
Multi-line paste reads each line the same way.

## Changing it later
- → on a highlighted task edits the title, caret at the end (as now).
- → again at the very end (a fresh press, not key repeat) opens `when >` under
  the task, with the full date written beside it.
- ⌥R, or clicking the stamp, opens the same field directly.
- Return saves; an empty field removes the reminder; ← at the start returns to
  the title; Esc cancels.
- Right-click: in 1 hour, tonight, tomorrow, next week, remove.
- Every change is one undo step.

## Notification
Title is the task. Buttons: **Done** and **Snooze 1 hour**. Clicking opens
todo with the task highlighted. A time that passed while the Mac was off just
shows as overdue.

## Approaches considered
1. **One time per task** (chosen): least to set and read.
2. Due date plus reminder: more flexible, twice the interface.
3. Apple Reminders as the store: gives iPhone sync, but adds permissions and a
   second source of truth.

## Open risk
The app is only ad-hoc signed. The first step is to prove that a scheduled
notification arrives with todo closed. If it does not, we stop and rethink.

## Left to the builder
The parser's structure, how pending notifications are kept in step with the
list, and the exact full-date wording.
