import Foundation
import SwiftData

enum KeywordResearchMetricsRefreshPolicy: Equatable, Sendable {
    case useFreshCache
    case requireNetwork
}

enum KeywordResearchMetricsIssueCode: String, CaseIterable, Equatable, Sendable {
    case missingContextApp
    case missingSession
    case reconnectRequired
    case configurationChanged
    case unsupportedStorefront
    case offline
    case rateLimited
    case providerFailure
}

struct KeywordResearchMetricsIssue: Equatable, Sendable {
    let code: KeywordResearchMetricsIssueCode
    let message: String
}

enum KeywordResearchMetricsProvenance: Equatable, Sendable {
    /// `KeywordDailyMetric` has no Apple Ads account/app dimension. Cached
    /// values therefore cannot honestly claim which context produced them.
    case sharedCacheContextUnknown
    /// Ephemeral provenance for evidence fetched during this invocation only.
    case requestedContext(appStoreID: Int64)
}

enum KeywordResearchMetricsDisposition: String, Equatable, Sendable {
    case freshCache
    case refreshed
    case staleCacheFallback
    case notFound
    case unavailable
    case supersededByNewerCache
}

struct KeywordResearchMetricsOutcome: Equatable, Sendable {
    let projectGeneration: KeywordResearchProjectGeneration
    let keywordGeneration: KeywordResearchKeywordGeneration
    let queryKey: String
    let term: String
    let storefront: String
    let platform: AppPlatform
    let popularityScore: Int?
    let observedAt: Date?
    let provenance: KeywordResearchMetricsProvenance?
    let disposition: KeywordResearchMetricsDisposition
    let issue: KeywordResearchMetricsIssue?
}

struct KeywordResearchMetricsBatchResult: Equatable, Sendable {
    let outcomes: [KeywordResearchMetricsOutcome]

    static let empty = KeywordResearchMetricsBatchResult(outcomes: [])
}

enum KeywordResearchMetricsWorkflowError: LocalizedError, Equatable, Sendable {
    case tooManyKeywords(maximum: Int)

    var errorDescription: String? {
        switch self {
        case .tooManyKeywords(let maximum):
            return "Select no more than \(maximum) research keywords at once."
        }
    }
}

/// Exact settings/session snapshot authorizing one popularity invocation.
///
/// This value is deliberately internal, non-Codable, and never included in an
/// outcome or log because its session contains authentication secrets.
struct KeywordResearchMetricsConfiguration: Equatable, Sendable {
    let contextAppStoreID: Int64?
    let webSession: AppleAdsWebSession?
    let requiresReconnect: Bool
    let credentials: AppleAdsCredentials?

    init(
        contextAppStoreID: Int64? = nil,
        webSession: AppleAdsWebSession? = nil,
        requiresReconnect: Bool = false,
        credentials: AppleAdsCredentials? = nil
    ) {
        self.contextAppStoreID = contextAppStoreID
        self.webSession = webSession
        self.requiresReconnect = requiresReconnect
        self.credentials = credentials
    }
}

