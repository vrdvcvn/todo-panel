import Foundation

/// The one optional time on a task.
struct Reminder: Equatable {
    var date: Date
    /// A day with no time of day. It notifies at 09:00.
    var allDay: Bool

    func fireDate(calendar: Calendar = .current) -> Date {
        guard allDay else { return date }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
    }

    /// A timed reminder is overdue once it passes; a day only once it is over.
    func isOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        allDay ? days(from: now, calendar) < 0 : date < now
    }

    private func days(from now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
        ).day ?? 0
    }

    /// The two short lines on a row. The time is on top when there is one,
    /// otherwise the date is.
    func stamp(now: Date = Date(), calendar: Calendar = .current) -> (top: String, bottom: String) {
        let away = days(from: now, calendar)
        let day = Self.format("dd/MM", date, calendar)
        let weekday = Self.format("EEE", date, calendar).uppercased()
        let near = away == 0 ? "TODAY" : away == 1 ? "TMRW" : nil

        if allDay {
            let laterYear = calendar.component(.year, from: date) > calendar.component(.year, from: now)
            let bottom = near ?? (laterYear && away > 7
                ? Self.format("yyyy", date, calendar) : weekday)
            return (day, bottom)
        }
        let bottom = near ?? ((2...6).contains(away) ? weekday : day)
        return (Self.format("HH:mm", date, calendar), bottom)
    }

    /// The whole thing in words, for hovering and beside the time field.
    /// The year only when it is not this one: the room is short.
    func fullText(now: Date = Date(), calendar: Calendar = .current) -> String {
        var pattern = "EEEE d MMMM"
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            pattern += " yyyy"
        }
        if !allDay { pattern += " HH:mm" }
        return Self.format(pattern, date, calendar).lowercased()
    }

    /// What the time field starts with. `WhenParser` reads it back.
    func editText(now: Date = Date(), calendar: Calendar = .current) -> String {
        var pattern = "d MMM"
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            pattern += " yyyy"
        }
        if !allDay { pattern += " HH:mm" }
        return Self.format(pattern, date, calendar).lowercased()
    }

    /// The right-click menu's offers.
    static func presets(now: Date = Date(), calendar: Calendar = .current) -> [(String, Reminder)] {
        func day(_ offset: Int, at hour: Int) -> Reminder {
            let base = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now))!
            return Reminder(
                date: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: base)!,
                allDay: false
            )
        }
        let toMonday = (9 - calendar.component(.weekday, from: now)) % 7
        var offers = [("in 1 hour", Reminder(date: now.addingTimeInterval(3600), allDay: false))]
        if calendar.component(.hour, from: now) < 20 { offers.append(("tonight", day(0, at: 20))) }
        offers.append(("tomorrow", day(1, at: 9)))
        offers.append(("next week", day(toMonday == 0 ? 7 : toMonday, at: 9)))
        return offers
    }

    /// English on purpose: the rest of the panel is.
    private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}
