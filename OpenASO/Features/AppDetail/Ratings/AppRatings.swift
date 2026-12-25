import Foundation
import SwiftData

/// The ratings of one app: every check of every country.
struct AppRatings: Equatable, Sendable {
    struct Rating: Equatable, Sendable {
        /// Nil when the App Store did not say it.
        let count: Int?
        let average: Double?

        /// Apple sends 0 stars for an app without ratings. That is no average.
        init(count: Int?, average: Double?) {
            self.count = count
            self.average = count == 0 || average == 0 ? nil : average
        }
    }

    /// What the App Store showed at a time.
    struct Check: Equatable, Sendable {
        let date: Date
        let rating: Rating
    }

    static let empty = AppRatings([:])

    /// The checks of each country by its code, oldest first, one a day at most.
    let countries: [String: [Check]]
    /// All countries together, for each day on which one of them was checked.
    let worldwide: [Check]

    init(_ checks: [String: [Check]], calendar: Calendar = .current) {
        countries = checks.filter { !$0.value.isEmpty }.mapValues { Self.lastOfEachDay($0, calendar: calendar) }
        worldwide = Self.total(of: Array(countries.values), calendar: calendar)
    }

    /// - Parameter countryCode: Nil for all countries together.
    func checks(in countryCode: String?) -> [Check] {
        countryCode.map { countries[$0, default: []] } ?? worldwide
    }

    /// How many ratings each country has now, without those that have none.
    var counts: [String: Int] {
        countries.compactMapValues { checks in checks.last?.rating.count.flatMap { $0 > 0 ? $0 : nil } }
    }

    /// What a check did not find stays as it was before.
    private static func lastOfEachDay(_ checks: [Check], calendar: Calendar) -> [Check] {
        checks.sorted { $0.date < $1.date }.reduce(into: []) { days, check in
            let before = days.last
            if let before, calendar.isDate(before.date, inSameDayAs: check.date) { days.removeLast() }
            days.append(Check(date: check.date, rating: Rating(
                count: check.rating.count ?? before?.rating.count,
                average: check.rating.average ?? before?.rating.average
            )))
        }
    }

    /// A country counts with its last check until that day, and with its first
    /// one on the days before that. So the total only moves when ratings do, not
    /// when some countries were not checked or another one was added.
    private static func total(of countries: [[Check]], calendar: Calendar) -> [Check] {
        var days: [(end: Date, lastCheck: Date)] = []
        for date in countries.joined().map(\.date).sorted() {
            if let day = days.last, date < day.end {
                days[days.count - 1].lastCheck = date
            } else if let day = calendar.dateInterval(of: .day, for: date) {
                days.append((day.end, date))
            }
        }

        var totals = Array(repeating: RatingTotal(), count: days.count)
        for checks in countries {
            var current = 0
            for (index, day) in days.enumerated() {
                while current + 1 < checks.count, checks[current + 1].date < day.end { current += 1 }
                totals[index].add(checks[current].rating)
            }
        }
        return zip(days, totals).map { Check(date: $0.lastCheck, rating: $1.rating) }
    }
}

/// Adds up the ratings of several countries.
private struct RatingTotal {
    private var count: Int?
    /// The ratings that came with an average, and their stars.
    private var averagedCount = 0
    private var stars = 0.0

    mutating func add(_ rating: AppRatings.Rating) {
        guard let count = rating.count else { return }
        self.count = (self.count ?? 0) + count
        guard let average = rating.average else { return }
        averagedCount += count
        stars += Double(count) * average
    }

    /// Its average counts every single rating once.
    var rating: AppRatings.Rating {
        AppRatings.Rating(count: count, average: averagedCount > 0 ? stars / Double(averagedCount) : nil)
    }
}

extension AppRatings {
    static func load(appStoreID: Int64, in modelContext: ModelContext) throws -> AppRatings {
        let latest = try modelContext.fetch(FetchDescriptor<LatestAppRating>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        ))
        return AppRatings(latest: latest, history: try RatingHistoryStore.fetch(appStoreIDs: [appStoreID], in: modelContext))
    }

    /// The latest ratings usually are the end of the history as well.
    init(latest: [LatestAppRating], history: [RatingHistoryRecord]) {
        var checks = Dictionary(grouping: history, by: \.storefront).mapValues { records in
            records.map {
                Check(date: $0.observedAt, rating: Rating(count: $0.ratingCount, average: $0.averageRating))
            }
        }
        for latest in latest {
            checks[latest.storefront, default: []].append(Check(
                date: latest.observedAt, rating: Rating(count: latest.ratingCount, average: latest.exactAverageRating)
            ))
        }
        self.init(checks)
    }
}
