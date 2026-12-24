import Foundation
import Observation
import SwiftData

/// Loads the App Store pages of ranked apps one after another.
actor RankingMetadataEnrichmentWorkQueue {
    typealias Handler = @Sendable (RankingMetadataEnrichmentRequest) async -> Void
    typealias Filter = @Sendable ([RankingMetadataEnrichmentRequest]) async -> [RankingMetadataEnrichmentRequest]

    private static let filterBatchSize = 200

    private let filter: Filter
    private let handler: Handler
    private var pendingRequests: [RankingMetadataEnrichmentRequest] = []
    private var seenRequests = Set<RankingMetadataEnrichmentRequest>()
    private var isDraining = false

    /// - Parameter filter: Returns the requests that need work. Nearly every
    ///   stored page is fresh, and this looks at many of them at once.
    init(filter: @escaping Filter = { $0 }, handler: @escaping Handler) {
        self.filter = filter
        self.handler = handler
    }

    func enqueue(_ requests: [RankingMetadataEnrichmentRequest]) async {
        for request in requests where seenRequests.insert(request).inserted {
            pendingRequests.append(request)
        }

        guard !isDraining else { return }
        isDraining = true
        defer { isDraining = false }

        while !pendingRequests.isEmpty {
            let batch = Array(pendingRequests.prefix(Self.filterBatchSize))
            pendingRequests.removeFirst(batch.count)
            let needed = await filter(batch)
            seenRequests.subtract(Set(batch).subtracting(needed))
            for request in needed {
                await handler(request)
                seenRequests.remove(request)
            }
        }
    }
}

@Observable
@MainActor
final class AppServices {
    let appleAdsCredentialStore: AppleAdsCredentialStore
    let appleAdsWebSessionStore: AppleAdsWebSessionStore
    let appleAdsWebSessionManager: AppleAdsWebSessionManager
    let settingsStore: AppSettingsStore
    let backgroundRefreshAgentController: BackgroundRefreshAgentController
    let analyticsService: AnalyticsService
    let refreshMetricsRecorder: RefreshMetricsRecorder
    let appStoreConnectCredentialStore: AppStoreConnectCredentialStore
    let appStoreConnectReviewService: AppStoreConnectReviewService
    let ownReviewDownload: OwnReviewDownload
    private(set) var dailyRefreshScheduler: DailyRefreshScheduler?
    let headlessRefreshService: HeadlessRefreshService?
    let headlessRefreshObservationRecorder: HeadlessRefreshObservationRecorder
    private(set) var headlessRefreshSnapshot = HeadlessRefreshSnapshot.empty
    let storefrontCatalog: StorefrontCatalog
    let appResolver: any AppResolver
    let appStoreWebMetadataProvider: AppStoreWebMetadataProvider
    let appCatalogService: AppCatalogService
    let appIconStore: AppIconStore
    let appMetadataRefreshService: AppMetadataRefreshService?
    let appMetadataRefreshProgressStore: AppMetadataRefreshProgressStore
    let screenshotDownloadService: ScreenshotDownloadService
    let screenshotDownloadProgressStore: ScreenshotDownloadProgressStore
    let appStorefrontRatingService: AppStorefrontRatingService
    let ratingsDownloadLog: RatingsDownloadLog
    let appStorefrontReviewService: AppStorefrontReviewService
    let aiService: any AIService
    let reviewTranslationService: ReviewTranslationService
    let reviewLanguageDetectionService: ReviewLanguageDetectionService
    let appleAdsPlatformAPI: any AppleAdsPlatformAPI
    let keywordMetricsService: KeywordMetricsService
    let keywordWorkspaces: KeywordWorkspaceStore
    let ratings: AppRatingsStore
    let keywordSuggestionService: KeywordSuggestionService
    let rankedAppPricingService: RankedAppPricingService
    let visibleProductPricingService: VisibleProductPricingService
    let rankingProvider: any SearchRankingProvider
    let refreshCoordinator: RankingRefreshCoordinator
    let appDetailRefreshService: AppDetailRefreshService?
    let refreshProgressStore: AppRefreshProgressStore
    let mcpServerProvider: OpenASOMCPServerProvider
    let mcpServerController: OpenASOMCPServerController
    let keywordResearchProjectStore: KeywordResearchProjectStore?
    let keywordResearchProjectCopyService: KeywordResearchProjectCopyService?
    let keywordResearchRankingWorkflow: KeywordResearchRankingWorkflow?
    let keywordResearchMetricsWorkflow: KeywordResearchMetricsWorkflow?
    let keywordResearchProjectSettings: KeywordResearchProjectSettings
    private(set) var backgroundModelStore: BackgroundModelStore?
    private(set) var backgroundModelStoreRevision = 0

