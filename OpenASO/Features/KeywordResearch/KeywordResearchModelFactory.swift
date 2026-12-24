import Foundation

/// Builds the models of the research page from the app's services.
/// SwiftData models never cross this boundary; every closure returns immutable
/// snapshots owned by the presentation layer.
@MainActor
struct KeywordResearchModelFactory {
    private let projectStore: KeywordResearchProjectStore
    private let projectCopyService: KeywordResearchProjectCopyService
    private let rankingWorkflow: KeywordResearchRankingWorkflow
    private let metricsWorkflow: KeywordResearchMetricsWorkflow
    private let isPopularityConnected: @MainActor @Sendable () -> Bool
    private let findPopularityApp: @MainActor @Sendable () async throws -> Void
    private let refreshCopiedKeywords: @MainActor @Sendable (
        KeywordResearchPostCopyRefreshPlan
    ) async throws -> KeywordResearchPostCopyRefreshSummary
    private let markBackgroundStoreChanged: @MainActor @Sendable () -> Void

    init?(services: AppServices) {
        guard let projectStore = services.keywordResearchProjectStore,
              let projectCopyService = services.keywordResearchProjectCopyService,
              let rankingWorkflow = services.keywordResearchRankingWorkflow,
              let metricsWorkflow = services.keywordResearchMetricsWorkflow
        else { return nil }

        self.init(
            projectStore: projectStore,
            projectCopyService: projectCopyService,
            rankingWorkflow: rankingWorkflow,
            metricsWorkflow: metricsWorkflow,
            isPopularityConnected: { services.hasAppleAdsPopularityConnection },
            findPopularityApp: { try await Self.findPopularityApp(services: services) },
            refreshCopiedKeywords: { plan in
                guard let refreshService = services.appDetailRefreshService else {
                    throw OpenASOError.providerUnavailable(
                        "Tracked keyword refresh is unavailable."
                    )
                }
                let request = AppDetailRefreshRequest(
                    app: AppDetailRefreshAppSnapshot(
                        appStoreID: plan.target.appStoreID,
                        bundleID: plan.target.bundleID,
                        name: plan.target.name,
                        subtitle: plan.target.subtitle,
                        sellerName: plan.target.sellerName,
                        defaultPlatform: plan.target.defaultPlatform
                    ),
                    workspace: .keywords,
                    storefrontSelection: .all(codes: plan.storefronts),
                    trackIdentityKeys: plan.trackIdentityKeys,
                    trigger: "after_research_project_copy",
                    refreshRatings: false,
                    refreshReviews: false,
                    recordsRatingsReviewsRefresh: false,
                    popularityContextAppStoreID: services.settingsStore.popularityContextAppStoreID,
                    appleAdsWebSession: services.appleAdsWebSessionStore.session,
                    appStoreConnectCredentials: services.appStoreConnectCredentialStore.credentials
                )
                let result = await refreshService.refresh(request)
                services.markBackgroundModelStoreChanged()
                return KeywordResearchPostCopyRefreshSummary(
                    requestedTrackCount: plan.trackIdentityKeys.count,
                    completedTrackCount: result.keywordOutcomes.count,
                    failedTrackCount: result.keywordOutcomes.filter {
                        $0.error != nil
                    }.count,
                    issue: result.firstError.map {
                        KeywordResearchErrorPresentation.presenting($0)
                    }
                )
            },
            markBackgroundStoreChanged: {
                services.markBackgroundModelStoreChanged()
            }
        )
    }

    init(
        projectStore: KeywordResearchProjectStore,
        projectCopyService: KeywordResearchProjectCopyService,
        rankingWorkflow: KeywordResearchRankingWorkflow,
        metricsWorkflow: KeywordResearchMetricsWorkflow,
        isPopularityConnected: @escaping @MainActor @Sendable () -> Bool = { false },
        findPopularityApp: @escaping @MainActor @Sendable () async throws -> Void = {},
        refreshCopiedKeywords: @escaping @MainActor @Sendable (
            KeywordResearchPostCopyRefreshPlan
        ) async throws -> KeywordResearchPostCopyRefreshSummary,
        markBackgroundStoreChanged: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.projectStore = projectStore
        self.projectCopyService = projectCopyService
        self.rankingWorkflow = rankingWorkflow
        self.metricsWorkflow = metricsWorkflow
        self.isPopularityConnected = isPopularityConnected
        self.findPopularityApp = findPopularityApp
        self.refreshCopiedKeywords = refreshCopiedKeywords
        self.markBackgroundStoreChanged = markBackgroundStoreChanged
    }

