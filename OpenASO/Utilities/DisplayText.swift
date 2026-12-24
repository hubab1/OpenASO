import Foundation

/// How the app writes numbers, dates and missing values, the same on every page.
enum DisplayText {
    /// Stands in tables where a value is missing.
    static let missing = "–"

    /// "1 keyword", "1,080 checks" or, with its own plural, "2 countries".
    static func count(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(count.formatted()) \(count == 1 ? singular : plural ?? singular + "s")"
    }

    /// "Granola" for "Granola - AI Meeting Notes", for titles and buttons.
    static func shortAppName(_ name: String) -> String {
        let ends = [" - ", " – ", " — ", " | ", ": "].compactMap { name.range(of: $0)?.lowerBound }
        let shortName = name[..<(ends.min() ?? name.endIndex)].trimmingCharacters(in: .whitespaces)
        return shortName.isEmpty ? name : shortName
    }

    /// The short names of several apps. Two that would look the same keep their full names.
    static func shortAppNames(_ names: [String]) -> [String] {
        let counts = Dictionary(grouping: names, by: shortAppName).mapValues { Set($0).count }
        return names.map { counts[shortAppName($0), default: 1] > 1 ? $0 : shortAppName($0) }
    }

    /// A calendar day such as "17 Feb 2018".
    static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Day and time, for the tooltip of an age.
    static func moment(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// A full hour of the day in the time format of the Mac: "05:00" or "5 AM".
    static func hour(_ hour: Int, locale: Locale = .autoupdatingCurrent) -> String {
        // A day without clock changes, because on some real days an hour is missing.
        let date = Date(timeIntervalSinceReferenceDate: TimeInterval(hour * 60 * 60))
        let style = Date.FormatStyle(locale: locale, timeZone: .gmt)
        switch locale.hourCycle {
        case .oneToTwelve, .zeroToEleven:
            return date.formatted(style.hour(.defaultDigits(amPM: .abbreviated)))
        default:
            return date.formatted(style.hour().minute())
        }
    }

    /// "today at 05:04", "yesterday at 22:04", "23 Dec at 22:04" or, in another year, "23 Dec 2025 at 22:04".
    static func dayAndTime(
        _ date: Date,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let time = date.formatted(style.hour().minute())
        let days = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
        ).day
        let day = switch days {
        case -1: "yesterday"
        case 0: "today"
        case 1: "tomorrow"
        default:
            calendar.isDate(date, equalTo: now, toGranularity: .year)
                ? date.formatted(style.day().month(.abbreviated))
                : date.formatted(style.day().month(.abbreviated).year())
        }
        return "\(day) at \(time)"
    }

    /// "23m ago". Counts only full minutes, so that the text does not have to change every second.
    static func age(of date: Date, now: Date = .now) -> String {
        guard let (count, unit) = fullUnits(from: date, to: now) else { return "just now" }
        return "\(count)\(unit == "month" ? "mo" : unit.prefix(1)) ago"
    }

    /// The same for VoiceOver: "23 minutes ago".
    static func spokenAge(of date: Date, now: Date = .now) -> String {
        guard let (count, unit) = fullUnits(from: date, to: now) else { return "just now" }
        return "\(Self.count(count, unit)) ago"
    }

    /// Nil for less than a minute.
    private static func fullUnits(from start: Date, to end: Date) -> (count: Int, unit: String)? {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        if minutes < 1 { return nil }
        if minutes < 60 { return (minutes, "minute") }
        let hours = minutes / 60
        if hours < 24 { return (hours, "hour") }
        let days = hours / 24
        if days < 7 { return (days, "day") }
        if days < 35 { return (days / 7, "week") }
        if days < 365 { return (days / 30, "month") }
        return (days / 365, "year")
    }
}