/// App-only popularity workflow for pre-live research memberships.
///
/// Provider work runs between generation-safe reads and one final revalidated
/// `BackgroundModelStore` write. The captured Apple Ads configuration is the
/// invocation authority. Re-reading it before the final write prevents normal
/// in-process settings changes from accepting late evidence, although settings
/// and SwiftData do not share a globally atomic revision/lease.
actor KeywordResearchMetricsWorkflow {
    static let freshnessInterval: TimeInterval = 60 * 60 * 24 * 7
    static let maximumKeywordCount = KeywordResearchProjectStore.maximumKeywordCountPerProject

    private let modelStore: BackgroundModelStore
    private let metricsService: KeywordMetricsService
    private let rankingCoordinator: RankingRefreshCoordinator
    private let targetResolver: KeywordResearchTargetResolver
    private let configurationProvider: @MainActor @Sendable () -> KeywordResearchMetricsConfiguration
    private let reconnectMarker: @MainActor @Sendable (AppleAdsWebSession) -> Void
    private let now: @Sendable () -> Date

    init(
        backgroundModelStore: BackgroundModelStore,
        metricsService: KeywordMetricsService,
        rankingCoordinator: RankingRefreshCoordinator,
        targetResolver: KeywordResearchTargetResolver = KeywordResearchTargetResolver(),
        configurationProvider: @escaping @MainActor @Sendable () -> KeywordResearchMetricsConfiguration,
        reconnectMarker: @escaping @MainActor @Sendable (AppleAdsWebSession) -> Void,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.modelStore = backgroundModelStore
        self.metricsService = metricsService
        self.rankingCoordinator = rankingCoordinator
        self.targetResolver = targetResolver
        self.configurationProvider = configurationProvider
        self.reconnectMarker = reconnectMarker
        self.now = now
    }

    func refresh(
        projectGeneration: KeywordResearchProjectGeneration,
        keywordGeneration: KeywordResearchKeywordGeneration,
        policy: KeywordResearchMetricsRefreshPolicy = .useFreshCache
    ) async throws -> KeywordResearchMetricsOutcome {
        let result = try await refresh(
            projectGeneration: projectGeneration,
            keywordGenerations: [keywordGeneration],
            policy: policy
        )
        guard let outcome = result.outcomes.first else {
            throw KeywordResearchProjectStoreError.keywordNotFound(keywordGeneration.id)
        }
        return outcome
    }

    func refresh(
        projectGeneration: KeywordResearchProjectGeneration,
        keywordGenerations: [KeywordResearchKeywordGeneration],
        policy: KeywordResearchMetricsRefreshPolicy = .useFreshCache
    ) async throws -> KeywordResearchMetricsBatchResult {
        let keywordGenerations = try Self.uniqueKeywordGenerations(keywordGenerations)
        guard !keywordGenerations.isEmpty else { return .empty }

        let freshnessReference = now()
        let selections = try await modelStore.read { modelContext in
            let targets = try targetResolver.availableTargets(
                projectGeneration: projectGeneration,
                keywordGenerations: keywordGenerations,
                in: modelContext
            )
            let metrics = try metricsService.metricsMap(
                for: targets.values.map(\.queryKey),
                in: modelContext
            )
            return keywordGenerations.compactMap { keywordGeneration in
                targets[keywordGeneration].map { target in
                    ResolvedSelection(
                        projectGeneration: projectGeneration,
                        keywordGeneration: keywordGeneration,
                        target: target,
                        cachedMetric: metrics[target.queryKey].map(CachedMetric.init)
                    )
                }
            }
        }
        try Task.checkCancellation()

        var outcomesByKeywordID: [UUID: KeywordResearchMetricsOutcome] = [:]
        var pendingNetworkSelections: [ResolvedSelection] = []
        for selection in selections {
            if policy == .useFreshCache,
               let cachedMetric = selection.cachedMetric,
               cachedMetric.popularityScore != nil,
               freshnessReference.timeIntervalSince(cachedMetric.updatedAt) < Self.freshnessInterval {
                outcomesByKeywordID[selection.keywordGeneration.id] = selection.outcome(
                    metric: cachedMetric,
                    provenance: .sharedCacheContextUnknown,
                    disposition: .freshCache,
                    issue: nil
                )
            } else {
                pendingNetworkSelections.append(selection)
            }
        }

        guard !pendingNetworkSelections.isEmpty else {
            return Self.orderedResult(selections: selections, outcomesByKeywordID: outcomesByKeywordID)
        }
        // Freeze the post-preflight selection before it is captured by
        // `BackgroundModelStore`'s concurrently executing closures.
        let networkSelections = pendingNetworkSelections

        let configuration = await configurationProvider()
        try Task.checkCancellation()
        if let issue = Self.configurationIssue(configuration) {
            try await applyFallback(
                issue: issue,
                to: networkSelections,
                outcomesByKeywordID: &outcomesByKeywordID
            )
            return Self.orderedResult(selections: selections, outcomesByKeywordID: outcomesByKeywordID)
        }
        let adAccountID = Int64(configuration.credentials?.adAccountID ?? "")
            ?? configuration.contextAppStoreID
            ?? 0

        var fetchedEvidence: [KeywordPopularityMetricEvidence] = []
        var failedIssuesByQueryKey: [String: KeywordResearchMetricsIssue] = [:]
        let groupedSelections = Dictionary(grouping: networkSelections, by: \.target.storefront)
        do {
            for storefront in groupedSelections.keys.sorted() {
                try Task.checkCancellation()
                let storefrontSelections = (groupedSelections[storefront] ?? []).sorted {
                    if $0.target.queryKey != $1.target.queryKey {
                        return $0.target.queryKey < $1.target.queryKey
                    }
                    return $0.keywordGeneration.id.uuidString < $1.keywordGeneration.id.uuidString
                }
                do {
                    fetchedEvidence.append(contentsOf: try await metricsService.fetchPopularityMetrics(
                        for: storefrontSelections.map(\.target),
                        now: now
                    ))
                } catch {
                    if Self.isCancellation(error) {
                        throw CancellationError()
                    }
                    let issue = Self.providerIssue(error)
                    for selection in storefrontSelections {
                        failedIssuesByQueryKey[selection.target.queryKey] = issue
                    }
                }
            }
        } catch is CancellationError {
            throw CancellationError()
        }
        try Task.checkCancellation()

        let currentConfiguration = await configurationProvider()
        try Task.checkCancellation()
        guard currentConfiguration == configuration else {
            // An expired sign-in or a disconnected account changes the settings too, and says more.
            try await applyFallback(
                issue: Self.configurationIssue(currentConfiguration) ?? Self.issue(.configurationChanged),
                to: networkSelections,
                outcomesByKeywordID: &outcomesByKeywordID
            )
            return Self.orderedResult(selections: selections, outcomesByKeywordID: outcomesByKeywordID)
        }

        let successfulQueryKeys = Set(fetchedEvidence.map(\.target.queryKey))
            .subtracting(failedIssuesByQueryKey.keys)
        let evidenceToPersist = fetchedEvidence.filter {
            successfulQueryKeys.contains($0.target.queryKey)
        }
        let commit = try await modelStore.write { modelContext in
            try Task.checkCancellation()
            // Late responses must not outlive a deleted or replaced research
            // membership, so only the ones that are still there count.
            let remainingSelections = try Self.remaining(
                networkSelections,
                resolver: targetResolver,
                in: modelContext
            )
            let remainingQueryKeys = Set(remainingSelections.map(\.target.queryKey))
            let persistence = try metricsService.persistPopularityMetrics(
                evidenceToPersist.filter { remainingQueryKeys.contains($0.target.queryKey) },
                in: modelContext
            )
            let appliedQueryKeys = Set(persistence.compactMap { outcome -> String? in
                switch outcome.disposition {
                case .inserted, .updated:
                    return outcome.target.queryKey
                case .ignoredNotNewer, .notFound:
                    return nil
                }
            })
            for queryKey in appliedQueryKeys {
                try rankingCoordinator.rebuildDerivedStats(
                    forQueryKey: queryKey,
                    in: modelContext
                )
            }

            let currentMetrics = try metricsService.metricsMap(
                for: Array(remainingQueryKeys),
                in: modelContext
            )
            try Task.checkCancellation()
            return CommitBatchResult(
                selections: remainingSelections,
                persistence: persistence,
                currentMetrics: Dictionary(uniqueKeysWithValues: currentMetrics.map {
                    ($0.key, CachedMetric($0.value))
                })
            )
        }

        let persistenceByQueryKey = Dictionary(commit.persistence.map { ($0.target.queryKey, $0) }) { first, _ in first }
        for selection in commit.selections {
            let queryKey = selection.target.queryKey
            let currentMetric = commit.currentMetrics[queryKey]
            if let issue = failedIssuesByQueryKey[queryKey] {
                outcomesByKeywordID[selection.keywordGeneration.id] = selection.fallbackOutcome(
                    issue: issue,
                    currentMetric: currentMetric
                )
            } else if let persistence = persistenceByQueryKey[queryKey] {
                outcomesByKeywordID[selection.keywordGeneration.id] = selection.outcome(
                    commitOutcome: CommitOutcome(
                        persistence: persistence,
                        currentMetric: currentMetric
                    ),
                    adAccountID: adAccountID
                )
            } else {
                outcomesByKeywordID[selection.keywordGeneration.id] = selection.fallbackOutcome(
                    issue: Self.issue(.providerFailure),
                    currentMetric: currentMetric
                )
            }
        }
        return Self.orderedResult(selections: selections, outcomesByKeywordID: outcomesByKeywordID)
    }
}