    func makeProjectsModel(defaults: UserDefaults = .openASOShared) -> KeywordResearchProjectsModel {
        KeywordResearchProjectsModel(store: projectStore, defaults: defaults, makeDetailModel: makeProjectDetailModel)
    }

    func makeProjectDetailModel(
        project: KeywordResearchProjectSnapshot
    ) -> KeywordResearchProjectDetailModel {
        let rankingWorkflow = rankingWorkflow
        let metricsWorkflow = metricsWorkflow
        let findPopularityApp = findPopularityApp
        let refresher = KeywordResearchRefresher(dependencies: .init(
            check: { keyword in
                _ = try await rankingWorkflow.refresh(
                    projectGeneration: project.generation,
                    keywordGeneration: keyword.generation
                )
            },
            fetchPopularity: { keywords, policy in
                try await findPopularityApp()
                return try await metricsWorkflow.refresh(
                    projectGeneration: project.generation,
                    keywordGenerations: keywords.map(\.generation),
                    policy: policy
                ).outcomes
            }
        ))
        // Apps that track one of the keywords share its results.
        refresher.onFinish = markBackgroundStoreChanged
        return KeywordResearchProjectDetailModel(
            project: project,
            store: projectStore,
            refresher: refresher,
            isPopularityConnected: isPopularityConnected
        )
    }

    /// With a web sign-in, Apple Ads only gives popularity to an app of the
    /// account. Any of them will do, so nobody has to choose one.
    private static func findPopularityApp(services: AppServices) async throws {
        guard services.settingsStore.popularityContextAppStoreID == nil,
              services.hasAppleAdsPopularityConnection,
              !services.appleAdsCredentialStore.hasCompleteAPICredentials
        else { return }
        do {
            let app = try await services.appleAdsWebSessionManager.resolveDefaultLinkedApp()
            services.settingsStore.savePopularityContext(
                appStoreID: app.adamId,
                storefrontCode: app.countryOrRegionCodes.first
            )
        } catch let error as URLError {
            throw error
        } catch {
            // The refresh reports the missing app.
        }
    }

    func makeProjectCopyModel(
        project: KeywordResearchProjectSnapshot,
        keywordIDs: Set<UUID>? = nil,
        preferredAppStoreID: Int64? = nil,
        pageSize: Int = 50
    ) -> KeywordResearchProjectCopyModel {
        let projectStore = projectStore
        let projectCopyService = projectCopyService
        let refreshCopiedKeywords = refreshCopiedKeywords
        let markChanged = markBackgroundStoreChanged
        return KeywordResearchProjectCopyModel(
            project: project,
            keywordIDs: keywordIDs,
            preferredAppStoreID: preferredAppStoreID,
            pageSize: pageSize,
            dependencies: KeywordResearchProjectCopyDependencies(
                loadTargetsPage: { offset, limit in
                    try await projectCopyService.listTargets(
                        offset: offset,
                        limit: limit
                    )
                },
                loadAuthoritativeProject: { generation in
                    try await projectStore.loadProject(generation: generation)
                },
                preview: { revision, targetAppStoreID in
                    try await projectCopyService.preview(
                        projectRevision: revision,
                        targetAppStoreID: targetAppStoreID
                    )
                },
                copy: { preview in
                    let result = try await projectCopyService.copy(preview: preview)
                    if result.insertedCount > 0 || result.convergedCompletedCopy {
                        await markChanged()
                    }
                    return result
                },
                refreshCopiedKeywords: { plan in
                    try await refreshCopiedKeywords(plan)
                }
            )
        )
    }
}
