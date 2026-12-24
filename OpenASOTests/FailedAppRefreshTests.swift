import Foundation
import Testing
@testable import OpenASO

/// Which apps the daily refresh reports as failed, and why.
struct FailedAppRefreshTests {
    private static let app = AppDetailRefreshAppSnapshot(
        appStoreID: 6_608_976_383,
        bundleID: nil,
        name: "Atten",
        subtitle: nil,
        sellerName: nil,
        defaultPlatform: .iphone
    )

    @Test
    func anAppWithoutErrorsIsNotReported() {
        #expect(failure(metadata: .success(metadata()), detail: .success(detail(keywordErrors: [nil]))) == nil)
    }

    @Test
    func aFailedKeywordNamesTheAppAndTheReason() throws {
        let failed = try #require(failure(
            metadata: .success(metadata()),
            detail: .success(detail(keywordErrors: [nil, .rateLimited]))
        ))

        #expect(failed.appStoreID == 6_608_976_383)
        #expect(failed.name == "Atten")
        #expect(failed.reason == .rateLimited)
        #expect(!failed.message.isEmpty)
    }

    /// Many keywords have no popularity, so this is no reason to call a refresh failed.
    @Test
    func missingPopularityIsNoFailure() {
        let result = AppDetailRefreshResult(
            keywordOutcomes: [KeywordBackgroundRefreshOutcome(trackIdentityKey: "meeting notes", error: nil)],
            ratingOutcomes: [],
            reviewOutcomes: [],
            firstError: .providerUnavailable("Apple Ads returned no popularity.")
        )

        #expect(failure(metadata: .success(metadata()), detail: .success(result)) == nil)
    }

    @Test
    func aCountryWithoutTheAppIsNoFailure() {
        let ratings = [
            AppStorefrontRatingRefreshOutcome(storefront: "us", result: nil, error: nil),
            AppStorefrontRatingRefreshOutcome(storefront: "jp", result: nil, error: .appNotFound)
        ]
        let result = AppDetailRefreshResult(
            keywordOutcomes: [], ratingOutcomes: ratings, reviewOutcomes: [], firstError: .appNotFound
        )

        #expect(failure(metadata: .success(metadata()), detail: .success(result)) == nil)
    }

    @Test
    func aRefreshThatStoppedBeforeItsFirstResultIsReported() {
        let result = AppDetailRefreshResult(
            keywordOutcomes: [], ratingOutcomes: [], reviewOutcomes: [], firstError: .networkUnavailable
        )

        #expect(failure(metadata: .success(metadata()), detail: .success(result))?.reason == .unreachable)
    }

    @Test
    func anAppThatLeftTheAppStoreIsReportedAsNotFound() {
        #expect(failure(
            metadata: .success(metadata(error: .appNotFound)),
            detail: .success(detail(keywordErrors: []))
        )?.reason == .notFound)
    }

    @Test
    func theReasonSurvivesTheWayThroughTheSavedResult() throws {
        let failed = FailedAppRefresh(appStoreID: 1, name: "Atten", error: .networkUnavailable)

        let decoded = try JSONDecoder().decode(FailedAppRefresh.self, from: JSONEncoder().encode(failed))

        #expect(decoded == failed)
    }

    private func failure(
        metadata: Result<AppMetadataRefreshResult, OpenASOError>,
        detail: Result<AppDetailRefreshResult, OpenASOError>
    ) -> FailedAppRefresh? {
        FailedAppRefresh(app: Self.app, metadata: metadata, detail: detail)
    }

    private func detail(keywordErrors: [OpenASOError?]) -> AppDetailRefreshResult {
        AppDetailRefreshResult(
            keywordOutcomes: keywordErrors.enumerated().map {
                KeywordBackgroundRefreshOutcome(trackIdentityKey: "\($0.offset)", error: $0.element)
            },
            ratingOutcomes: [],
            reviewOutcomes: [],
            firstError: keywordErrors.compactMap(\.self).first
        )
    }

    private func metadata(error: OpenASOError? = nil) -> AppMetadataRefreshResult {
        func outcome(_ provider: AppMetadataRefreshProvider) -> AppMetadataRefreshProviderOutcome {
            guard let error else { return .succeeded }
            return .failed(AppMetadataRefreshFailure(provider: provider, stage: .fetch, error: error))
        }
        return AppMetadataRefreshResult(
            appStoreID: Self.app.appStoreID,
            defaultStorefront: "us",
            storefronts: [AppMetadataRefreshStorefrontOutcome(
                storefront: "us", iTunesLookup: outcome(.iTunesLookup), appStoreWeb: outcome(.appStoreWeb)
            )],
            iconInvalidated: false
        )
    }
}
