import Foundation
import SwiftData

/// An app as the page "All Apps" lists it.
struct AllAppsApp: Identifiable, Hashable, Sendable {
    let id: Int64
    let name: String
    let iconURLString: String?
}

/// A keyword that moved.
struct AllAppsRow: Identifiable, Equatable, Sendable {
    let app: AllAppsApp
    /// With the checks of the chosen span only.
    let keyword: KeywordWorkspaceRow
    let change: KeywordChange
    let changeText: KeywordChangeText
    let rankText: KeywordRankText

    var id: String { keyword.id }

    /// Nil when the keyword did not move.
    /// - Parameter period: Nil since the last check.
    init?(_ keyword: KeywordWorkspaceRow, of app: AllAppsApp, period: Period?) {
        change = KeywordChange(keyword.trendSnapshots[...])
        guard KeywordChange.moves.contains(change) else { return nil }
        self.app = app
        self.keyword = keyword
        changeText = period.map { KeywordChangeText(keyword, period: $0) }
            ?? KeywordChangeText(sinceLastCheck: keyword)
        rankText = KeywordRankText(keyword, isChecking: false)
    }

    // What the columns are sorted by.
    var appSortValue: String { app.name }
    var keywordSortValue: String { keyword.track.term }
    var countrySortValue: String { StorefrontCatalog.country(keyword.track.storefront).name }
    var rankSortValue: Int? { keyword.currentRank }
    var popularitySortValue: Int? { keyword.displayedPopularityScore }
    var checkedSortValue: Date? { keyword.latestSnapshot?.searchedAt }

    /// Lost keywords first, the best lost rank on top, then new ones, then the
    /// biggest moves in either direction.
    var changeSortValue: Int {
        switch keyword.movement {
        case .droppedOut(let rank): rank
        case .new: 1_000 + (keyword.currentRank ?? 0)
        case .up(let places), .down(let places): 3_000 - (places ?? 1)
        case .same, nil: 3_000
        }
    }
}

extension KeywordChangeText {
    /// The change since the check before the last one.
    /// - Parameter row: With its last two checks.
    init(sinceLastCheck row: KeywordWorkspaceRow) {
        let text = KeywordChangeText(row, period: .allTime)
        self.text = text.text
        direction = text.direction
        // With only two checks, the first one is the one before the last.
        help = text.help.replacing("the first check", with: "the last check")
        spokenText = text.spokenText.replacing("the first check", with: "the last check")
    }
}

/// What moved in all apps in the chosen span.
struct AllAppsContent: Equatable, Sendable {
    /// All tracked apps in the order of the sidebar.
    var apps: [AllAppsApp] = []
    var rows: [AllAppsRow] = []
    var keywordCount = 0
    /// The keywords with at least two checks in the span.
    var comparedCount = 0

    /// - Parameter period: Nil since the last check.
    static func load(period: Period?, now: Date = .now, in context: ModelContext) throws -> AllAppsContent {
        let span: AllAppsCheckReader.Span = period.map { .since($0.start(endingAt: now)) } ?? .lastTwoChecks
        let keywords = try AllAppsCheckReader.read(span, now: now, in: context)
        let apps = try context.fetch(FetchDescriptor<TrackedApp>(
            sortBy: [SortDescriptor(\.sidebarSortOrder), SortDescriptor(\.appStoreID)]
        )).map { AllAppsApp(id: $0.appStoreID, name: $0.name, iconURLString: $0.storeApp.iconURLString) }
        try Task.checkCancellation()

        let moved = keywords.filter { KeywordChange.moves.contains(KeywordChange($0.checks[...])) }
        return AllAppsContent(
            apps: apps,
            rows: try rows(for: moved, of: apps, period: period, in: context),
            keywordCount: keywords.count,
            comparedCount: keywords.count { $0.checks.count > 1 }
        )
    }

    private static func rows(
        for keywords: [TrackedKeywordChecks], of apps: [AllAppsApp], period: Period?, in context: ModelContext
    ) throws -> [AllAppsRow] {
        let container = context.container
        let apps = Dictionary(apps.map { ($0.id, $0) }) { first, _ in first }
        return try keywords.batches(of: 250).concurrentMap(batchSize: 1) { keywords -> [AllAppsRow] in
            let context = ModelContext(container)
            let ids = keywords.map(\.keywordID)
            let tracks = try context.fetch(FetchDescriptor<TrackedAppKeyword>(
                predicate: #Predicate { ids.contains($0.identityKey) }
            )).map(KeywordTrackSnapshot.init)
            let tracksByID = Dictionary(tracks.map { (ExactText($0.identityKey), $0) }) { first, _ in first }
            let metricsByQuery = try KeywordMetricsSnapshot.map(for: keywords.map(\.queryKey), in: context)
            let statuses = try TrackedKeywordRefreshStatusStore.snapshots(for: ids, in: context)

            return keywords.compactMap { keyword in
                guard let app = apps[keyword.appStoreID], let track = tracksByID[keyword.keywordID] else { return nil }
                return AllAppsRow(
                    KeywordWorkspaceRow(
                        track: track,
                        storefront: StorefrontCatalog.definitionsByCode[track.storefront],
                        metrics: metricsByQuery[track.queryKey],
                        refreshStatus: TrackedKeywordRefreshStatusStore.snapshot(
                            trackCreatedAt: track.createdAt,
                            legacyMessage: track.statusMessage,
                            legacyUpdatedAt: track.lastRefreshAt ?? track.createdAt,
                            persisted: statuses[track.identityKey]
                        ),
                        history: keyword.checks,
                        rankingApps: []
                    ),
                    of: app, period: period
                )
            }
        }.flatMap { $0 }
    }
}
