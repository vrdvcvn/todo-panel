# Reminders Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans.

**Goal:** One optional time per task, typed or edited in place, shown as a two-line stamp, with a notification.

**Architecture:** Pure `Reminder` and `WhenParser` models, tested by `--selftest`; the store holds the time; a service keeps macOS pending notifications equal to what the list says.

**Spec:** docs/superpowers/specs/2026-12-10-reminders-design.md

## Global Constraints
- No dependencies, macOS 14, Command Line Tools only. Tests live in `SelfTest.swift`.
- Day without a time notifies at 09:00. Snooze is 1 hour.
- No commits unless the user asks (overrides the skill's commit steps).

## Review Focus
- A title that is only time words ("tomorrow") stays a title.
- A time or date already past rolls forward; impossible dates (31/02) are not times.
- Bare numbers and look-alikes ("buy 5 eggs", "sat down") are not times.
- Old list files without times load unchanged.
- Undo, tick and delete must withdraw or restore the pending notification.

## Tasks (each: failing self-test, implement, `swift build && .build/debug/todo --selftest`)
0. **Notification gate.** Throwaway ad-hoc signed bundle schedules a notification, quits, then checks it was delivered. Stop if it was not.
1. **Time and stamp.** `struct Reminder: Equatable { date: Date; allDay: Bool }` with `fireDate`, `isOverdue(now:)`, `stamp(now:) -> (top: String, bottom: String)`. `TodoItem.remindAt: Date?`, `remindAllDay: Bool`, `reminder: Reminder?`. `TodoStore.setReminder(_:id:)`, one undo step. `Views/Stamp.swift`, left of the star.
2. **Word reader.** `WhenParser.split(_:now:) -> (title: String, reminder: Reminder, range: Range<String.Index>)?` for the start or end of a title; `WhenParser.when(_:now:) -> Reminder?` for a whole field (short weekday names allowed there only).
3. **Editing and typing.** `when >` field (→ at end of title, ⌥R, click stamp, ← back, empty removes, Esc cancels), right-click presets, underline and preview line while adding, ⌥↵ keeps text, paste reads each line.
4. **Notifications.** `Services/ReminderScheduler.swift`: `sync(items:)`, Done and Snooze actions, click opens and highlights.
