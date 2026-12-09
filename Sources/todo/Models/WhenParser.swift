import Foundation

/// Reads times out of typed text. Small and predictable on purpose: what gets
/// underlined should never be a surprise, so a bare number is not a time and
/// short day names only count in the time field.
enum WhenParser {
    struct Match {
        let title: String
        let reminder: Reminder
        /// The words that were read, in the original text.
        let range: Range<String.Index>
    }

    /// A time at the start or end of a title. `nil` when there is none, or when
    /// the time words are all there is.
    static func split(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Match? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > 1 else { return nil }

        // Longest first, so "tomorrow at 5 pm" is not read as just "5 pm".
        for length in stride(from: min(6, words.count - 1), through: 1, by: -1) {
            for (phrase, rest) in [
                (words.suffix(length), words.dropLast(length)),
                (words.prefix(length), words.dropFirst(length)),
            ] {
                guard let reminder = read(phrase.map(String.init), field: false, now, calendar)
                else { continue }
                return Match(
                    title: rest.joined(separator: " "),
                    reminder: reminder,
                    range: phrase.first!.startIndex..<phrase.last!.endIndex
                )
            }
        }
        return nil
    }

    /// The whole of the time field.
    static func when(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> Reminder? {
        read(text.split(whereSeparator: \.isWhitespace).map(String.init), field: true, now, calendar)
    }

    // MARK: - Grammar

    private static let weekdays: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5,
        "friday": 6, "saturday": 7,
        "pazar": 1, "pazartesi": 2, "salı": 3, "sali": 3, "çarşamba": 4, "carsamba": 4,
        "perşembe": 5, "persembe": 5, "cuma": 6, "cumartesi": 7,
    ]
    private static let shortWeekdays: [String: Int] = [
        "sun": 1, "mon": 2, "tue": 3, "wed": 4, "thu": 5, "fri": 6, "sat": 7,
    ]
    private static let months = [
        "january", "february", "march", "april", "may", "june",
        "july", "august", "september", "october", "november", "december",
    ]

    private enum Day {
        case offset(Int)
        case weekday(Int)
        case date(day: Int, month: Int, year: Int?)
    }

    private static func read(
        _ words: [String], field: Bool, _ now: Date, _ calendar: Calendar
    ) -> Reminder? {
        let words = words.map { $0.lowercased() }
        guard !words.isEmpty else { return nil }

        if words.count == 3, words[0] == "in", let n = Int(words[1]), (1...999).contains(n) {
            let units: [String: Calendar.Component] = [
                "minute": .minute, "min": .minute, "hour": .hour, "day": .day, "week": .weekOfYear,
            ]
            let unit = words[2].hasSuffix("s") ? String(words[2].dropLast()) : words[2]
            guard let component = units[unit],
                  let date = calendar.date(byAdding: component, value: n, to: now) else { return nil }
            let timed = component == .minute || component == .hour
            return Reminder(date: timed ? date : calendar.startOfDay(for: date), allDay: !timed)
        }

        // "<day> [at] <time>", "<time> [<day>]", or either alone.
        for cut in 0...words.count {
            let head = Array(words[..<cut]), tail = Array(words[cut...])
            if !head.isEmpty, let day = day(head, field),
               tail.isEmpty || time(tail) != nil {
                return resolve(day, time(tail), now, calendar)
            }
            if !head.isEmpty, let clock = time(head) {
                if tail.isEmpty { return resolve(nil, clock, now, calendar) }
                if let day = day(tail, field) { return resolve(day, clock, now, calendar) }
            }
        }
        return nil
    }

