import Foundation
import SwiftData

struct KeywordTrackSnapshot: Identifiable, Equatable, Hashable, Sendable {
    let identityKey: String
    let appStoreID: Int64
    let queryKey: String
    let term: String
    let storefront: String
    let platform: AppPlatform
    let rankingAppCount: Int?
    let lastRefreshAt: Date?
    private(set) var notes: String
    let statusMessage: String?
    let createdAt: Date

    init(
        identityKey: String,
        appStoreID: Int64,
        queryKey: String,
        term: String,
        storefront: String,
        platform: AppPlatform,
        rankingAppCount: Int?,
        lastRefreshAt: Date?,
        notes: String,
        statusMessage: String?,
        createdAt: Date
    ) {
        self.identityKey = identityKey
        self.appStoreID = appStoreID
        self.queryKey = queryKey
        self.term = term
        self.storefront = storefront
        self.platform = platform
        self.rankingAppCount = rankingAppCount
        self.lastRefreshAt = lastRefreshAt
        self.notes = notes
        self.statusMessage = statusMessage
        self.createdAt = createdAt
    }

    init(_ track: TrackedAppKeyword) {
        self.init(
            identityKey: track.identityKey,
            appStoreID: track.appStoreID,
            queryKey: track.queryKey,
            term: track.term,
            storefront: track.storefront,
            platform: track.platform,
            rankingAppCount: track.rankingAppCount,
            lastRefreshAt: track.lastRefreshAt,
            notes: track.notes,
            statusMessage: track.statusMessage,
            createdAt: track.createdAt
        )
    }

    var id: String { identityKey }

    func replacingNotes(with notes: String) -> Self {
        var track = self
        track.notes = notes
        return track
    }
}

struct KeywordMetricsSnapshot: Equatable, Sendable {
    let popularityScore: Int?
    let difficultyScore: Int?
    let updatedAt: Date
    let notes: String?

    init(
        popularityScore: Int?,
        difficultyScore: Int?,
        updatedAt: Date,
        notes: String?
    ) {
        self.popularityScore = popularityScore
        self.difficultyScore = difficultyScore
        self.updatedAt = updatedAt
        self.notes = notes
    }

    init(_ metrics: KeywordDailyMetric) {
        self.init(
            popularityScore: metrics.popularityScore,
            difficultyScore: metrics.difficultyScore,
            updatedAt: metrics.updatedAt,
            notes: metrics.notes
        )
    }

    static func map(
        for queryKeys: [String],
        in modelContext: ModelContext
    ) throws -> [String: KeywordMetricsSnapshot] {
        try KeywordDailyMetric.byQueryKey(queryKeys, in: modelContext).mapValues { KeywordMetricsSnapshot($0) }
    }
}
