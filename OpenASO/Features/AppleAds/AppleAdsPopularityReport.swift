import Foundation

/// Which search terms a person wants to know the popularity of, where and for how long.
struct AppleAdsPopularityQuery: Equatable, Sendable {
    /// In small letters and with single spaces, as Apple writes them.
    let terms: [String]
    let countryCode: String
    let weekCount: Int

    /// The search terms in a text people typed or pasted.
    static func terms(in text: String) -> [String] {
        var seen: Set<String> = []
        return KeywordList.keywords(in: text)
            .map { $0.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { seen.insert($0).inserted }
    }

    /// "Last 4 Weeks", in the menu and above the trend.
    static func title(forWeeks weekCount: Int) -> String {
        "Last \(weekCount) Weeks"
    }

    /// "United States, last 4 weeks"
    var choiceText: String {
        "\(countryName), last \(weekCount) weeks"
    }

    var countryName: String { StorefrontCatalog.country(countryCode).name }
}

/// How popular one search term was in each week.
struct AppleAdsPopularityRow: Identifiable, Equatable, Sendable {
    struct GenreRank: Equatable, Sendable {
        let rank: Int
        /// Empty when Apple did not say it.
        let genre: String

        var text: String {
            genre.isEmpty ? "#\(rank)" : "#\(rank) in \(genre)"
        }
    }

    let term: String
    /// From 1 to 100 for each week of the report, nil where Apple has no data.
    let values: [Int?]
    /// The week of `popularity` and `ranks`. Not every search term has data for the latest week.
    let week: Date
    let isLatestWeek: Bool
    /// The best rank first.
    let ranks: [GenreRank]

    var id: String { term }

    /// The last value that Apple has.
    var popularity: Int? {
        values.last { $0 != nil } ?? nil
    }

    /// How much the popularity went up from the first week with data to the latest week.
    var change: Int? {
        let values = values.compactMap { $0 }
        guard isLatestWeek, values.count > 1, let first = values.first, let last = values.last else { return nil }
        return last - first
    }

    /// What the trend line shows, in words.
    var trendText: String {
        guard let popularity, let change else { return "Not enough data for a trend" }
        guard change != 0 else { return "Popularity is \(popularity), the same as in the first week" }
        return "Popularity went \(change > 0 ? "up" : "down") from \(popularity - change) to \(popularity)"
    }

    /// What VoiceOver calls the row.
    var accessibilityText: String {
        let popularityText = popularity.map { "popularity \($0) of 100" } ?? "no popularity"
        return ([term, popularityText] + ranks.map(\.text)).joined(separator: ", ")
    }

    var popularitySortValue: Int { popularity ?? 0 }
    var changeSortValue: Int { change ?? .min }
    var rankSortValue: Int { ranks.first?.rank ?? .max }
}

/// Apple's answer to a query, with one row for each search term.
struct AppleAdsPopularityReport: Equatable, Sendable {
    let query: AppleAdsPopularityQuery
    /// The first day of each week, the latest week last.
    let weeks: [Date]
    let rows: [AppleAdsPopularityRow]
    /// The search terms Apple has no data for.
    let missingTerms: [String]

    var latestWeek: Date? { weeks.last }

    /// - Parameters:
    ///   - values: One for each week, search term and genre, in any order.
    ///   - window: The weeks that were asked for. Apple leaves out weeks without data.
    init(
        _ query: AppleAdsPopularityQuery,
        values: [AppleAdsSearchTermPopularity],
        window: AppleAdsSearchTermPopularityWindow
    ) {
        let values = values.compactMap { value in
            value.week.flatMap(AppleAdsWeek.start).map { (week: $0, value: value) }
        }
        let weeks = AppleAdsWeek.weeks(from: window.start, including: Set(values.map(\.week)))
        var valuesByTerm = Dictionary(grouping: values) { $0.value.normalizedSearchTerm }

        var rows: [AppleAdsPopularityRow] = []
        var missingTerms: [String] = []
        for term in query.terms {
            if let values = valuesByTerm.removeValue(forKey: term) {
                rows.append(AppleAdsPopularityRow(term: term, weeks: weeks, values: values))
            } else {
                missingTerms.append(term)
            }
        }
        // Apple may write a search term differently.
        for (term, values) in valuesByTerm.sorted(by: { $0.key < $1.key }) {
            rows.append(AppleAdsPopularityRow(term: term, weeks: weeks, values: values))
        }

        self.query = query
        self.weeks = weeks
        self.rows = rows
        self.missingTerms = missingTerms
    }

