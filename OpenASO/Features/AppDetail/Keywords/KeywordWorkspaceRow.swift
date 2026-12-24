import Foundation

/// A tracked keyword with its checks and its popularity.
struct KeywordWorkspaceRow: Identifiable, Equatable, Sendable {
    private(set) var track: KeywordTrackSnapshot
    let storefront: StorefrontDefinition?
    let metrics: KeywordMetricsSnapshot?
    let refreshStatus: KeywordRefreshStatusSnapshot
    let latestSnapshot: KeywordRankingCrawlSummary?
    /// Oldest first.
    private(set) var trendSnapshots: [KeywordRankingCrawlSummary]
    /// The ranks of these checks, without those that did not find the app.
    private(set) var trendPoints: [Int]
    /// What happened over all checks in `trendSnapshots`.
    private(set) var movement: KeywordMovement?
    /// What happened since the check before the last one.
    let lastMovement: KeywordMovement?
    let rankingApps: [KeywordRankingAppSummary]

    var currentRank: Int? { latestSnapshot?.rank }

    /// A row with the complete history, oldest first.
    init(
        track: KeywordTrackSnapshot,
        storefront: StorefrontDefinition?,
        metrics: KeywordMetricsSnapshot?,
        refreshStatus: KeywordRefreshStatusSnapshot = .empty,
        history: [KeywordRankingCrawlSummary],
        rankingApps: [KeywordRankingAppSummary]
    ) {
        self.track = track
        self.storefront = storefront
        self.metrics = metrics
        self.refreshStatus = refreshStatus
        latestSnapshot = history.last
        self.rankingApps = rankingApps
        trendSnapshots = history
        trendPoints = history.compactMap(\.rank)
        movement = KeywordMovement(history)
        lastMovement = KeywordMovement(history.suffix(2))
    }

    init(
        track: KeywordTrackSnapshot,
        storefront: StorefrontDefinition?,
        metrics: KeywordMetricsSnapshot?,
        refreshStatus: KeywordRefreshStatusSnapshot = .empty,
        latestSnapshot: KeywordRankingCrawlSummary?,
        trendSnapshots: [KeywordRankingCrawlSummary],
        rankingApps: [KeywordRankingAppSummary]
    ) {
        self.track = track
        self.storefront = storefront
        self.metrics = metrics
        self.refreshStatus = refreshStatus
        self.latestSnapshot = latestSnapshot
        self.rankingApps = rankingApps
        let history = trendSnapshots.sorted { lhs, rhs in
            if lhs.searchedAt == rhs.searchedAt {
                return lhs.id < rhs.id
            }
            return lhs.searchedAt < rhs.searchedAt
        }
        self.trendSnapshots = history
        trendPoints = history.compactMap(\.rank)
        movement = KeywordMovement(history)
        lastMovement = KeywordMovement(history.suffix(2))
    }

    /// The same keyword with only the searches since `cutoff` in its trend. The
    /// newest rank stays, even when it is older than that.
    func limitingTrend(to cutoff: Date?) -> Self {
        // Histories are long, and most periods only reach back a few days. So
        // this begins at the newest search.
        guard let cutoff, let newestLeftOut = trendSnapshots.lastIndex(where: { $0.searchedAt < cutoff }) else { return self }
        var row = self
        row.trendSnapshots = Array(trendSnapshots[(newestLeftOut + 1)...])
        row.trendPoints = row.trendSnapshots.compactMap(\.rank)
        row.movement = KeywordMovement(row.trendSnapshots)
        return row
    }

    func replacingNotes(with notes: String) -> Self {
        var row = self
        row.track = track.replacingNotes(with: notes)
        return row
    }

    init(
        track: TrackedAppKeyword,
        storefront: StorefrontDefinition?,
        metrics: KeywordMetricsSnapshot?,
        refreshStatus: KeywordRefreshStatusSnapshot = .empty,
        latestSnapshot: KeywordRankingCrawlSummary?,
        trendSnapshots: [KeywordRankingCrawlSummary],
        rankingApps: [KeywordRankingAppSummary]
    ) {
        self.init(
            track: KeywordTrackSnapshot(track),
            storefront: storefront,
            metrics: metrics,
            refreshStatus: refreshStatus,
            latestSnapshot: latestSnapshot,
            trendSnapshots: trendSnapshots,
            rankingApps: rankingApps
        )
    }

    init(
        track: TrackedAppKeyword,
        storefront: StorefrontDefinition?,
        metrics: KeywordDailyMetric?,
        refreshStatus: KeywordRefreshStatusSnapshot = .empty,
        latestSnapshot: KeywordRankingCrawlSummary?,
        trendSnapshots: [KeywordRankingCrawlSummary],
        rankingApps: [KeywordRankingAppSummary]
    ) {
        self.init(
            track: track,
            storefront: storefront,
            metrics: metrics.map(KeywordMetricsSnapshot.init),
            refreshStatus: refreshStatus,
            latestSnapshot: latestSnapshot,
            trendSnapshots: trendSnapshots,
            rankingApps: rankingApps
        )
    }

    init(
        track: TrackedAppKeyword,
        storefront: StorefrontDefinition?,
        metrics: KeywordDailyMetric?,
        refreshStatus: KeywordRefreshStatusSnapshot = .empty,
        latestSnapshot: TrackedKeywordDailyRanking?,
        trendSnapshots: [TrackedKeywordDailyRanking],
        rankingApps: [TrackedKeywordRankedResult]
    ) {
        self.init(
            track: track,
            storefront: storefront,
            metrics: metrics.map(KeywordMetricsSnapshot.init),
            refreshStatus: refreshStatus,
            latestSnapshot: latestSnapshot.map(KeywordRankingCrawlSummary.init),
            trendSnapshots: trendSnapshots.map(KeywordRankingCrawlSummary.init),
            rankingApps: rankingApps.map(KeywordRankingAppSummary.init)
        )
    }

    var id: String { track.identityKey }

    /// The number of places won over all checks in `trendSnapshots`, below zero
    /// for lost ones. Nil when nobody can tell it, see `RankChange`.
    var trendDelta: Int? { movement?.places }

    var positionSortValue: Int { currentRank ?? .max }

    // MARK: - Popularity

    var displayedPopularityScore: Int? {
        popularityMessage?.hasPrefix("Popularity unavailable.") == true ? nil : metrics?.popularityScore
    }

    var popularitySortValue: Int { displayedPopularityScore ?? -1 }

    /// Why the last request to Apple Ads gave no popularity. Nil when it did.
    var popularityMessage: String? {
        if let message = refreshStatus.popularityMessage { return message }
        // Older versions kept one message for everything.
        if let message = track.statusMessage, !message.isEmpty,
           TrackedKeywordRefreshStatusStore.domain(forLegacyMessage: message) == .popularity {
            return message
        }
        guard let notes = metrics?.notes, !notes.isEmpty,
              metrics?.popularityScore == nil, metrics?.difficultyScore == nil
        else { return nil }
        return "Popularity failed to fetch. \(notes)"
    }

    // MARK: - Ranking

    var rankingAppCount: Int? {
        track.rankingAppCount ?? latestSnapshot?.resultCount
    }

    var remainingRankingAppCount: Int? {
        // An imported count can be any number.
        rankingAppCount.map { $0 > rankingApps.count ? $0 - rankingApps.count : 0 }
    }
}