    private static func day(_ words: [String], _ field: Bool) -> Day? {
        var words = words
        if words.first == "on" { words.removeFirst() }

        func month(_ word: String) -> Int? {
            months.firstIndex { $0 == word || $0.prefix(3) == word }.map { $0 + 1 }
        }
        func number(_ word: String) -> Int? {
            word.count <= 2 ? Int(word) : nil
        }

        if words.count == 1 {
            let word = words[0]
            if word == "today" || word == "bugün" || word == "bugun" { return .offset(0) }
            if word == "tomorrow" || word == "yarın" || word == "yarin" { return .offset(1) }
            if field, word == "tmrw" { return .offset(1) }
            if let weekday = weekdays[word] { return .weekday(weekday) }
            if field, let weekday = shortWeekdays[word] { return .weekday(weekday) }

            let parts = word.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count == 2 || parts.count == 3,
               let d = number(String(parts[0])), let m = number(String(parts[1])) {
                if parts.count == 2 { return .date(day: d, month: m, year: nil) }
                if parts[2].count == 4, let y = Int(parts[2]) { return .date(day: d, month: m, year: y) }
            }
            return nil
        }

        var year: Int?
        if words.count == 3, words[2].count == 4, let y = Int(words[2]), y >= 2000 {
            year = y
            words.removeLast()
        }
        guard words.count == 2 else { return nil }
        if let d = number(words[0]), let m = month(words[1]) { return .date(day: d, month: m, year: year) }
        if let m = month(words[0]), let d = number(words[1]) { return .date(day: d, month: m, year: year) }
        return nil
    }

    /// `17:00`, `5pm`, `5:30 pm`, optionally after "at".
    private static func time(_ words: [String]) -> (hour: Int, minute: Int)? {
        var words = words
        if words.first == "at" { words.removeFirst() }
        guard (1...2).contains(words.count) else { return nil }
        var text = words.joined()

        var half: String?
        for suffix in ["am", "pm"] where text.hasSuffix(suffix) {
            half = suffix
            text.removeLast(2)
        }
        // Two words are only ever "5 pm".
        if words.count == 2, half == nil || words[1] != half { return nil }

        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard (1...2).contains(parts.count), (1...2).contains(parts[0].count),
              var hour = Int(parts[0]) else { return nil }
        var minute = 0
        if parts.count == 2 {
            guard parts[1].count == 2, let m = Int(parts[1]), (0...59).contains(m) else { return nil }
            minute = m
        } else if half == nil {
            return nil
        }
        if let half {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        guard (0...23).contains(hour) else { return nil }
        return (hour, minute)
    }

    private static func resolve(
        _ day: Day?, _ clock: (hour: Int, minute: Int)?, _ now: Date, _ calendar: Calendar
    ) -> Reminder? {
        let today = calendar.startOfDay(for: now)
        func add(_ days: Int, to date: Date) -> Date {
            calendar.date(byAdding: .day, value: days, to: date)!
        }
        func timed(_ date: Date) -> Date {
            guard let clock else { return date }
            return calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: date)!
        }

        let date: Date
        switch day {
        case nil:
            // No day: the next time the clock reads this.
            date = timed(today) > now ? today : add(1, to: today)
        case .offset(let days):
            date = add(days, to: today)
        case .weekday(let weekday):
            var ahead = (weekday - calendar.component(.weekday, from: today) + 7) % 7
            if ahead == 0, clock == nil || timed(today) <= now { ahead = 7 }
            date = add(ahead, to: today)
        case .date(let d, let month, let year):
            func make(_ year: Int) -> Date? {
                let parts = DateComponents(year: year, month: month, day: d)
                // Calendar rolls 31/02 over into March; that is not a date.
                guard let made = calendar.date(from: parts),
                      calendar.component(.day, from: made) == d,
                      calendar.component(.month, from: made) == month else { return nil }
                return made
            }
            let current = calendar.component(.year, from: now)
            if let year {
                guard let made = make(year) else { return nil }
                date = made
            } else if let made = make(current), made >= today {
                date = made
            } else if let made = make(current + 1) {
                date = made
            } else {
                return nil
            }
        }
        return Reminder(date: timed(date), allDay: clock == nil)
    }
}
