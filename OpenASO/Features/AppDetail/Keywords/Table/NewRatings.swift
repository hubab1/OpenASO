import Foundation

/// How many new ratings an app got in the last 30 days, counted from its rating checks of these days.
struct NewRatings: Equatable, Sendable {
    /// The number of ratings on one day.
    struct Check: Equatable, Sendable {
        /// Written as the store files it, such as "2026-12-24".
        let day: String
        let ratingCount: Int
    }

    static let dayCount = 30
    static let daysPerBar = 2

    /// New ratings per day for every two days, the oldest first. Nil for days before the first
    /// or after the last check.
    let bars: [Double?]
    /// Nil until there are two checks.
    let total: Int?
    /// The days between the first and the last check.
    let coveredDays: Int

    /// - Parameter checks: In any order. Older ones than 30 days don't count.
    init(checks: [Check], calendar: RatingCalendar) {
        let ages = checks.compactMap { check in
            calendar.age(of: check.day).map { (age: $0, ratingCount: check.ratingCount) }
        }
        // Today's check may still be to come. Then the 30 days end with yesterday's.
        let end = ages.map(\.age).min() == 1 ? 1 : 0
        let counted = ages.filter { $0.age - end <= Self.dayCount }.sorted { $0.age > $1.age }

        var total = 0
        var newRatingsByDay = [Double?](repeating: nil, count: Self.dayCount)
        for (older, newer) in zip(counted, counted.dropFirst()) where older.age > newer.age {
            // Apple also removes ratings, which are no new ones.
            let newRatings = max(0, newer.ratingCount - older.ratingCount)
            total += newRatings
            // Nobody knows on which day they came when days were left out, so each gets the same share.
            for age in newer.age ..< older.age {
                newRatingsByDay[Self.dayCount - 1 - (age - end)] = Double(newRatings) / Double(older.age - newer.age)
            }
        }

        coveredDays = (counted.first?.age ?? 0) - (counted.last?.age ?? 0)
        self.total = coveredDays > 0 ? total : nil
        bars = stride(from: 0, to: Self.dayCount, by: Self.daysPerBar).map { start in
            let days = newRatingsByDay[start ..< start + Self.daysPerBar].compactMap { $0 }
            return days.isEmpty ? nil : days.reduce(0, +) / Double(days.count)
        }
    }

    /// The exact number and its period, for the tooltip and for VoiceOver.
    var explanation: String {
        guard let total else { return "New ratings are not known yet. That takes checks on two different days." }
        let newRatings = DisplayText.count(total, "new rating")
        return coveredDays >= Self.dayCount
            ? "\(newRatings) in the last \(Self.dayCount) days"
            : "\(newRatings) so far. There are checks for \(coveredDays) of \(Self.dayCount) days."
    }
}

/// Tells how long ago a rating check was filed. Made once for a whole list, because it writes the days as text.
struct RatingCalendar {
    private let ages: [String: Int]

    init(now: Date = .now) {
        // One day more than the 30, in case today's check is still to come.
        ages = Dictionary(uniqueKeysWithValues: (0 ... NewRatings.dayCount + 1).map { age in
            (LatestAppRating.ratingDateString(for: now.addingTimeInterval(TimeInterval(-age) * 86_400)), age)
        })
    }

    /// Nil for days that are too long ago.
    func age(of day: String) -> Int? {
        ages[day]
    }
}
