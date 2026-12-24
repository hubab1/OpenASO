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

    /// A calendar day such as "17 Feb 2018".
    static func day(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .omitted)
    }

    /// Day and time, for the tooltip of an age.
    static func moment(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "23m ago". Counts only full minutes, so that the text does not have to change every second.
    static func age(of date: Date, now: Date = .now) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h ago" }
        let days = hours / 24
        if days < 7 { return "\(days)d ago" }
        if days < 35 { return "\(days / 7)w ago" }
        if days < 365 { return "\(days / 30)mo ago" }
        return "\(days / 365)y ago"
    }
}