private extension KeywordResearchMetricsWorkflow {
    struct CachedMetric: Equatable, Sendable {
        let popularityScore: Int?
        let updatedAt: Date

        var containsPopularityEvidence: Bool {
            popularityScore != nil
        }

        init(_ metric: KeywordDailyMetric) {
            popularityScore = metric.popularityScore
            updatedAt = metric.updatedAt
        }
    }

    struct ResolvedSelection: Equatable, Sendable {
        let projectGeneration: KeywordResearchProjectGeneration
        let keywordGeneration: KeywordResearchKeywordGeneration
        let target: KeywordResearchTarget
        let cachedMetric: CachedMetric?

        func outcome(
            metric: CachedMetric,
            provenance: KeywordResearchMetricsProvenance,
            disposition: KeywordResearchMetricsDisposition,
            issue: KeywordResearchMetricsIssue?
        ) -> KeywordResearchMetricsOutcome {
            KeywordResearchMetricsOutcome(
                projectGeneration: projectGeneration,
                keywordGeneration: keywordGeneration,
                queryKey: target.queryKey,
                term: target.term,
                storefront: target.storefront,
                platform: target.platform,
                popularityScore: metric.popularityScore,
                observedAt: metric.updatedAt,
                provenance: provenance,
                disposition: disposition,
                issue: issue
            )
        }