    init(
        httpClient: HTTPClient = URLSessionHTTPClient(),
        defaults: UserDefaults = .openASOShared,
        keychain: any KeychainService = SystemKeychainService(),
        namespace: AppNamespace = .current,
        aiService: (any AIService)? = nil,
        appleAdsPlatformAPI: (any AppleAdsPlatformAPI)? = nil,
        loadsEnvironmentCredentials: Bool = true,
        allowsIconNetworkFetches: Bool = true,
        backgroundModelStore: BackgroundModelStore? = nil,
        keywordResearchProjectStore: KeywordResearchProjectStore? = nil,
        keywordResearchProjectCopyService: KeywordResearchProjectCopyService? = nil,
        keywordResearchRankingWorkflow: KeywordResearchRankingWorkflow? = nil,
        keywordResearchMetricsWorkflow: KeywordResearchMetricsWorkflow? = nil,
        refreshObservationClock: RefreshObservationClock = .live,
        refreshMetricsRecorder: RefreshMetricsRecorder? = nil,
        providerRequestGateMode: ProviderRequestGateMode? = nil,
        providerRequestClock: ProviderRequestClock = .live,
        providerRequestRandomness: ProviderRequestRandomness = .live
    ) {
        let refreshMetricsRecorder = refreshMetricsRecorder ?? RefreshMetricsRecorder(
            clock: refreshObservationClock
        )
        let headlessRefreshObservationRecorder = HeadlessRefreshObservationRecorder()
        let httpClient = ProviderHTTPClientPipeline.make(
            transport: httpClient,
            mode: providerRequestGateMode ?? .production(defaults: defaults),
            refreshMetricsRecorder: refreshMetricsRecorder,
            refreshObservationClock: refreshObservationClock,
            providerRequestClock: providerRequestClock,
            providerRequestRandomness: providerRequestRandomness
        )
        let appleAdsCredentialStore = AppleAdsCredentialStore(
            defaults: defaults,
            keychain: keychain,
            namespace: namespace,
            loadsEnvironmentCredentials: loadsEnvironmentCredentials
        )
        let appleAdsPlatformAPI = appleAdsPlatformAPI ?? OfficialAppleAdsPlatformAPI(
            httpClient: httpClient
        )
        let settingsStore = AppSettingsStore(defaults: defaults)
        let backgroundRefreshAgentController = BackgroundRefreshAgentController(
            defaults: defaults
        )
        let analyticsService = AnalyticsService(settingsStore: settingsStore, defaults: defaults)
        let appleAdsWebSessionStore = AppleAdsWebSessionStore(
            defaults: defaults,
            keychain: keychain,
            namespace: namespace
        )
        let appStoreConnectCredentialStore = AppStoreConnectCredentialStore(
            defaults: defaults,
            keychain: keychain,
            namespace: namespace
        )
        let appleAdsWebSessionManager = AppleAdsWebSessionManager(
            sessionStore: appleAdsWebSessionStore,
            settingsStore: settingsStore,
            credentialStore: appleAdsCredentialStore,
            httpClient: httpClient,
            namespace: namespace
        )
        let resolver = DefaultAppResolver(httpClient: httpClient)
        let appStoreWebMetadataProvider = AppStoreWebMetadataProvider(httpClient: httpClient)
        let catalogService = AppCatalogService(appResolver: resolver, modelStore: backgroundModelStore)
        let appIconStore = AppIconStore(
            namespace: namespace,
            allowsNetworkFetches: allowsIconNetworkFetches
        )
        let appMetadataRefreshService = backgroundModelStore.map { backgroundModelStore in
            AppMetadataRefreshService(
                appResolver: resolver,
                webMetadataProvider: appStoreWebMetadataProvider,
                store: SwiftDataAppMetadataRefreshStore(
                    backgroundModelStore: backgroundModelStore,
                    appCatalogService: catalogService
                ),
                iconInvalidator: appIconStore
            )
        }
        let appMetadataRefreshProgressStore = AppMetadataRefreshProgressStore(
            refreshOperation: { request, progress in
                guard let appMetadataRefreshService else {
                    throw OpenASOError.providerUnavailable(
                        "Metadata refresh needs an initialized workspace store."
                    )
                }
                return try await appMetadataRefreshService.refresh(
                    request,
                    progress: progress
                )
            }
        )
        let screenshotDownloadService = ScreenshotDownloadService()
        let screenshotDownloadProgressStore = ScreenshotDownloadProgressStore()
        let appStorefrontRatingService = AppStorefrontRatingService(httpClient: httpClient)
        let appStorefrontReviewService = AppStorefrontReviewService(
            httpClient: httpClient
        )
        let aiService = aiService ?? AIServiceRouter(providers: [
            FoundationModelsAIService()
        ])
        let reviewTranslationService = ReviewTranslationService(aiService: aiService)
        let reviewLanguageDetectionService = ReviewLanguageDetectionService()
        let appStoreConnectReviewService = AppStoreConnectReviewService(
            httpClient: httpClient,
            credentialStore: appStoreConnectCredentialStore,
            defaults: defaults
        )
        let keywordMetricsService = KeywordMetricsService(
            httpClient: httpClient,
            credentialStore: appleAdsCredentialStore,
            settingsStore: settingsStore,
            webSessionStore: appleAdsWebSessionStore,
            apiClient: appleAdsPlatformAPI
        )
        let rankedAppPricingService = RankedAppPricingService(httpClient: httpClient)
        let visibleProductPricingService = VisibleProductPricingService(
            httpClient: httpClient
        )
        let rankingProvider = SearchRankingProviderFactory.makeProduction(httpClient: httpClient)
        let mcpRankingRefreshScheduler = OpenASOMCPRankingRefreshScheduler()
        let refreshProgressStore = AppRefreshProgressStore()
        let storefrontCatalog = StorefrontCatalog()
        let keywordResearchProjectStore = keywordResearchProjectStore
            ?? backgroundModelStore.map {
                KeywordResearchProjectStore(backgroundModelStore: $0)
            }
        let keywordResearchProjectCopyService = keywordResearchProjectCopyService
            ?? backgroundModelStore.map {
                KeywordResearchProjectCopyService(backgroundModelStore: $0)
            }
        let keywordResearchProjectSettings = KeywordResearchProjectSettings(defaults: defaults)
        let metadataEnrichmentScheduler: (@Sendable ([RankingMetadataEnrichmentRequest]) -> Void)?
        if let backgroundModelStore {
            let metadataEnrichmentQueue = RankingMetadataEnrichmentWorkQueue(filter: { requests in
                (try? await backgroundModelStore.read { modelContext in
                    try catalogService.requestsNeedingEnrichment(
                        requests,
                        freshnessInterval: RankingRefreshCoordinator.metadataEnrichmentFreshnessInterval,
                        in: modelContext
                    )
                }) ?? []
            }) { request in
                // The page may have been loaded since the whole list was checked.
                let shouldEnrich = (try? await backgroundModelStore.read { modelContext in
                    try catalogService.shouldEnrichStorefrontMetadata(
                        appStoreID: request.appStoreID,
                        storefrontCode: request.storefront,
                        platform: request.platform,
                        freshnessInterval: RankingRefreshCoordinator.metadataEnrichmentFreshnessInterval,
                        in: modelContext
                    )
                }) ?? false
                guard shouldEnrich else { return }

                async let resolvedAppTask = try? resolver.resolve(
                    appStoreID: request.appStoreID,
                    storefrontCode: request.storefront
                )
                async let webMetadataTask = try? appStoreWebMetadataProvider.fetch(
                    appStoreID: request.appStoreID,
                    storefrontCode: request.storefront
                )
                let (resolvedApp, webMetadata) = await (resolvedAppTask, webMetadataTask)
                guard resolvedApp != nil || webMetadata != nil else {
                    return
                }

                try? await backgroundModelStore.write { modelContext in
                    if let resolvedApp {
                        _ = try catalogService.upsertStoreApp(
                            from: resolvedApp,
                            storefrontCode: request.storefront,
                            in: modelContext
                        )
                    }
                    if let webMetadata {
                        let storeApp = try catalogService.upsertStoreApp(
                            from: webMetadata,
                            storefrontCode: request.storefront,
                            in: modelContext
                        )
                        if webMetadata.ratingCount != nil {
                            let result = AppStorefrontRatingResult(
                                appStoreID: webMetadata.appStoreID,
                                storefront: request.storefront,
                                ratingCount: webMetadata.ratingCount,
                                averageRating: webMetadata.averageRating,
                                ratingCounts: webMetadata.ratingCounts,
                                observedAt: .now,
                                source: .appStorePage
                            )
                            try appStorefrontRatingService.persist(
                                AppStorefrontRatingRefreshOutcome(
                                    storefront: request.storefront,
                                    result: result,
                                    error: nil
                                ),
                                for: storeApp,
                                in: modelContext
                            )
                        }
                    }
                    try modelContext.save()
                }
            }
            metadataEnrichmentScheduler = { requests in
                Task {
                    await metadataEnrichmentQueue.enqueue(requests)
                }
            }
        } else {
            metadataEnrichmentScheduler = nil
        }
        let refreshCoordinator = RankingRefreshCoordinator(
            rankingProvider: rankingProvider,
            appCatalogService: catalogService,
            analyticsService: analyticsService,
            refreshTriggerRecorder: { date in
                await settingsStore.markRefreshTriggered(on: date)
            },
            metadataEnrichmentScheduler: metadataEnrichmentScheduler
        )
        let keywordResearchRankingWorkflow = keywordResearchRankingWorkflow
            ?? backgroundModelStore.map {
                KeywordResearchRankingWorkflow(
                    backgroundModelStore: $0,
                    rankingCoordinator: refreshCoordinator
                )
            }
        let keywordResearchMetricsWorkflow = keywordResearchMetricsWorkflow
            ?? backgroundModelStore.map {
                KeywordResearchMetricsWorkflow(
                    backgroundModelStore: $0,
                    metricsService: keywordMetricsService,
                    rankingCoordinator: refreshCoordinator,
                    configurationProvider: {
                        let storedCredentials = appleAdsCredentialStore.apiCredentials
                        let webSession = appleAdsWebSessionStore.recoverSessionIfNeeded()
                        return KeywordResearchMetricsConfiguration(
                            contextAppStoreID: settingsStore.popularityContextAppStoreID,
                            webSession: webSession,
                            requiresReconnect: webSession.map {
                                appleAdsWebSessionStore.requiresReconnect(for: $0)
                            } ?? false,
                            credentials: storedCredentials.canVerify ? storedCredentials : nil
                        )
                    },
                    reconnectMarker: { attemptedSession in
                        appleAdsWebSessionStore.markReconnectRequired(for: attemptedSession)
                    }
                )
            }
        let ratingsDownloadLog = RatingsDownloadLog(defaults: defaults)
        let appDetailRefreshService = backgroundModelStore.map {
            AppDetailRefreshService(
                backgroundModelStore: $0,
                refreshCoordinator: refreshCoordinator,
                keywordMetricsService: keywordMetricsService,
                appStorefrontRatingService: appStorefrontRatingService,
                appStorefrontReviewService: appStorefrontReviewService,
                appStoreConnectReviewService: appStoreConnectReviewService,
                ratingsDownloadLog: ratingsDownloadLog,
                progressStore: refreshProgressStore,
                refreshMetricsRecorder: refreshMetricsRecorder,
                ratingsReviewsRefreshRecorder: { date in
                    await settingsStore.markRatingsReviewsRefreshed(on: date)
                }
            )
        }
        let headlessRefreshService: HeadlessRefreshService?
        if let backgroundModelStore,
           let appMetadataRefreshService,
           let appDetailRefreshService,
           let keywordResearchRankingWorkflow,
           let keywordResearchMetricsWorkflow {
            let planLoader = DailyRefreshPlanLoader(
                backgroundModelStore: backgroundModelStore
            )
            let appAdapter = HeadlessRefreshAppAdapter(
                refreshMetadata: { request in
                    try await appMetadataRefreshService.refresh(request)
                },
                refreshDetail: { request in
                    try await appDetailRefreshService.refreshCancellable(request)
                }
            )
            let researchAdapter = HeadlessRefreshResearchAdapter(
                refreshRank: { project, keyword in
                    _ = try await keywordResearchRankingWorkflow.refresh(
                        projectGeneration: project,
                        keywordGeneration: keyword
                    )
                },
                refreshPopularity: { project, keywords in
                    try await keywordResearchMetricsWorkflow.refresh(
                        projectGeneration: project,
                        keywordGenerations: keywords
                    ).outcomes
                }
            )
            headlessRefreshService = HeadlessRefreshService(
                dependencies: HeadlessRefreshDependencies(
                    loadPlan: { request in
                        try Task.checkCancellation()
                        let configuration = try await MainActor.run {
                            DailyRefreshPlanConfiguration(
                                fallbackStorefrontCodes: try storefrontCatalog
                                    .bundledStorefronts()
                                    .map { storefront in
                                        storefront.code
                                            .trimmingCharacters(in: .whitespacesAndNewlines)
                                            .lowercased()
                                    }
                                    .filter { !$0.isEmpty },
                                refreshRatingsAndReviews: request.refreshRatingsAndReviews,
                                popularityContextAppStoreID: settingsStore
                                    .popularityContextAppStoreID,
                                appleAdsWebSession: appleAdsWebSessionStore.recoverSessionIfNeeded(),
                                appStoreConnectCredentials: appStoreConnectCredentialStore
                                    .credentials,
                                // An expired sign-in is still asked for, so that the run can say so once.
                                refreshPopularity: appleAdsCredentialStore.hasCompleteAPICredentials
                                    || appleAdsWebSessionStore.hasSession,
                                researchProjectIDs: keywordResearchProjectSettings
                                    .dailyRefreshProjectIDs
                            )
                        }
                        try Task.checkCancellation()
                        return try await planLoader.load(configuration: configuration)
                    },
                    refreshApp: { plan in
                        try await appAdapter.refresh(plan)
                    },
                    refreshResearch: { batch in
                        try await researchAdapter.refresh(batch)
                    },
                    recordObservation: { observation in
                        await headlessRefreshObservationRecorder.record(observation)
                    }
                )
            )
        } else {
            headlessRefreshService = nil
        }
        self.appleAdsCredentialStore = appleAdsCredentialStore
        self.appleAdsWebSessionStore = appleAdsWebSessionStore
        self.appleAdsWebSessionManager = appleAdsWebSessionManager
        self.settingsStore = settingsStore
        self.backgroundRefreshAgentController = backgroundRefreshAgentController
        self.analyticsService = analyticsService
        self.refreshMetricsRecorder = refreshMetricsRecorder
        self.appStoreConnectCredentialStore = appStoreConnectCredentialStore
        self.appStoreConnectReviewService = appStoreConnectReviewService
        self.ownReviewDownload = OwnReviewDownload(
            reviewService: appStoreConnectReviewService,
            credentialStore: appStoreConnectCredentialStore,
            refreshService: appDetailRefreshService,
            modelStore: backgroundModelStore
        )
        self.dailyRefreshScheduler = nil
        self.headlessRefreshService = headlessRefreshService
        self.headlessRefreshObservationRecorder = headlessRefreshObservationRecorder
        self.storefrontCatalog = storefrontCatalog
        self.appResolver = resolver
        self.appStoreWebMetadataProvider = appStoreWebMetadataProvider
        self.appCatalogService = catalogService
        self.appIconStore = appIconStore
        self.appMetadataRefreshService = appMetadataRefreshService
        self.appMetadataRefreshProgressStore = appMetadataRefreshProgressStore
        self.screenshotDownloadService = screenshotDownloadService
        self.screenshotDownloadProgressStore = screenshotDownloadProgressStore
        self.appStorefrontRatingService = appStorefrontRatingService
        self.appStorefrontReviewService = appStorefrontReviewService
        self.ratingsDownloadLog = ratingsDownloadLog
        self.aiService = aiService
        self.reviewTranslationService = reviewTranslationService
        self.reviewLanguageDetectionService = reviewLanguageDetectionService
        self.appleAdsPlatformAPI = appleAdsPlatformAPI
        self.keywordMetricsService = keywordMetricsService
        self.keywordWorkspaces = KeywordWorkspaceStore(modelStore: backgroundModelStore)
        self.ratings = AppRatingsStore(modelStore: backgroundModelStore)
        self.keywordSuggestionService = KeywordSuggestionService()
        self.rankedAppPricingService = rankedAppPricingService
        self.visibleProductPricingService = visibleProductPricingService
        self.rankingProvider = rankingProvider
        self.refreshCoordinator = refreshCoordinator
        self.appDetailRefreshService = appDetailRefreshService
        self.refreshProgressStore = refreshProgressStore
        self.keywordResearchProjectStore = keywordResearchProjectStore
        self.keywordResearchProjectCopyService = keywordResearchProjectCopyService
        self.keywordResearchRankingWorkflow = keywordResearchRankingWorkflow
        self.keywordResearchMetricsWorkflow = keywordResearchMetricsWorkflow
        self.keywordResearchProjectSettings = keywordResearchProjectSettings
        let mcpServerProvider = OpenASOMCPServerProvider {
            guard let backgroundModelStore, let keywordResearchProjectStore else {
                throw OpenASOError.providerUnavailable("OpenASO MCP needs an initialized workspace store.")
            }

            let mcpService = OpenASOMCPService(
                backgroundModelStore: backgroundModelStore,
                keywordResearchProjectStore: keywordResearchProjectStore,
                appResolver: resolver,
                appCatalogService: catalogService,
                httpClient: httpClient,
                screenshotDownloadService: screenshotDownloadService,
                rankingProvider: rankingProvider,
                rankingRefreshCoordinator: refreshCoordinator,
                rankingRefreshScheduler: mcpRankingRefreshScheduler,
                reviewService: appStorefrontReviewService,
                keywordMetricsService: keywordMetricsService,
                rankedAppPricingService: rankedAppPricingService,
                visibleProductPricingService: visibleProductPricingService,
                appleAdsPlatformAPI: appleAdsPlatformAPI,
                appleAdsCredentialsProvider: {
                    appleAdsCredentialStore.apiCredentials
                },
                appStoreConnectCredentialsProvider: {
                    appStoreConnectCredentialStore.credentials
                },
                metadataBaselineStore: MetadataBaselineStore(
                    directory: try namespace.applicationSupportDirectoryURL()
                        .appendingPathComponent("Metadata Baselines", isDirectory: true)
                )
            )

            return await OpenASOMCPServerFactory(
                service: mcpService,
                configuration: OpenASOMCPServerConfiguration(version: "1.5.0")
            ).makeServer()
        }
        self.mcpServerProvider = mcpServerProvider
        self.mcpServerController = OpenASOMCPServerController(portProvider: {
            settingsStore.mcpServerPort
        }) {
            try await mcpServerProvider.makeServer()
        }
        self.backgroundModelStore = backgroundModelStore
        self.backgroundModelStoreRevision = backgroundModelStore == nil ? 0 : 1
        if headlessRefreshService != nil {
            let dailyRefreshLock = CrossProcessFileLock(
                namespace: namespace,
                fileName: BackgroundRefreshRuntime.dailyLockFileName
            )
            self.dailyRefreshScheduler = DailyRefreshScheduler(
                runIteration: { [weak self] date, calendar in
                    do {
                        let attempt = try await dailyRefreshLock.attempt {
                            let evaluation = await settingsStore
                                .evaluateAndClaimAutomaticRefresh(
                                    at: date,
                                    calendar: calendar
                                )
                            if let claim = evaluation.claim, !Task.isCancelled {
                                _ = await self?.runAutomaticHeadlessRefresh(
                                    HeadlessRefreshRunRequest(
                                        scheduledFor: claim.scheduledFor,
                                        refreshRatingsAndReviews: claim
                                            .refreshRatingsAndReviews
                                    )
                                )
                            }
                            return DailyRefreshSchedulerIteration(
                                nextCheckAt: evaluation.nextCheckAt
                            )
                        }
                        switch attempt {
                        case .acquired(let iteration):
                            return iteration
                        case .unavailable:
                            return DailyRefreshSchedulerIteration(
                                nextCheckAt: date.addingTimeInterval(60)
                            )
                        }
                    } catch {
                        return DailyRefreshSchedulerIteration(
                            nextCheckAt: date.addingTimeInterval(15 * 60)
                        )
                    }
                }
            )
        }
        self.appMetadataRefreshProgressStore.setRevisionHandler { [weak self] _, _ in
            self?.markBackgroundModelStoreChanged()
        }
    }

