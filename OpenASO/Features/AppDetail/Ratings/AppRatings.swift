import Foundation
import SwiftData

enum RatingsMetric: String, CaseIterable, Identifiable {
    case ratingCount
    case averageRating

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ratingCount:
            return "Ratings Count"
        case .averageRating:
            return "Average Rating"
        }
    }

    func value(of rating: AppRatings.Rating) -> Double? {
        switch self {
        case .ratingCount:
            return rating.count.map(Double.init)
        case .averageRating:
            return rating.average
        }
    }
}

struct RatingHistoryPoint: Equatable {
    let date: Date
    let value: Double
}

/// The ratings of one app: those of every country and how they changed.
struct AppRatings: Equatable, Sendable {
    struct Rating: Equatable, Sendable {
        let count: Int?
        let average: Double?
    }

    struct Country: Equatable, Sendable {
        let latest: Rating
        /// From an earlier day, or from an earlier check of the same day.
        let previous: Rating?
    }

    private struct Day: Equatable, Sendable {
        let date: Date
        let rating: Rating
    }

    static let empty = AppRatings(latest: [], history: [])

    /// The current ratings by country code.
    let countries: [String: Country]
    private let days: [String: [Day]]
    /// All countries together.
    private let worldwideDays: [Day]

    /// One value for each day, oldest first.
    func history(of metric: RatingsMetric, in storefront: StorefrontFilter) -> [RatingHistoryPoint] {
        let days = storefront.storefrontCode.map { self.days[$0, default: []] } ?? worldwideDays
        return days.compactMap { day in
            metric.value(of: day.rating).map { RatingHistoryPoint(date: day.date, value: $0) }
        }
    }
}

extension AppRatings {
    static func load(appStoreID: Int64, in modelContext: ModelContext) throws -> AppRatings {
        let latest = try modelContext.fetch(FetchDescriptor<LatestAppRating>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        ))
        return AppRatings(latest: latest, history: try RatingHistoryStore.fetch(appStoreIDs: [appStoreID], in: modelContext))
    }

    init(latest: [LatestAppRating], history: [RatingHistoryRecord]) {
        let histories = Dictionary(grouping: history, by: \.storefront)
        countries = Dictionary(latest.map { latest in
            let previous = histories[latest.storefront, default: []]
                .filter { $0.ratingDate != latest.ratingDate || $0.observedAt < latest.observedAt }
                .max { ($0.ratingDate, $0.observedAt) < ($1.ratingDate, $1.observedAt) }
            return (latest.storefront, Country(
                latest: Rating(count: latest.ratingCount, average: latest.averageRating),
                previous: previous.map(Rating.init)
            ))
        }) { first, _ in first }

        // Many countries share a day.
        let dates = Dictionary(uniqueKeysWithValues: Set(history.map(\.ratingDate)).compactMap { ratingDate in
            Self.noon(of: ratingDate).map { (ratingDate, $0) }
        })
        days = histories.mapValues { records in
            records.compactMap { record in
                dates[record.ratingDate].map { Day(date: $0, rating: Rating(record)) }
            }
            .sorted { $0.date < $1.date }
        }
        worldwideDays = Dictionary(grouping: history, by: \.ratingDate).compactMap { ratingDate, records in
            let total = RatingTotal(records.map(Rating.init))
            return dates[ratingDate].map { Day(date: $0, rating: Rating(count: total.count, average: total.average)) }
        }
        .sorted { $0.date < $1.date }
    }

    private static func noon(of ratingDate: String) -> Date? {
        let parts = ratingDate.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }
}

private extension AppRatings.Rating {
    init(_ record: RatingHistoryRecord) {
        self.init(count: record.ratingCount, average: record.averageRating)
    }
}

/// Several ratings added up. Nil stands for nothing to add up.
struct RatingTotal {
    let count: Int?
    /// The ratings that came with an average.
    let averagedCount: Int
    /// Counts every single rating once.
    let average: Double?

    init(_ ratings: [AppRatings.Rating]) {
        let counts = ratings.compactMap(\.count).filter { $0 > 0 }
        count = counts.isEmpty ? nil : counts.reduce(0, +)

        var stars = 0.0
        var averagedCount = 0
        for rating in ratings {
            guard let count = rating.count, let average = rating.average else { continue }
            stars += Double(count) * average
            averagedCount += count
        }
        self.averagedCount = averagedCount
        average = averagedCount > 0 ? stars / Double(averagedCount) : nil
    }
}