        func fallbackOutcome(
            issue: KeywordResearchMetricsIssue,
            currentMetric: CachedMetric? = nil
        ) -> KeywordResearchMetricsOutcome {
            if let popularityMetric = currentMetric ?? cachedMetric,
               popularityMetric.containsPopularityEvidence {
                return outcome(
                    metric: popularityMetric,
                    provenance: .sharedCacheContextUnknown,
                    disposition: .staleCacheFallback,
                    issue: issue
                )
            }
            return KeywordResearchMetricsOutcome(
                projectGeneration: projectGeneration,
                keywordGeneration: keywordGeneration,
                queryKey: target.queryKey,
                term: target.term,
                storefront: target.storefront,
                platform: target.platform,
                popularityScore: nil,
                observedAt: nil,
                provenance: nil,
                disposition: .unavailable,
                issue: issue
            )
        }

        func outcome(
            commitOutcome: CommitOutcome,
            adAccountID: Int64
        ) -> KeywordResearchMetricsOutcome {
            switch commitOutcome.persistence.disposition {
            case .inserted, .updated:
                return KeywordResearchMetricsOutcome(
                    projectGeneration: projectGeneration,
                    keywordGeneration: keywordGeneration,
                    queryKey: target.queryKey,
                    term: target.term,
                    storefront: target.storefront,
                    platform: target.platform,
                    popularityScore: commitOutcome.persistence.popularityScore,
                    observedAt: commitOutcome.persistence.observedAt,
                    provenance: .requestedContext(appStoreID: adAccountID),
                    disposition: .refreshed,
                    issue: nil
                )
            case .ignoredNotNewer:
                if let currentMetric = commitOutcome.currentMetric,
                   currentMetric.containsPopularityEvidence {
                    return outcome(
                        metric: currentMetric,
                        provenance: .sharedCacheContextUnknown,
                        disposition: .supersededByNewerCache,
                        issue: nil
                    )
                }
                return fallbackOutcome(
                    issue: KeywordResearchMetricsWorkflow.issue(.providerFailure)
                )
            case .notFound:
                // Another refresh may have inserted or advanced this shared
                // metric while the provider request was suspended. Report
                // the transaction's current cache, not a stale preflight
                // snapshot.
                if let popularityMetric = commitOutcome.currentMetric ?? cachedMetric,
                   popularityMetric.containsPopularityEvidence {
                    return KeywordResearchMetricsOutcome(
                        projectGeneration: projectGeneration,
                        keywordGeneration: keywordGeneration,
                        queryKey: target.queryKey,
                        term: target.term,
                        storefront: target.storefront,
                        platform: target.platform,
                        popularityScore: popularityMetric.popularityScore,
                        observedAt: popularityMetric.updatedAt,
                        provenance: .sharedCacheContextUnknown,
                        disposition: .notFound,
                        issue: nil
                    )
                }
                return KeywordResearchMetricsOutcome(
                    projectGeneration: projectGeneration,
                    keywordGeneration: keywordGeneration,
                    queryKey: target.queryKey,
                    term: target.term,
                    storefront: target.storefront,
                    platform: target.platform,
                    popularityScore: nil,
                    observedAt: nil,
                    provenance: nil,
                    disposition: .notFound,
                    issue: nil
                )
            }
        }
    }

    struct CommitOutcome: Sendable {
        let persistence: KeywordPopularityMetricOutcome
        let currentMetric: CachedMetric?
    }

    struct CommitBatchResult: Sendable {
        let selections: [ResolvedSelection]
        let persistence: [KeywordPopularityMetricOutcome]
        let currentMetrics: [String: CachedMetric]
    }

