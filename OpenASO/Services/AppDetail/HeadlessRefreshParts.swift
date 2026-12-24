import Foundation

extension HeadlessRefreshAppPlan {
    /// The same app with only what an earlier refresh did not get.
    func only(_ parts: FailedAppRefresh.Parts) -> HeadlessRefreshAppPlan {
        HeadlessRefreshAppPlan(
            appStoreID: appStoreID,
            sidebarSortOrder: sidebarSortOrder,
            metadataRequest: metadataRequest,
            appDetailRequest: appDetailRequest.only(parts),
            refreshesInformation: parts.includesInformation
        )
    }
}

private extension AppDetailRefreshRequest {
    func only(_ parts: FailedAppRefresh.Parts) -> AppDetailRefreshRequest {
        // Without the shared run, only the countries of this request are looked up.
        AppDetailRefreshRequest(
            app: app,
            workspace: workspace,
            storefrontSelection: parts.ratingsCountries.isEmpty
                ? storefrontSelection : .all(codes: parts.ratingsCountries.sorted()),
            // A keyword that was deleted in the meantime is not in the plan any more.
            trackIdentityKeys: trackIdentityKeys.filter(parts.keywordIDs.contains),
            trigger: trigger,
            refreshKeywords: refreshKeywords,
            refreshMetrics: refreshMetrics,
            refreshRatings: parts.includesRatings,
            refreshReviews: parts.includesRatings,
            recordsRatingsReviewsRefresh: false,
            popularityContextAppStoreID: popularityContextAppStoreID,
            appleAdsWebSession: appleAdsWebSession,
            appStoreConnectCredentials: appStoreConnectCredentials
        )
    }
}

extension HeadlessRefreshRunRequest {
    init(_ claim: DailyRefreshScheduleClaim) {
        self.init(
            scheduledFor: claim.scheduledFor,
            refreshRatingsAndReviews: claim.refreshRatingsAndReviews,
            retry: claim.retry
        )
    }

    /// - Parameter retry: Nil for a refresh of all apps.
    init(scheduledFor: Date, refreshRatingsAndReviews: Bool, retry: DailyRefreshRetry?) {
        switch retry {
        case nil, .allApps:
            self.init(scheduledFor: scheduledFor, refreshRatingsAndReviews: refreshRatingsAndReviews)
        case .failedApps(let apps):
            self.init(
                scheduledFor: scheduledFor,
                refreshRatingsAndReviews: refreshRatingsAndReviews,
                appStoreIDs: Set(apps.map(\.appStoreID)),
                parts: Dictionary(
                    apps.compactMap { app in app.parts.map { (app.appStoreID, $0) } }, uniquingKeysWith: { first, _ in first }
                )
            )
        }
    }
}
