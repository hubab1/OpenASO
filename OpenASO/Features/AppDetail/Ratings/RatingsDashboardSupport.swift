import SwiftUI

/// The ratings of one country or all of them, as the page shows them.
struct RatingsDashboardModel: Equatable {
    /// The country with the most ratings first.
    let rows: [RatingsStorefrontRow]
    let ratingCount: Int
    let ratingCountTrend: Int?
    let averageRating: Double?
    let averageRatingTrend: Double?

    init(_ ratings: AppRatings, storefront: StorefrontFilter, searchText: String) {
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = storefront.definitions.compactMap { definition -> RatingsStorefrontRow? in
            guard let country = ratings.countries[definition.code],
                  country.latest.count.map({ $0 > 0 }) ?? (country.latest.average != nil),
                  searchText.isEmpty
                    || definition.name.localizedCaseInsensitiveContains(searchText)
                    || definition.code.localizedCaseInsensitiveContains(searchText)
            else { return nil }
            return RatingsStorefrontRow(definition, country)
        }
        .sorted {
            let (count, otherCount) = ($0.ratingCount ?? 0, $1.ratingCount ?? 0)
            return count == otherCount
                ? $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                : count > otherCount
        }
        let countries = rows.compactMap { ratings.countries[$0.storefront] }
        let total = RatingTotal(countries.map(\.latest))
        let trends = rows.compactMap(\.ratingCountTrend)

        // Only compares countries that were checked before.
        let earlier = RatingTotal(countries.compactMap(\.previous))
        let now = RatingTotal(countries.filter { $0.previous != nil }.map(\.latest))

        self.rows = rows
        ratingCount = total.averagedCount
        ratingCountTrend = trends.isEmpty ? nil : trends.reduce(0, +)
        averageRating = total.average
        averageRatingTrend = now.average.flatMap { now in earlier.average.map { now - $0 } }
    }
}

struct RatingsStorefrontRow: Identifiable, Equatable {
    let storefront: String
    let title: String
    let flagEmoji: String
    let ratingCount: Int?
    let ratingCountTrend: Int?
    let averageRating: Double?
    let averageRatingTrend: Double?

    var id: String { storefront }
    var titleSortValue: String { title }
    var ratingCountSortValue: Int { ratingCount ?? -1 }
    var averageRatingSortValue: Double { averageRating ?? -1 }

    init(_ definition: StorefrontDefinition, _ country: AppRatings.Country) {
        storefront = definition.code
        title = definition.name
        flagEmoji = definition.flagEmoji
        ratingCount = country.latest.count
        averageRating = country.latest.average
        ratingCountTrend = country.latest.count.flatMap { now in country.previous?.count.map { now - $0 } }
        averageRatingTrend = country.latest.average.flatMap { now in country.previous?.average.map { now - $0 } }
    }
}

extension StorefrontFilter {
    var storefrontCode: String? {
        switch self {
        case .all:
            return nil
        case .storefront(let code, _):
            return code
        }
    }

    var definitions: [StorefrontDefinition] {
        switch self {
        case .all:
            return StorefrontCatalog.definitions
        case .storefront(let code, let title):
            let code = code.lowercased()
            return [
                StorefrontCatalog.definitionsByCode[code]
                    ?? StorefrontDefinition(code: code, name: shortTitle, flagEmoji: icon, title: title)
            ]
        }
    }
}

struct RatingTrendValue {
    enum Direction {
        case up
        case down
    }

    let direction: Direction
    let value: String

    var systemImage: String {
        switch direction {
        case .up:
            return "arrow.up"
        case .down:
            return "arrow.down"
        }
    }

    var color: Color {
        switch direction {
        case .up:
            return .green
        case .down:
            return .red
        }
    }
}

extension Optional where Wrapped == Int {
    var formattedCountTrend: RatingTrendValue? {
        guard let self else { return nil }
        if self > 0 {
            return RatingTrendValue(direction: .up, value: self.formatted())
        }
        if self < 0 {
            return RatingTrendValue(direction: .down, value: abs(self).formatted())
        }
        return nil
    }
}

extension Optional where Wrapped == Double {
    var formattedRating: String {
        guard let self else { return "-" }
        return self.formatted(.number.precision(.fractionLength(2)))
    }

    var formattedRatingTrend: RatingTrendValue? {
        guard let self else { return nil }
        let displayedMagnitude = ((abs(self) * 100) + 0.000000001).rounded() / 100
        guard displayedMagnitude > 0 else { return nil }

        if self > 0 {
            return RatingTrendValue(
                direction: .up,
                value: displayedMagnitude.formatted(.number.precision(.fractionLength(2)))
            )
        }
        if self < 0 {
            return RatingTrendValue(
                direction: .down,
                value: displayedMagnitude.formatted(.number.precision(.fractionLength(2)))
            )
        }
        return nil
    }
}