    func markBackgroundModelStoreChanged() {
        backgroundModelStoreRevision += 1
    }

    func recordHeadlessRefreshCompletion(_ summary: HeadlessRefreshRunSummary) {
        settingsStore.recordBackgroundRefreshRun(BackgroundRefreshRunRecord(summary: summary))
        if summary.plannedAppCount > 0 || summary.research.planned > 0 {
            markBackgroundModelStoreChanged()
        }
        if summary.ratingsReviewsFullySucceeded {
            settingsStore.markRatingsReviewsRefreshed(on: summary.scheduledFor)
        }
    }

    func runAutomaticHeadlessRefresh(
        _ request: HeadlessRefreshRunRequest
    ) async -> HeadlessRefreshRunSummary {
        guard let headlessRefreshService else {
            let now = Date.now
            return HeadlessRefreshRunSummary(
                runID: request.id,
                activeRunID: nil,
                scheduledFor: request.scheduledFor,
                startedAt: now,
                finishedAt: now,
                disposition: .failure,
                plannedAppCount: 0,
                completedAppCount: 0,
                successfulAppCount: 0,
                partialFailureAppCount: 0,
                failedAppCount: 0,
                ratingsReviewsAttempted: false,
                ratingsReviewsFullySucceeded: false,
                issue: HeadlessRefreshIssue(kind: .planUnavailable)
            )
        }

        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.background, .idleSystemSleepDisabled],
            reason: "Completing OpenASO's scheduled background refresh"
        )
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let summary = await headlessRefreshService.run(request)
        recordHeadlessRefreshCompletion(summary)
        return summary
    }

    var inAppDailyRefreshConfiguration: InAppDailyRefreshConfiguration {
        InAppDailyRefreshConfiguration(
            schedule: settingsStore.scheduleConfiguration,
            agentStatus: backgroundRefreshAgentController.status
        )
    }

    func observeHeadlessRefreshes() async {
        let updates = await headlessRefreshObservationRecorder.updates()
        for await snapshot in updates {
            guard !Task.isCancelled else { return }
            headlessRefreshSnapshot = snapshot
        }
    }

    func refreshStaleKeywordPopularityAfterAppleAdsConnection() {
        guard let backgroundModelStore,
              hasAppleAdsPopularityConnection
        else {
            return
        }

        let keywordMetricsService = keywordMetricsService
        let refreshProgressStore = refreshProgressStore
        Task {
            let preparation: StalePopularityRefreshPreparation
            do {
                preparation = try await keywordMetricsService.prepareStalePopularityRefresh(
                    using: backgroundModelStore
                )
            } catch {
                let refreshID = refreshProgressStore.beginAppleAdsPopularityRefresh(total: 0)
                refreshProgressStore.finish(
                    refreshID: refreshID,
                    error: OpenASOError.map(error)
                )
                return
            }
            if preparation.clearedStatusCount > 0 {
                self.markBackgroundModelStoreChanged()
            }
            let trackIdentityKeys = preparation.trackIdentityKeys
            guard !trackIdentityKeys.isEmpty else { return }

            let refreshID = refreshProgressStore.beginAppleAdsPopularityRefresh(
                total: preparation.refreshQueryCount
            )
            do {
                let result = try await keywordMetricsService.refreshMetricsBatch(
                    for: trackIdentityKeys,
                    using: backgroundModelStore,
                    progress: { completed, total, failureCount in
                        await refreshProgressStore.updateStep(
                            .metrics,
                            status: completed >= total ? (failureCount > 0 ? .failed : .completed) : .running,
                            completed: completed,
                            total: total,
                            failureCount: failureCount,
                            refreshID: refreshID
                        )
                    }
                )

                if !result.outcomes.isEmpty {
                    await MainActor.run {
                        self.markBackgroundModelStoreChanged()
                    }
                }
                refreshProgressStore.finish(
                    refreshID: refreshID,
                    error: result.firstErrorMessage.map(OpenASOError.providerUnavailable)
                )
            } catch {
                refreshProgressStore.finish(
                    refreshID: refreshID,
                    error: OpenASOError.map(error)
                )
            }
        }
    }

    var hasAppleAdsPopularityConnection: Bool {
        appleAdsCredentialStore.hasCompleteAPICredentials
            || (appleAdsWebSessionStore.hasSession && !appleAdsWebSessionStore.requiresReconnect)
    }

    static func preview(httpClient: HTTPClient, modelContainer: ModelContainer? = nil) -> AppServices {
        mocked(httpClient: httpClient, modelContainer: modelContainer)
    }

    static func appLaunch(modelContainer: ModelContainer? = nil) -> AppServices {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return mocked(httpClient: PreviewHTTPClient(), modelContainer: modelContainer)
        }

        let backgroundModelStore = modelContainer.map {
            BackgroundModelStore(modelContainer: $0)
        }

        let services = AppServices(backgroundModelStore: backgroundModelStore)
        if let modelContainer {
            services.analyticsService.skipNoticeForExistingUser {
                try modelContainer.mainContext.fetchCount(FetchDescriptor<TrackedApp>()) > 0
            }
        }
        return services
    }
}

extension AppServices {
    static func mocked(
        httpClient: HTTPClient,
        modelContainer: ModelContainer? = nil,
        allowsIconNetworkFetches: Bool = false,
        appleAdsPlatformAPI: (any AppleAdsPlatformAPI)? = nil
    ) -> AppServices {
        let backgroundModelStore = modelContainer.map {
            BackgroundModelStore(modelContainer: $0)
        }

        return AppServices(
            httpClient: httpClient,
            defaults: UserDefaults.previewSuite(),
            keychain: InMemoryKeychainService(),
            aiService: MockAIService { request, _ in
                """
                {"title":"Translated \(request.prompt.contains("Title:") ? "Review" : "Text")","content":"Preview translation"}
                """
            },
            appleAdsPlatformAPI: appleAdsPlatformAPI,
            loadsEnvironmentCredentials: false,
            allowsIconNetworkFetches: allowsIconNetworkFetches,
            backgroundModelStore: backgroundModelStore,
            providerRequestGateMode: .disabled
        )
    }
}

private extension UserDefaults {
    static func previewSuite() -> UserDefaults {
        let suiteName = "com.thirdtech.openaso.preview.\(UUID().uuidString)"
        return UserDefaults(suiteName: suiteName) ?? .standard
    }
}