    /// Search term, popularity, rank, genre and week for a spreadsheet.
    static func text(for rows: [AppleAdsPopularityRow]) -> String {
        rows.map { row in
            [
                row.term,
                row.popularity.map(String.init) ?? "",
                row.ranks.first.map { String($0.rank) } ?? "",
                row.ranks.first?.genre ?? "",
                row.week.formatted(AppleAdsWeek.dateFormat)
            ].joined(separator: "\t")
        }.joined(separator: "\n")
    }
}

private extension AppleAdsPopularityRow {
    init(term: String, weeks: [Date], values: [(week: Date, value: AppleAdsSearchTermPopularity)]) {
        let valuesByWeek = Dictionary(grouping: values, by: \.week)
        // Apple repeats the popularity for every genre of the search term.
        let popularities = weeks.map { valuesByWeek[$0]?.compactMap(\.value.popularity1to100).max() }
        let lastWeek = popularities.lastIndex { $0 != nil }.map { weeks[$0] }
            ?? weeks.last { valuesByWeek[$0] != nil }
            ?? values[0].week

        self.term = term
        self.values = popularities
        week = lastWeek
        isLatestWeek = lastWeek == weeks.last
        ranks = (valuesByWeek[lastWeek] ?? [])
            .compactMap { value in
                value.value.rankInGenre.map { GenreRank(rank: $0, genre: AppleAdsGenre.name(for: value.value.genre)) }
            }
            .sorted { ($0.rank, $0.genre) < ($1.rank, $1.genre) }
    }
}

/// What the page says about search terms without data.
extension AppleAdsPopularityReport {
    static let missingTermsNote =
        "Apple only reports terms with at least 500 searches and 10 impressions in the period."

    /// How many missing search terms the page names in one line.
    private static let namedTermCount = 5

    /// "No popularity data for these 3 terms in United States"
    var emptyTitle: String {
        guard missingTerms.count > 1 else {
            return "No popularity data for “\(missingTerms.first ?? "")” in \(query.countryName)"
        }
        return "No popularity data for these \(missingTerms.count.formatted()) terms in \(query.countryName)"
    }

    /// "No data: standup notes." or, with many of them, "No data: a, b, c, d, e and 12 more."
    var missingText: String? {
        guard !missingTerms.isEmpty else { return nil }
        let names = missingTerms.prefix(Self.namedTermCount).joined(separator: ", ")
        let moreCount = missingTerms.count - Self.namedTermCount
        return "No data: \(names)" + (moreCount > 0 ? " and \(moreCount.formatted()) more." : ".")
    }

    /// Those that `missingText` only counts.
    var moreMissingTerms: String? {
        let more = missingTerms.dropFirst(Self.namedTermCount)
        return more.isEmpty ? nil : more.joined(separator: ", ")
    }

    /// For VoiceOver when a search is finished.
    var summary: String {
        guard !rows.isEmpty else { return emptyTitle }
        return ["Popularity for \(DisplayText.count(rows.count, "search term")).", missingText]
            .compactMap { $0 }
            .joined(separator: " ")
    }
}

/// The weeks of Apple's popularity data. They start on Sunday and are named by that day.
enum AppleAdsWeek {
    /// "2026-12-13"
    static let dateFormat = Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()

    static func start(_ text: String) -> Date? {
        try? Date(text, strategy: dateFormat)
    }

    /// All weeks up to the last one with data, so that a missing one leaves a gap.
    static func weeks(from firstWeek: String, including weeksWithData: Set<Date>) -> [Date] {
        guard let lastWeek = weeksWithData.max() else { return [] }
        let firstWeek = start(firstWeek) ?? lastWeek
        let length: TimeInterval = 7 * 24 * 60 * 60
        return weeksWithData.union(stride(from: firstWeek, through: lastWeek, by: length)).sorted()
    }

    /// "13–19 Dec 2026", in the format of the Mac.
    static func text(for week: Date, locale: Locale = .autoupdatingCurrent) -> String {
        let style = Date.IntervalFormatStyle(
            date: .abbreviated, time: .omitted, locale: locale.withRegionOfFormats, timeZone: .gmt
        )
        return (week ..< week.addingTimeInterval(6 * 24 * 60 * 60)).formatted(style)
    }
}

private extension Locale {
    /// In System Settings the formats can belong to another region than the language, such as
    /// American English with British dates. Single dates follow that by themselves, intervals don't.
    var withRegionOfFormats: Locale {
        var components = Locale.Components(locale: self)
        components.languageComponents.region = region
        return Locale(components: components)
    }
}

/// Names for the genres in Apple's popularity data.
enum AppleAdsGenre {
    private static let names = [
        "FOOD_DRINK": "Food & Drink",
        "HEALTH_FITNESS": "Health & Fitness",
        "NEW_PUBLICATION": "News & Publications",
        "NEWS_PUBLICATION": "News & Publications",
        "PHOTO_VIDEO": "Photo & Video",
        "PRODUCTIVITY_UTILITIES": "Productivity & Utilities"
    ]

    /// "Social Networking" for "SOCIAL_NETWORKING".
    static func name(for code: String) -> String {
        if let name = names[code] { return name }
        guard code == code.uppercased() else { return code }
        return code.replacing("_", with: " ").capitalized
    }
}
