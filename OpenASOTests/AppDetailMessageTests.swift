import Foundation
import Testing
@testable import OpenASO

/// The one line above the pages of an app.
@MainActor
struct AppDetailMessageTests {
    private let start = Date(timeIntervalSince1970: 2_000_000_000)
    private let error = ErrorText("Your keywords could not be read.")

    @Test
    func theMostImportantMessageComesFirst() throws {
        let failures = try #require(makeFailures([failing("budget", at: 1)]))
        var problem: AppRefreshProblem? = AppRefreshProblem(OpenASOError.networkUnavailable)
        var loadError: ErrorText? = error
        var openFailures: KeywordFailures? = failures
        func message(_ appleAds: AppleAdsPopularityAccess, offers: Bool = true) -> AppDetailMessage? {
            .forKeywords(
                problem: problem, loadError: loadError, failures: openFailures, appleAds: appleAds, offersAppleAds: offers
            )
        }

        #expect(message(.expired) == .refreshFailed(ErrorText(OpenASOError.networkUnavailable)))
        problem = nil
        #expect(message(.expired) == .readingFailed(error))
        loadError = nil
        #expect(message(.expired) == .keywordsNotRefreshed(failures))
        openFailures = nil
        #expect(message(.expired) == .appleAdsExpired)
        #expect(message(.refused) == .appleAdsRefused)
        #expect(message(.missing) == .appleAdsMissing)
        #expect(message(.missing, offers: false) == nil)
        #expect(message(.connected) == nil)
    }

    @Test
    func aFailedPopularityIsOnlyShownWhileTheSignInWorks() throws {
        let problem = try #require(popularityProblem())
        let reason = ErrorText(OpenASOError.unexpectedResponse)
        func message(_ appleAds: AppleAdsPopularityAccess) -> AppDetailMessage? {
            .forKeywords(problem: problem, loadError: nil, failures: nil, appleAds: appleAds, offersAppleAds: true)
        }
        #expect(message(.connected) == .popularityNotRefreshed(reason))
        // A new sign-in solves both.
        #expect(message(.expired) == .appleAdsExpired)
        #expect(AppDetailMessage.forRatings(problem: problem) == nil)
    }

    @Test
    func theKeywordsPageSaysThatTheInformationIsOld() {
        let failure = FailedAppRefresh(
            appStoreID: 1, name: "Budget", error: .networkUnavailable, parts: .init(includesInformation: true)
        )
        let message = AppDetailMessage.forKeywords(
            problem: AppRefreshProblem(failure), loadError: nil, failures: nil, appleAds: .missing, offersAppleAds: true
        )
        #expect(message == .informationNotRefreshed(ErrorText(OpenASOError.networkUnavailable)))
        #expect(message?.isInSidebar == true)
    }

    @Test
    func theRatingsPageOnlySpeaksAboutRatings() {
        #expect(AppDetailMessage.forRatings(problem: nil) == nil)
        let offline = AppRefreshProblem(OpenASOError.networkUnavailable)
        #expect(AppDetailMessage.forRatings(problem: offline) == .refreshFailed(ErrorText(OpenASOError.networkUnavailable)))
    }

    // MARK: - Failed keywords

    @Test
    func aCheckOnlyFailedWhenNothingWorkedAfterIt() throws {
        let failure = try #require(KeywordFailedCheck(failing("budget", at: 1)))
        #expect(failure.reason == "Apple is limiting requests.")
        #expect(failure.failedAt == start.addingTimeInterval(3_600))
        // The rank from later proves that it works again.
        #expect(KeywordFailedCheck(failing("budget", at: -1)) == nil)
        #expect(KeywordFailedCheck(makeKeywordRow("budget", ranks: [3], latestSearch: start)) == nil)
        // Never checked with success.
        #expect(KeywordFailedCheck(failing("budget", ranks: [], at: 1)) != nil)
    }

    @Test
    func failedKeywordsAreCountedInTheChosenCountry() throws {
        let rows = [
            failing("budget", at: 1), failing("savings", at: 2, reason: "Your Mac is offline."),
            failing("diary", at: 1), failing("budget", country: "de", at: 3, reason: "Your Mac is offline.")
        ]
        let everywhere = try #require(makeFailures(rows))
        #expect(everywhere.text.message == "4 of 36 keywords could not be refreshed.")
        #expect(everywhere.text.details == "Apple is limiting requests.\nYour Mac is offline.")
        #expect(everywhere.lastFailedAt == start.addingTimeInterval(3 * 3_600))

        let germany = try #require(makeFailures(rows, in: .storefront(code: "de", title: "Germany")))
        #expect(germany.text == ErrorText("1 of 6 keywords could not be refreshed.", details: "Your Mac is offline."))
        #expect(germany.keywordIDs == [rows[3].id])
        #expect(makeFailures(rows, in: .storefront(code: "fr", title: "France")) == nil)
    }

    // MARK: - Helpers

    private func makeFailures(_ rows: [KeywordWorkspaceRow], in country: StorefrontFilter = .all) -> KeywordFailures? {
        KeywordFailures(rows.compactMap(KeywordFailedCheck.init), in: country, countryCounts: ["us": 30, "de": 6])
    }

    /// A keyword that failed some hours after its last check, or before it.
    private func failing(
        _ term: String, country: String = "us", ranks: [Int?] = [3], at hour: Double,
        reason: String = "Apple is limiting requests."
    ) -> KeywordWorkspaceRow {
        let row = makeKeywordRow(term, storefront: country, ranks: ranks, latestSearch: start)
        return KeywordWorkspaceRow(
            track: row.track, storefront: row.storefront, metrics: row.metrics,
            refreshStatus: KeywordRefreshStatusSnapshot(
                rankingMessage: "Ranking failed to refresh. \(reason)",
                rankingUpdatedAt: start.addingTimeInterval(hour * 3_600),
                popularityMessage: nil,
                popularityUpdatedAt: nil
            ),
            history: row.trendSnapshots, rankingApps: []
        )
    }

    private func popularityProblem() -> AppRefreshProblem? {
        let request = AppDetailRefreshRequest(
            app: AppDetailRefreshAppSnapshot(makeTrackedApp(1)),
            workspace: .keywords,
            storefrontSelection: .all(codes: ["us"]),
            trackIdentityKeys: ["a"],
            trigger: "manual",
            refreshMetrics: true,
            refreshRatings: false,
            refreshReviews: false,
            recordsRatingsReviewsRefresh: false,
            popularityContextAppStoreID: nil,
            appleAdsWebSession: nil,
            appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: "")
        )
        let result = AppDetailRefreshResult(
            keywordOutcomes: [KeywordBackgroundRefreshOutcome(trackIdentityKey: "a", error: nil)],
            ratingOutcomes: [], reviewOutcomes: [], firstError: .unexpectedResponse
        )
        return AppRefreshProblem(result, of: request, after: nil)
    }
}
