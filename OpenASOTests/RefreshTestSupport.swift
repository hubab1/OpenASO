import Foundation
@testable import OpenASO

/// Samples for refreshes, their problems and the daily result.
enum RefreshSample {
    static let limited = OpenASOError.status(429, from: "itunes.apple.com")

    static func request(
        _ appStoreID: Int64 = 1, name: String = "Granola - AI Meeting Notes", keywords: Int = 0,
        countries: [String] = ["us"], ratings: Bool = false, metrics: Bool = false
    ) -> AppDetailRefreshRequest {
        AppDetailRefreshRequest(
            app: AppDetailRefreshAppSnapshot(
                appStoreID: appStoreID, bundleID: nil, name: name, subtitle: nil, sellerName: nil, defaultPlatform: .iphone
            ),
            workspace: .keywords, storefrontSelection: .all(codes: countries),
            trackIdentityKeys: (0..<keywords).map { "\(appStoreID)-\($0)" }, trigger: "test",
            refreshMetrics: metrics, refreshRatings: ratings, refreshReviews: ratings,
            popularityContextAppStoreID: nil, appleAdsWebSession: nil, appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: "")
        )
    }

    /// The first keywords fail, and the ratings of the countries.
    static func result(
        of request: AppDetailRefreshRequest, failedKeywords: Int = 0, failedCountries: [String] = [],
        error: OpenASOError = limited
    ) -> AppDetailRefreshResult {
        AppDetailRefreshResult(
            keywordOutcomes: request.trackIdentityKeys.enumerated().map { index, key in
                KeywordBackgroundRefreshOutcome(trackIdentityKey: key, error: index < failedKeywords ? error : nil)
            },
            ratingOutcomes: request.refreshRatings ? request.storefrontSelection.codes.map { code in
                AppStorefrontRatingRefreshOutcome(
                    storefront: code, result: nil, error: failedCountries.contains(code) ? error : nil
                )
            } : [],
            reviewOutcomes: [],
            firstError: failedKeywords > 0 || !failedCountries.isEmpty ? error : nil
        )
    }

    static func failedApp(
        _ appStoreID: Int64, _ name: String, error: OpenASOError = limited, parts: FailedAppRefresh.Parts? = nil
    ) -> FailedAppRefresh {
        FailedAppRefresh(appStoreID: appStoreID, name: name, error: error, parts: parts)
    }

    static func record(
        _ disposition: HeadlessRefreshRunDisposition, planned: Int, failed: [FailedAppRefresh] = [],
        research: HeadlessRefreshResearchCounts = .init(), scheduledFor: Date, minutes: Double = 10
    ) -> BackgroundRefreshRunRecord {
        BackgroundRefreshRunRecord(summary: HeadlessRefreshRunSummary(
            runID: UUID(), activeRunID: nil, scheduledFor: scheduledFor, startedAt: scheduledFor,
            finishedAt: scheduledFor.addingTimeInterval(minutes * 60), disposition: disposition, plannedAppCount: planned,
            completedAppCount: planned, successfulAppCount: planned - failed.count,
            partialFailureAppCount: failed.count, failedAppCount: 0, ratingsReviewsAttempted: false,
            ratingsReviewsFullySucceeded: false, issue: nil, research: research, failedApps: failed
        ))
    }

    static func defaults() -> UserDefaults {
        let name = "refresh.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    static let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    static func at(day: Int = 24, hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
}
