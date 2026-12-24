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
/// Keywords that arrive during a refresh wait until it is done.
@Observable
@MainActor
final class AppDetailRefreshModel {
    private(set) var isRefreshing = false
    private(set) var isStopping = false
    private(set) var errorMessage: String?
    /// Counts the finished refreshes, so that the ratings page reads its data again.
    private(set) var finishedCount = 0
    private var isAddingQueue = false

    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var queue: [KeywordAddRequest] = []
    /// Keywords that were queued around a stop do not start another refresh.
    @ObservationIgnored private var skipsRefreshOfQueue = false

    /// Whether any refresh runs, also one that was not started here.
    func isBusy(_ services: AppServices) -> Bool {
        isRefreshing || isAddingQueue || services.refreshProgressStore.isRefreshRunning
    }

    // MARK: - Refreshing

    func start(
        _ scope: AppDetailManualRefreshScope, appStoreID: Int64, options: AppDetailOptions, services: AppServices
    ) {
        guard !isRefreshing else { return }
        isRefreshing = true
        errorMessage = nil
        let workspace = options.workspaceView
        let storefront = options.storefront
        let platform = options.keywordState.selectedPlatformFilter

        refreshTask = Task(priority: .userInitiated) {
            var firstError: OpenASOError?
            do {
                guard let refreshService = services.appDetailRefreshService,
                      let modelStore = services.backgroundModelStore
                else { throw OpenASOError.providerUnavailable("The background model store is unavailable.") }

                let plans = try await modelStore.read {
                    try AppDetailManualRefreshPlan.load(
                        scope: scope, appStoreID: appStoreID, storefront: storefront, platform: platform, in: $0
                    )
                }
                OpenASOLog.appDetail.info(
                    "Refresh started trigger=\(scope.trigger, privacy: .public) appStoreID=\(appStoreID, privacy: .public) view=\(workspace.title, privacy: .public) selectedStorefront=\(storefront.title, privacy: .public) appCount=\(plans.count, privacy: .public)"
                )
                for plan in plans {
                    let result = await refreshService.refresh(services.refreshRequest(
                        for: plan.app,
                        workspace: workspace == .ratings ? .ratings : .keywords,
                        storefronts: plan.storefrontSelection,
                        trackIdentityKeys: plan.trackIdentityKeys,
                        trigger: scope.trigger
                    ))
                    guard !result.wasCancelled, !Task.isCancelled else { break }
                    firstError = firstError ?? result.firstError
                    if plan.app.appStoreID == appStoreID { finishedCount += 1 }
                    Self.log(result, of: plan)
                }
            } catch {
                firstError = OpenASOError.map(error)
            }

            if !Task.isCancelled { errorMessage = firstError?.localizedDescription }
            finishedCount += 1
            isRefreshing = false
            isStopping = false
            refreshTask = nil
            addQueuedKeywords(services)
        }
    }

    func stop() {
        guard let refreshTask else { return }
        isStopping = true
        if !queue.isEmpty { skipsRefreshOfQueue = true }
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

    /// Adds the keywords and fetches their ranks in the background. Returns
    /// false when the app tracks all of them already.
    func add(_ request: KeywordAddRequest, services: AppServices) async throws -> Bool {
        let tracks = try await track(request, services: services)
        guard !tracks.isEmpty else { return false }
        Task(priority: .utility) { await refresh(tracks, of: request.app, services: services) }
        return true
    }

    /// Adds the keywords as soon as no refresh is running.
    func queue(_ request: KeywordAddRequest, services: AppServices) {
        if isStopping { skipsRefreshOfQueue = true }
        queue.append(request)
        services.refreshProgressStore.queuePendingKeywordAddition(
            appStoreID: request.app.appStoreID,
            trackCount: request.keywords.count * request.storefrontCodes.count
        )
        addQueuedKeywords(services)
    }

    /// Call this again whenever a refresh ends.
    func addQueuedKeywords(_ services: AppServices) {
        guard !queue.isEmpty, !isBusy(services) else { return }
        let requests = queue
        let skipsRefresh = skipsRefreshOfQueue
        queue = []
        skipsRefreshOfQueue = false
        isAddingQueue = true
        for request in requests {
            services.refreshProgressStore.clearPendingKeywordAdditions(appStoreID: request.app.appStoreID)
        }

        Task(priority: .utility) {
            var added: [(app: AppDetailRefreshAppSnapshot, tracks: [KeywordTrackSnapshot])] = []
            for request in requests {
                do {
                    added.append((request.app, try await track(request, services: services)))
                } catch {
                    errorMessage = OpenASOError.map(error).localizedDescription
                }
            }
            for (app, tracks) in added where !tracks.isEmpty && !skipsRefresh {
                if let error = await refresh(tracks, of: app, services: services) {
                    errorMessage = error.localizedDescription
                }
            }
            isAddingQueue = false
            addQueuedKeywords(services)
        }
    }

    private func track(_ request: KeywordAddRequest, services: AppServices) async throws -> [KeywordTrackSnapshot] {
        let tracks = try await services.keywordWorkspaces.add(request.candidates, toApp: request.app.appStoreID)
        if !tracks.isEmpty {
            services.analyticsService.capture(.keywordAdded(
                keywordCount: request.keywords.count, storefrontCount: request.storefrontCodes.count
            ))
        }
        return tracks
    }

    @discardableResult
    private func refresh(
        _ tracks: [KeywordTrackSnapshot], of app: AppDetailRefreshAppSnapshot, services: AppServices
    ) async -> OpenASOError? {
        let request = services.refreshRequest(
            for: app,
            workspace: .keywords,
            storefronts: .all(codes: Set(tracks.map(\.storefront)).sorted()),
            trackIdentityKeys: tracks.map(\.identityKey),
            trigger: "after_add_keyword",
            includesRatingsAndReviews: false
        )
        return await services.appDetailRefreshService?.refresh(request).firstError
    }

    /// Fetches the ranks of keywords from a CSV file, `appStoreID` first.
    func refreshImportedKeywords(_ added: [KeywordCSVImport.AddedKeywords], first appStoreID: Int64, services: AppServices) {
        guard !added.isEmpty, let refreshService = services.appDetailRefreshService else { return }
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
        Task(priority: .utility) {
            // The service runs them one after another and shows how many wait.
            await withTaskGroup(of: Void.self) { group in
                for request in requests {
                    group.addTask { _ = await refreshService.refresh(request) }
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
        includesRatingsAndReviews: Bool = true
    ) -> AppDetailRefreshRequest {
        AppDetailRefreshRequest(
            app: app,
            workspace: workspace,
            storefrontSelection: storefronts,
            trackIdentityKeys: trackIdentityKeys,
            trigger: trigger,
            refreshRatings: includesRatingsAndReviews,
            refreshReviews: includesRatingsAndReviews,
            recordsRatingsReviewsRefresh: includesRatingsAndReviews,
            popularityContextAppStoreID: settingsStore.popularityContextAppStoreID,
            appleAdsWebSession: appleAdsWebSessionStore.recoverSessionIfNeeded(),
            appStoreConnectCredentials: appStoreConnectCredentialStore.credentials
        )
    }
}
