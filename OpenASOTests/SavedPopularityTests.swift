import Foundation
import SwiftData
import Testing
@testable import OpenASO

/// Whether Settings has to say that Apple Ads needs payment or tax details.
@MainActor
struct SavedPopularityTests {
    private let connectedAt = Date(timeIntervalSince1970: 1_000)

    @Test
    func nothingIsMissingBeforeAppleWasAsked() throws {
        #expect(try !isMissingEverywhere(in: makeContext()))
    }

    @Test
    func popularityIsMissingWhenAppleSentNoneForAnyKeyword() throws {
        let context = try makeContext()
        insertFailure(at: 2_000, in: context)

        #expect(try isMissingEverywhere(in: context))
    }

    @Test
    func aSingleValueShowsThatTheAccountIsComplete() throws {
        let context = try makeContext()
        insertFailure(at: 2_000, in: context)
        context.insert(KeywordDailyMetric(
            queryKey: "meeting notes",
            keyword: "meeting notes",
            storefront: "us",
            platform: .iphone,
            popularityScore: 41,
            difficultyScore: nil,
            source: .appleAdsPopularity
        ))

        #expect(try !isMissingEverywhere(in: context))
    }

    /// Without a connection every keyword fails. That says nothing about the account.
    @Test
    func failuresFromBeforeTheConnectionDoNotCount() throws {
        let context = try makeContext()
        insertFailure(at: 500, in: context)

        #expect(try !isMissingEverywhere(in: context))
    }

    @Test
    func aFailedRankDoesNotCount() throws {
        let context = try makeContext()
        insertFailure(at: 2_000, domain: .ranking, in: context)

        #expect(try !isMissingEverywhere(in: context))
    }

    private func isMissingEverywhere(in context: ModelContext) throws -> Bool {
        try SavedPopularity.isMissingEverywhere(since: connectedAt, in: context)
    }

    private func makeContext() throws -> ModelContext {
        ModelContext(try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true))
    }

    private func insertFailure(
        at time: TimeInterval,
        domain: KeywordRefreshStatusDomain = .popularity,
        in context: ModelContext
    ) {
        context.insert(TrackedKeywordRefreshStatus(
            trackIdentityKey: "meeting notes",
            trackCreatedAt: Date(timeIntervalSince1970: 0),
            appStoreID: 1,
            domain: domain,
            message: "No popularity",
            updatedAt: Date(timeIntervalSince1970: time)
        ))
    }
}