    /// The selections whose keyword is still in the project, unchanged.
    static func remaining(
        _ selections: [ResolvedSelection],
        resolver: KeywordResearchTargetResolver,
        in modelContext: ModelContext
    ) throws -> [ResolvedSelection] {
        guard let projectGeneration = selections.first?.projectGeneration else { return [] }
        let targets = try resolver.availableTargets(
            projectGeneration: projectGeneration,
            keywordGenerations: selections.map(\.keywordGeneration),
            in: modelContext
        )
        return selections.filter { targets[$0.keywordGeneration] == $0.target }
    }

    /// Reports an issue that affects all keywords, together with what is saved.
    func applyFallback(
        issue: KeywordResearchMetricsIssue,
        to selections: [ResolvedSelection],
        outcomesByKeywordID: inout [UUID: KeywordResearchMetricsOutcome]
    ) async throws {
        let outcomes = try await modelStore.read { modelContext in
            let remaining = try Self.remaining(selections, resolver: targetResolver, in: modelContext)
            let metrics = try metricsService.metricsMap(
                for: remaining.map(\.target.queryKey),
                in: modelContext
            )
            return remaining.map { selection in
                selection.fallbackOutcome(
                    issue: issue,
                    currentMetric: metrics[selection.target.queryKey].map(CachedMetric.init)
                )
            }
        }
        try Task.checkCancellation()
        for outcome in outcomes {
            outcomesByKeywordID[outcome.keywordGeneration.id] = outcome
        }
    }

    static func uniqueKeywordGenerations(
        _ generations: [KeywordResearchKeywordGeneration]
    ) throws -> [KeywordResearchKeywordGeneration] {
        var seen: Set<KeywordResearchKeywordGeneration> = []
        let uniqueGenerations = generations.filter { seen.insert($0).inserted }
        guard uniqueGenerations.count <= maximumKeywordCount else {
            throw KeywordResearchMetricsWorkflowError.tooManyKeywords(
                maximum: maximumKeywordCount
            )
        }
        return uniqueGenerations
    }

    static func orderedResult(
        selections: [ResolvedSelection],
        outcomesByKeywordID: [UUID: KeywordResearchMetricsOutcome]
    ) -> KeywordResearchMetricsBatchResult {
        KeywordResearchMetricsBatchResult(
            outcomes: selections.compactMap { outcomesByKeywordID[$0.keywordGeneration.id] }
        )
    }

    static func configurationIssue(
        _ configuration: KeywordResearchMetricsConfiguration
    ) -> KeywordResearchMetricsIssue? {
        if let credentials = configuration.credentials {
            guard credentials.canVerify else {
                return issue(.missingSession)
            }
            return nil
        }

        guard configuration.webSession?.isComplete == true else {
            return issue(.missingSession)
        }
        guard !configuration.requiresReconnect else {
            return issue(.reconnectRequired)
        }
        guard let contextAppStoreID = configuration.contextAppStoreID,
              contextAppStoreID > 0
        else {
            return issue(.missingContextApp)
        }
        return nil
    }

    static func providerIssue(_ error: Error) -> KeywordResearchMetricsIssue {
        switch error {
        case is AppleAdsWebSessionExpiredError:
            return issue(.reconnectRequired)
        case URLError.notConnectedToInternet:
            return issue(.offline)
        case OpenASOError.rateLimited:
            return issue(.rateLimited)
        case OpenASOError.providerUnavailable(let message) where isUnsupportedStorefrontMessage(message):
            return issue(.unsupportedStorefront)
        default:
            return issue(.providerFailure)
        }
    }

    static func issue(_ code: KeywordResearchMetricsIssueCode) -> KeywordResearchMetricsIssue {
        let message: String
        switch code {
        case .missingContextApp:
            message = "Apple Ads found no app with a campaign in your account. Popularity needs one."
        case .missingSession:
            message = "Connect Apple Ads to see popularity."
        case .reconnectRequired:
            message = "Your Apple Ads sign-in has expired."
        case .configurationChanged:
            message = "Your Apple Ads settings changed while popularity was loading. Try again."
        case .unsupportedStorefront:
            message = "Apple Ads has no popularity for this country."
        case .offline:
            message = "Your Mac is offline. Connect to the internet and try again."
        case .rateLimited:
            message = "Apple Ads got too many requests. Wait a few minutes and try again."
        case .providerFailure:
            message = "Apple Ads didn't send popularity."
        }
        return KeywordResearchMetricsIssue(code: code, message: message)
    }

    static func isUnsupportedStorefrontMessage(_ message: String) -> Bool {
        let normalized = message.lowercased()
        return normalized.contains("apple ads")
            && normalized.contains("keyword popularity")
            && (normalized.contains("not available") || normalized.contains("does not support"))
    }

    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
