import Foundation
import Observation

/// Keywords that a person wants to track for an app in some countries.
struct KeywordAddRequest: Sendable {
    let app: AppDetailRefreshAppSnapshot
    let keywords: [String]
    let storefrontCodes: Set<String>
    let platform: AppPlatform

    fileprivate var candidates: [AddKeywordsQueryResolver.Candidate] {
        AddKeywordsQueryResolver.pendingCandidates(
            keywords: keywords,
            storefrontCodes: storefrontCodes,
            platform: platform,
            existingDuplicateKeys: []
        )
    }
}

/// Runs the refreshes that a person starts, and adds keywords to an app.
@Observable
@MainActor
final class AppDetailRefreshModel {
    private(set) var isRefreshing = false
    private(set) var isStopping = false
    /// What did not work, by app. It stays until a later refresh works or a person closes it.
    private(set) var problems: [Int64: AppRefreshProblem] = [:]
    /// The keywords whose ranks are being fetched, or wait for that.
    private(set) var checkingKeywordIDs: Set<String> = []
    /// Counts the finished refreshes, so that the ratings page reads its data again.
    private(set) var finishedCount = 0

    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// Whether any refresh runs, also one that was not started here.
    func isBusy(_ services: AppServices) -> Bool {
        isRefreshing || services.refreshProgressStore.isRefreshRunning
    }

    // MARK: - Refreshing

    /// The page on screen is refreshed first.
    /// - Parameter storefrontCode: The country on screen, nil for all of them.
    func start(
        _ scope: AppDetailManualRefreshScope, appStoreID: Int64, storefrontCode: String? = nil,
        workspace: AppDetailWorkspaceView, services: AppServices
    ) {
        guard !isRefreshing else { return }
        isRefreshing = true

        refreshTask = Task(priority: .userInitiated) {
            do {
                guard let refreshService = services.appDetailRefreshService,
                      let modelStore = services.backgroundModelStore
                else { throw OpenASOError.providerUnavailable("The background model store is unavailable.") }

                let plans = try await modelStore.read {
                    try AppDetailManualRefreshPlan.load(
                        scope: scope, appStoreID: appStoreID, shownStorefront: storefrontCode, in: $0
                    )
                }
                OpenASOLog.appDetail.info(
                    "Refresh started trigger=\(scope.trigger, privacy: .public) appStoreID=\(appStoreID, privacy: .public) view=\(workspace.title, privacy: .public) appCount=\(plans.count, privacy: .public)"
                )
                for plan in plans {
                    let result = await run(services.refreshRequest(
                        for: plan.app,
                        workspace: workspace == .ratings ? .ratings : .keywords,
                        storefronts: plan.storefrontSelection,
                        trackIdentityKeys: plan.trackIdentityKeys,
                        trigger: scope.trigger,
                        includesRatingsAndReviews: plan.includesRatingsAndReviews,
                        coversAllApps: plan.isLastOfAllApps,
                        run: plan.run
                    ), with: refreshService)
                    guard !result.wasCancelled, !Task.isCancelled else { break }
                    if plan.app.appStoreID == appStoreID { finishedCount += 1 }
                    Self.log(result, of: plan)
                }
            } catch {
                if !Task.isCancelled { problems[appStoreID] = AppRefreshProblem(error) }
            }

            finishedCount += 1
            isRefreshing = false
            isStopping = false
            refreshTask = nil
        }
    }

    /// Runs one refresh and keeps what did not work.
    @discardableResult
    private func run(
        _ request: AppDetailRefreshRequest, with refreshService: AppDetailRefreshService
    ) async -> AppDetailRefreshResult {
        let appStoreID = request.app.appStoreID
        checkingKeywordIDs.formUnion(request.trackIdentityKeys)
        let result = await refreshService.refresh(request)
        checkingKeywordIDs.subtract(request.trackIdentityKeys)
        if !result.wasCancelled {
            problems[appStoreID] = AppRefreshProblem(result, of: request, after: problems[appStoreID])
        }
        return result
    }

    /// Hides what one page says about an app until the next refresh.
    func closeProblem(ofApp appStoreID: Int64, on page: AppDetailWorkspaceView) {
        problems[appStoreID] = problems[appStoreID]?.closed(on: page)
    }

    func stop() {
        guard let refreshTask else { return }
        isStopping = true
        refreshTask.cancel()
    }

