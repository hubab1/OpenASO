import Foundation
import SwiftData

/// Writes the keywords that the page of an app shows, or their checks, as CSV.
struct KeywordCSVExport: Sendable {
    let appStoreID: Int64
    let appName: String
    let storefront: StorefrontFilter
    let searchText: String
    let state: KeywordWorkspaceState
    /// All keywords of the app with their checks, when the page has them already.
    var rows: [KeywordWorkspaceRow]?

    /// The keywords with their last check.
    func keywords(in modelContext: ModelContext) throws -> CSVExport {
        let keywords = try matchingKeywords(in: modelContext)
        return CSVExport(
            csv: TrackedKeywordCSVFormat.encode(rows: keywords.rows.map(csvRow)),
            contents: keywords.countText(keywords.rows.count),
            isEmpty: keywords.rows.isEmpty,
            emptyText: keywords.emptyText
        )
    }

    /// Every check in the chosen period, the oldest of each keyword first.
    func rankingHistory(in modelContext: ModelContext) throws -> CSVExport {
        let keywords = try matchingKeywords(in: modelContext)
        let cutoff = state.period.start() ?? .distantPast
        let histories = keywords.rows.map { ($0, $0.trendSnapshots.drop { $0.searchedAt < cutoff }) }.filter { !$1.isEmpty }
        let checkCount = histories.reduce(0) { $0 + $1.1.count }
        try Task.checkCancellation()
        return CSVExport(
            csv: CSVTable.encode(
                headers: Self.historyHeaders,
                rows: histories.lazy.flatMap { keyword, checks in historyCells(of: keyword, checks: checks) }
            ),
            contents: "\(keywords.countText(histories.count)), \(DisplayText.count(checkCount, "check"))",
            isEmpty: checkCount == 0,
            emptyText: keywords.rows.isEmpty ? keywords.emptyText : "These keywords were not checked in the chosen period."
        )
    }

    // MARK: - Keywords

    private struct Keywords {
        /// By name, country and device.
        let rows: [KeywordWorkspaceRow]
        /// How many the app has.
        let total: Int

        func countText(_ count: Int) -> String {
            count == total
                ? DisplayText.count(count, "keyword")
                : "\(count.formatted()) of \(DisplayText.count(total, "keyword"))"
        }

        var emptyText: String {
            total == 0 ? "This app has no keywords yet." : "No keyword matches the country, search and filters of the page."
        }
    }

    private func matchingKeywords(in modelContext: ModelContext) throws -> Keywords {
        let rows = try rows ?? KeywordWorkspaceLoader.load(appStoreID: appStoreID, in: modelContext).rows
        let page = KeywordWorkspacePage(
            RangedKeywords(rows, since: state.period.start(), sortOrder: []),
            options: KeywordWorkspaceOptions(
                storefront: storefront, searchText: searchText, state: state, showsChart: false
            )
        )
        let matchingIDs = Set(page.rows.map(\.id))
        let importedRanks = try ImportedRanks.fetch(appStoreID: appStoreID, in: modelContext)
        return Keywords(
            rows: rows.filter { matchingIDs.contains($0.id) }
                .map { $0.addingChecks(importedRanks[$0.id] ?? []) }
                .sorted { Self.order($0.track) < Self.order($1.track) },
            total: rows.count
        )
    }

    private static func order(_ keyword: KeywordTrackSnapshot) -> (String, String, String) {
        (keyword.term, keyword.storefront, keyword.platform.rawValue)
    }

    private func csvRow(for keyword: KeywordWorkspaceRow) -> TrackedKeywordCSVRow {
        let checks = keyword.trendSnapshots.suffix(2)
        let change = checks.count == 2 ? places(from: checks.first, to: checks.last) : nil
        return TrackedKeywordCSVRow(
            appName: CSVTable.text(appName),
            appID: String(appStoreID),
            platform: keyword.track.platform.rawValue,
            keyword: CSVTable.text(keyword.track.term),
            storeDomain: keyword.track.storefront,
            store: Self.storeName(of: keyword),
            note: CSVTable.text(keyword.track.notes),
            lastUpdate: CSVTable.string(from: checks.last?.searchedAt),
            ranking: checks.last?.rank.map(String.init) ?? "",
            change: change.map(String.init) ?? "",
            popularity: keyword.displayedPopularityScore.map(String.init) ?? "",
            difficulty: keyword.metrics?.difficultyScore.map(String.init) ?? "",
            appsInRanking: keyword.rankingAppCount.map(String.init) ?? "",
            tags: "",
            status: KeywordCheckStatus(checks.last).rawValue
        )
    }

    // MARK: - History

    private static let historyHeaders = [
        "App Name", "App Id", "Platform", "Keyword", "Store Domain", "Store", "Observed At", "Ranking", "Change",
        "Period Change", "Popularity", "Difficulty", "Apps in Ranking", "Source", "Error", "Status"
    ]

    /// - Parameter checks: The end of the keyword's checks.
    private func historyCells(
        of keyword: KeywordWorkspaceRow, checks: ArraySlice<KeywordRankingCrawlSummary>
    ) -> [[String]] {
        let track = keyword.track
        let names = [
            CSVTable.text(appName), String(appStoreID), track.platform.rawValue, CSVTable.text(track.term),
            track.storefront, Self.storeName(of: keyword)
        ]
        let popularity = keyword.displayedPopularityScore.map(String.init) ?? ""
        let difficulty = keyword.metrics?.difficultyScore.map(String.init) ?? ""
        let ranks = checks.map(CheckedRank.init)
        return zip(checks.indices, checks).map { index, check in
            let previous = index > 0 ? keyword.trendSnapshots[index - 1] : nil
            let periodChange = RankChange.over(ranks[...(index - checks.startIndex)])?.places
            return names + [
                CSVTable.string(from: check.searchedAt),
                check.rank.map(String.init) ?? "",
                Self.signed(places(from: previous, to: check)),
                Self.signed(periodChange),
                popularity,
                difficulty,
                String(check.resultCount),
                check.source.origin(ofRank: check.rank).rawValue,
                CSVTable.text(check.errorMessage),
                KeywordCheckStatus(check).rawValue
            ]
        }
    }

    // MARK: - Texts

    /// Places gained, nil when the two checks can't be compared.
    private func places(from earlier: KeywordRankingCrawlSummary?, to later: KeywordRankingCrawlSummary?) -> Int? {
        guard let earlier, let later else { return nil }
        return RankChange.between(CheckedRank(earlier), CheckedRank(later))?.places
    }

    private static func signed(_ places: Int?) -> String {
        places.map { $0 > 0 ? "+\($0)" : String($0) } ?? ""
    }

    private static func storeName(of keyword: KeywordWorkspaceRow) -> String {
        keyword.storefront?.title ?? keyword.track.storefront.uppercased()
    }
}

/// What the column "Status" says about a check.
enum KeywordCheckStatus: String {
    case ranked = "Ranked"
    case notRanked = "Not ranked"
    case notChecked = "Not checked yet"

    init(_ check: KeywordRankingCrawlSummary?) {
        self = switch check {
        case nil: .notChecked
        case let check?: check.rank == nil ? .notRanked : .ranked
        }
    }
}

private extension CheckedRank {
    init(_ check: KeywordRankingCrawlSummary) {
        self.init(rank: check.rank, source: check.source)
    }
}