    private static func log(_ result: AppDetailRefreshResult, of plan: AppDetailManualRefreshPlan) {
        let ratingFailures = result.ratingOutcomes.count { $0.error != nil }
        let reviewFailures = result.reviewOutcomes.count { $0.error != nil }
        let keywordFailures = result.keywordOutcomes.count { $0.error != nil }
        OpenASOLog.appDetail.info(
            "Refresh finished appStoreID=\(plan.app.appStoreID, privacy: .public) appName=\(plan.app.name, privacy: .public) storefrontCount=\(plan.storefrontSelection.codes.count, privacy: .public) keywords=\(plan.trackIdentityKeys.count, privacy: .public) keywordFailures=\(keywordFailures, privacy: .public) ratingSuccesses=\(result.ratingOutcomes.count - ratingFailures, privacy: .public) ratingFailures=\(ratingFailures, privacy: .public) reviewSuccesses=\(result.reviewOutcomes.count - reviewFailures, privacy: .public) reviewFailures=\(reviewFailures, privacy: .public)"
        )
    }

    // MARK: - Adding keywords

    /// Saves the keywords at once and returns those that the app did not track
    /// yet. Their ranks are fetched in the background. If a refresh is running,
    /// that waits for its end.
    func add(_ request: KeywordAddRequest, services: AppServices) async throws -> [KeywordTrackSnapshot] {
        let tracks = try await services.keywordWorkspaces.add(request.candidates, toApp: request.app.appStoreID)
        guard !tracks.isEmpty else { return [] }
        services.analyticsService.capture(.keywordAdded(
            keywordCount: request.keywords.count, storefrontCount: request.storefrontCodes.count
        ))
        check(tracks, of: request.app, services: services)
        return tracks
    }

    /// Fetches the ranks of new keywords in the background.
    func check(_ tracks: [KeywordTrackSnapshot], of app: AppDetailRefreshAppSnapshot, services: AppServices) {
        guard !tracks.isEmpty, let refreshService = services.appDetailRefreshService else { return }
        let request = services.refreshRequest(
            for: app,
            workspace: .keywords,
            storefronts: .all(codes: Set(tracks.map(\.storefront)).sorted()),
            trackIdentityKeys: tracks.map(\.identityKey),
            trigger: "after_add_keyword",
            includesRatingsAndReviews: false
        )
        Task(priority: .utility) { await run(request, with: refreshService) }
    }

    /// Fetches the ranks of keywords from a file, `appStoreID` first. Cancel
    /// the task when the keywords are taken back.
    func refreshImportedKeywords(
        _ added: [KeywordImportRecord.AddedKeywords], first appStoreID: Int64, services: AppServices
    ) -> Task<Void, Never>? {
        guard !added.isEmpty, let refreshService = services.appDetailRefreshService else { return nil }
        let requests = added
            .sorted { ($0.app.appStoreID == appStoreID ? 0 : 1, $0.app.appStoreID) < ($1.app.appStoreID == appStoreID ? 0 : 1, $1.app.appStoreID) }
            .map { keywords in
                services.refreshRequest(
                    for: keywords.app,
                    workspace: .keywords,
                    storefronts: .all(codes: StorefrontCatalog.definitions.map(\.code).sorted()),
                    trackIdentityKeys: keywords.identityKeys,
                    trigger: "after_import_keywords",
                    includesRatingsAndReviews: false
                )
            }
        return Task(priority: .utility) {
            // The service runs them one after another and shows how many wait.
            await withTaskGroup(of: Void.self) { group in
                for request in requests {
                    group.addTask { await self.run(request, with: refreshService) }
                }
            }
            finishedCount += 1
        }
    }
}

extension AppServices {
    /// A refresh that uses the accounts connected in the settings.
    func refreshRequest(
        for app: AppDetailRefreshAppSnapshot,
        workspace: AppDetailRefreshWorkspace,
        storefronts: AppDetailRefreshStorefrontSelection,
        trackIdentityKeys: [String],
        trigger: String,
        includesRatingsAndReviews: Bool = true,
        coversAllApps: Bool = false,
        run: AppDetailRefreshRun? = nil
    ) -> AppDetailRefreshRequest {
        AppDetailRefreshRequest(
            app: app,
            workspace: workspace,
            storefrontSelection: storefronts,
            trackIdentityKeys: trackIdentityKeys,
            trigger: trigger,
            // Without Apple Ads there is no popularity to fetch, which is no failure.
            refreshMetrics: hasAppleAdsPopularityConnection,
            refreshRatings: includesRatingsAndReviews,
            refreshReviews: includesRatingsAndReviews,
            // The nightly refresh leaves out ratings only when all apps have new ones.
            recordsRatingsReviewsRefresh: coversAllApps,
            popularityContextAppStoreID: settingsStore.popularityContextAppStoreID,
            appleAdsWebSession: appleAdsWebSessionStore.recoverSessionIfNeeded(),
            appStoreConnectCredentials: appStoreConnectCredentialStore.credentials,
            run: run
        )
    }
}
