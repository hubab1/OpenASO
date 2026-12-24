import CryptoKit
import Foundation
import SwiftData

private enum OpenASOMCPHistoryKind: String, Codable, Equatable, Sendable {
  case trackedRankings
  case rankingResults
  case ratings
}

private struct OpenASOMCPHistoryScope: Codable, Sendable {
  let appStoreID: Int64
  let storefronts: [String]
  let platform: String?
  let keyword: String?
  let trackIdentityKey: String?
  let queryKey: String?
  let dateFromBits: UInt64?
  let dateToBits: UInt64?
  let resultLimit: Int?

  init(
    appStoreID: Int64,
    storefronts: Set<String>,
    platform: AppPlatform?,
    keyword: String?,
    trackIdentityKey: String?,
    queryKey: String?,
    dateFrom: Date?,
    dateTo: Date?,
    resultLimit: Int?
  ) {
    self.appStoreID = appStoreID
    self.storefronts = storefronts.sorted()
    self.platform = platform?.rawValue
    self.keyword = keyword?.lowercased()
    self.trackIdentityKey = trackIdentityKey
    self.queryKey = queryKey
    self.dateFromBits = dateFrom?.timeIntervalSinceReferenceDate.bitPattern
    self.dateToBits = dateTo?.timeIntervalSinceReferenceDate.bitPattern
    self.resultLimit = resultLimit
  }
}

private struct OpenASOMCPHistoryCursor: Codable, Sendable {
  let version: Int
  let kind: OpenASOMCPHistoryKind
  let scopeDigest: String
  let timestampBits: UInt64
  let tieKey: String

  var timestamp: Date {
    Date(timeIntervalSinceReferenceDate: Double(bitPattern: timestampBits))
  }
}

/// A stored screenshot and the page it belongs to.
private struct StoredScreenshot {
  let appStoreID: Int64
  let storefront: String
  let value: ListingScreenshot

  var id: String { value.identityKey(appStoreID: appStoreID, storefront: storefront) }
}

private struct LocalizedPage {
  let metadata: AppStorefrontMetadata
  let listing: StorefrontListing
}

private enum OpenASOMCPHistoryCursorCodec {
  private static let version = 2
  private static let maximumEncodedCursorLength = 4_096

  private static func scopeDigest(_ scope: OpenASOMCPHistoryScope) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let encodedScope = try encoder.encode(scope)
    return SHA256.hash(data: encodedScope)
      .map { String(format: "%02x", Int($0)) }
      .joined()
  }

  static func decode(
    _ value: String?,
    expectedKind: OpenASOMCPHistoryKind,
    expectedScope: OpenASOMCPHistoryScope
  ) throws -> OpenASOMCPHistoryCursor? {
    guard let value else { return nil }
    guard !value.isEmpty, value.utf8.count <= maximumEncodedCursorLength else {
      throw OpenASOError.providerUnavailable(
        "History cursor is empty or exceeds the maximum encoded length."
      )
    }
    var base64 = value.replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let paddingCount = (4 - (base64.count % 4)) % 4
    base64.append(String(repeating: "=", count: paddingCount))
    let expectedScopeDigest = try scopeDigest(expectedScope)
    guard
      let data = Data(base64Encoded: base64),
      let cursor = try? JSONDecoder().decode(OpenASOMCPHistoryCursor.self, from: data),
      cursor.version == version,
      cursor.kind == expectedKind,
      cursor.scopeDigest == expectedScopeDigest,
      cursor.scopeDigest.count == 64,
      !cursor.tieKey.isEmpty,
      cursor.timestamp.timeIntervalSinceReferenceDate.isFinite
    else {
      throw OpenASOError.providerUnavailable(
        "History cursor is invalid or does not match this tool and filter scope."
      )
    }
    return cursor
  }

  static func encode(
    kind: OpenASOMCPHistoryKind,
    scope: OpenASOMCPHistoryScope,
    timestamp: Date,
    tieKey: String
  ) throws -> String {
    let cursor = OpenASOMCPHistoryCursor(
      version: version,
      kind: kind,
      scopeDigest: try scopeDigest(scope),
      timestampBits: timestamp.timeIntervalSinceReferenceDate.bitPattern,
      tieKey: tieKey
    )
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let value = try encoder.encode(cursor).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    guard value.utf8.count <= maximumEncodedCursorLength else {
      throw OpenASOError.providerUnavailable(
        "History cursor exceeds the maximum encoded length."
      )
    }
    return value
  }
}

/// Coordinates in-flight reservations and process-local ranking refresh attempts
/// without changing persisted success freshness.
actor OpenASOMCPRankingRefreshScheduler {
  struct Candidate: Sendable {
    let request: RankingRefreshRequest
    let lastSuccessfulRefreshAt: Date?
    let lastDurableAttemptAt: Date?

    init(
      request: RankingRefreshRequest,
      lastSuccessfulRefreshAt: Date?,
      lastDurableAttemptAt: Date? = nil
    ) {
      self.request = request
      self.lastSuccessfulRefreshAt = lastSuccessfulRefreshAt
      self.lastDurableAttemptAt = lastDurableAttemptAt
    }
  }

  struct Reservation: Sendable {
    let id: UUID
    let appStoreID: Int64
    let requests: [RankingRefreshRequest]
  }

  struct ReconciliationPlan: Sendable {
    let attemptsBefore: UInt64
    let globalSweepToken: UInt64?

    var includesGlobalSweep: Bool {
      globalSweepToken != nil
    }
  }

  private struct Attempt: Sendable {
    let appStoreID: Int64
    let attemptedAt: Date
    let sequence: UInt64
  }

  private let globalSweepInterval: UInt64
  private var attemptsByIdentityKey: [ExactText: Attempt] = [:]
  private var attemptedIdentityKeysByAppStoreID: [Int64: Set<ExactText>] = [:]
  private var reservedIdentityKeys: Set<ExactText> = []
  private var identityKeysByReservationID: [UUID: Set<ExactText>] = [:]
  private var nextAttemptSequence: UInt64 = 0
  private var reconciliationRequestCount: UInt64 = 0
  private var nextGlobalSweepToken: UInt64 = 0
  private var dueGlobalSweepToken: UInt64?
  private var claimedGlobalSweepToken: UInt64?
  private var hasCompletedInitialGlobalSweep = false

  init(globalSweepInterval: UInt64 = 256) {
    self.globalSweepInterval = max(1, globalSweepInterval)
  }

  func reserve(
    appStoreID: Int64,
    candidates: [Candidate],
    limit: Int
  ) -> Reservation {
    let ordered = candidates
      .filter { !reservedIdentityKeys.contains(ExactText($0.request.identityKey)) }
      .sorted { isHigherPriority($0, $1) }
    let selected = Array(ordered.prefix(max(0, limit)))
    let reservationID = UUID()
    let identityKeys = Set(selected.map { ExactText($0.request.identityKey) })

    if !identityKeys.isEmpty {
      reservedIdentityKeys.formUnion(identityKeys)
      identityKeysByReservationID[reservationID] = identityKeys
    }

    return Reservation(
      id: reservationID,
      appStoreID: appStoreID,
      requests: selected.map(\.request)
    )
  }

  func markAttemptStarted(
    _ request: RankingRefreshRequest,
    in reservation: Reservation,
    attemptedAt: Date
  ) throws {
    try Task.checkCancellation()
    guard identityKeysByReservationID[reservation.id]?.contains(ExactText(request.identityKey)) == true else {
      return
    }
    attemptsByIdentityKey[request.identityKey] = Attempt(
      appStoreID: reservation.appStoreID,
      attemptedAt: attemptedAt,
      sequence: takeNextAttemptSequence()
    )
    attemptedIdentityKeysByAppStoreID[reservation.appStoreID, default: []].insert(
      ExactText(request.identityKey)
    )
  }

  func release(_ reservation: Reservation) {
    guard let identityKeys = identityKeysByReservationID.removeValue(forKey: reservation.id)
    else { return }
    reservedIdentityKeys.subtract(identityKeys)
  }

  func makeReconciliationPlan() -> ReconciliationPlan {
    if dueGlobalSweepToken == nil {
      reconciliationRequestCount += 1
      if !hasCompletedInitialGlobalSweep || reconciliationRequestCount >= globalSweepInterval {
        nextGlobalSweepToken &+= 1
        dueGlobalSweepToken = nextGlobalSweepToken
      }
    }
    let globalSweepToken: UInt64?
    if claimedGlobalSweepToken == nil, let dueGlobalSweepToken {
      claimedGlobalSweepToken = dueGlobalSweepToken
      globalSweepToken = dueGlobalSweepToken
    } else {
      globalSweepToken = nil
    }
    return ReconciliationPlan(
      attemptsBefore: nextAttemptSequence,
      globalSweepToken: globalSweepToken
    )
  }

  func reconcile(
    appStoreID: Int64,
    activeAppIdentityKeys: Set<ExactText>,
    activeGlobalIdentityKeys: Set<ExactText>?,
    globalSweepToken: UInt64?,
    attemptsBefore boundary: UInt64
  ) {
    removeAttempts(
      attemptedIdentityKeysByAppStoreID[appStoreID, default: []].filter { identityKey in
        guard let attempt = attemptsByIdentityKey[identityKey] else { return true }
        return !activeAppIdentityKeys.contains(identityKey)
          && !reservedIdentityKeys.contains(identityKey)
          && attempt.sequence < boundary
      }
    )

    if let activeGlobalIdentityKeys,
       let globalSweepToken,
       globalSweepToken == dueGlobalSweepToken,
       globalSweepToken == claimedGlobalSweepToken
    {
      removeAttempts(
        attemptsByIdentityKey.compactMap { identityKey, attempt in
          guard !activeGlobalIdentityKeys.contains(identityKey),
                !reservedIdentityKeys.contains(identityKey),
                attempt.sequence < boundary
          else {
            return nil
          }
          return identityKey
        }
      )
      dueGlobalSweepToken = nil
      claimedGlobalSweepToken = nil
      reconciliationRequestCount = 0
      hasCompletedInitialGlobalSweep = true
    }
  }

  func abandonGlobalSweep(_ token: UInt64?) {
    guard let token, token == claimedGlobalSweepToken else { return }
    claimedGlobalSweepToken = nil
  }

  func attemptCount() -> Int {
    attemptsByIdentityKey.count
  }

  private func removeAttempts<S: Sequence>(_ identityKeys: S) where S.Element == ExactText {
    for identityKey in identityKeys {
      guard let attempt = attemptsByIdentityKey.removeValue(forKey: identityKey) else { continue }
      attemptedIdentityKeysByAppStoreID[attempt.appStoreID]?.remove(identityKey)
      if attemptedIdentityKeysByAppStoreID[attempt.appStoreID]?.isEmpty == true {
        attemptedIdentityKeysByAppStoreID.removeValue(forKey: attempt.appStoreID)
      }
    }
  }

  private func isHigherPriority(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
    let lhsRecency = schedulingRecency(for: lhs)
    let rhsRecency = schedulingRecency(for: rhs)

    switch (lhsRecency, rhsRecency) {
    case (nil, nil):
      return ExactText(lhs.request.identityKey) < ExactText(rhs.request.identityKey)
    case (nil, _):
      return true
    case (_, nil):
      return false
    case let (lhs?, rhs?):
      if lhs.date != rhs.date {
        return lhs.date < rhs.date
      }
      if lhs.sequence != rhs.sequence {
        switch (lhs.sequence, rhs.sequence) {
        case (nil, _):
          return true
        case (_, nil):
          return false
        case let (lhsSequence?, rhsSequence?):
          return lhsSequence < rhsSequence
        }
      }
      return ExactText(lhs.identityKey) < ExactText(rhs.identityKey)
    }
  }

  private func schedulingRecency(for candidate: Candidate) -> (
    date: Date, sequence: UInt64?, identityKey: String
  )? {
    let attempt = attemptsByIdentityKey[candidate.request.identityKey]
    let persistedRecency = [
      candidate.lastSuccessfulRefreshAt,
      candidate.lastDurableAttemptAt,
    ].compactMap { $0 }.max()

    switch (persistedRecency, attempt) {
    case (nil, nil):
      return nil
    case let (persistedAt?, nil):
      return (persistedAt, nil, candidate.request.identityKey)
    case let (nil, attempt?):
      return (attempt.attemptedAt, attempt.sequence, candidate.request.identityKey)
    case let (persistedAt?, attempt?):
      if persistedAt > attempt.attemptedAt {
        return (persistedAt, nil, candidate.request.identityKey)
      }
      // Prefer the process sequence when timestamps tie. It preserves the
      // deterministic rotation for clocks that return the same instant more
      // than once while still keeping the durable timestamp authoritative
      // across relaunches.
      return (attempt.attemptedAt, attempt.sequence, candidate.request.identityKey)
    }
  }

  private func takeNextAttemptSequence() -> UInt64 {
    if nextAttemptSequence == .max {
      compactAttemptSequences()
    }
    let sequence = nextAttemptSequence
    nextAttemptSequence += 1
    return sequence
  }

  private func compactAttemptSequences() {
    let orderedIdentityKeys = attemptsByIdentityKey.sorted { lhs, rhs in
      if lhs.value.sequence == rhs.value.sequence {
        return lhs.key < rhs.key
      }
      return lhs.value.sequence < rhs.value.sequence
    }.map(\.key)
    for (index, identityKey) in orderedIdentityKeys.enumerated() {
      guard let attempt = attemptsByIdentityKey[identityKey] else { continue }
      attemptsByIdentityKey[identityKey] = Attempt(
        appStoreID: attempt.appStoreID,
        attemptedAt: attempt.attemptedAt,
        sequence: UInt64(index)
      )
    }
    nextAttemptSequence = UInt64(orderedIdentityKeys.count)
  }
}

struct OpenASOMCPAppleAdsPlatformStatus: Codable, Equatable, Sendable {
  let isConfigured: Bool
  let connection: AppleAdsPlatformConnection?
  let nextStep: String
}

final class OpenASOMCPService: Sendable {
  typealias RankingRefreshAttemptsPersistence = @Sendable (
    _ requests: [RankingRefreshRequest],
    _ appStoreID: Int64,
    _ attemptedAt: Date
  ) async throws -> Void

  private enum ResponseLimits {
    static let overviewStorefrontMetadata = 8
    static let overviewRatings = 25
    static let overviewCompetitors = 5
    static let overviewCompetitorEvidence = 8
    static let overviewDescriptionCharacters = 1_200
    static let overviewReleaseNotesCharacters = 800
    static let defaultCompetitorEvidence = 20
    static let maximumCompetitorEvidence = 100
    static let defaultLandscapeKeywordLimit = 20
    static let maximumLandscapeKeywordLimit = 50
    static let defaultRankingAppLimit = 25
    static let maximumRankingAppLimit = 50
    static let defaultHistoryResultLimit = 25
    static let maximumHistoryResultLimit = 100
    static let maximumHistoryParentRows = 50
    static let maximumHistoryRankedAppRows = 500
    static let defaultKeywordRefreshTrackLimit = 20
    static let maximumKeywordRefreshTrackLimit = 25
    static let rankingPersistenceBatchSize = 4
    static let keywordVerificationSearchBudget = 16
    static let rankingSearchTimeoutSeconds: UInt64 = 20
    static let rankingSearchTimeoutNanoseconds = rankingSearchTimeoutSeconds * 1_000_000_000
    static let bigAppRatingThreshold = 10_000
    static let maximumReviewsPerLandscapeApp = 500
    static let maximumScreenshotsPerLandscapeApp = 12
    static let defaultCompetitorReviewLimit = 100
    static let maximumCompetitorReviewLimit = 500
    static let defaultReviewRefreshLimit = 200
    static let maximumReviewRefreshLimit = 500
    static let defaultReviewDownloadBatchPageCount = 5
    static let maximumReviewDownloadBatchPageCount = 25
    static let defaultLocalizationCompetitorLimit = 10
    static let maximumLocalizationCompetitorLimit = 20
    static let localizationDescriptionCharacters = 1_200
    static let localizationReleaseNotesCharacters = 800
    static let maximumPricingAppCount = 10
    static let maximumPricingStorefrontCount = 5
  }

  private enum PricingFetchOutcome: Sendable {
    case basePrices(
      storefront: String,
      results: [RankedAppPriceResult]?,
      error: OpenASOMCPErrorDTO?
    )
    case visibleProducts(
      storefront: String,
      result: VisibleProductPriceResult?,
      error: OpenASOMCPErrorDTO?
    )
  }

  private static let localizationBaselineStorefront = "us"
  private static let defaultLocalizationStorefronts = [
    "us", "jp", "cn", "gb", "de", "fr", "ca", "au", "kr", "br",
    "mx", "es", "it", "nl", "se", "ch", "tr", "in", "id", "sa",
  ]

  private let backgroundModelStore: BackgroundModelStore
  let keywordResearchProjectStore: (any KeywordResearchProjectReading)?
  private let appResolver: any AppResolver
  private let appCatalogService: AppCatalogService
  private let httpClient: any HTTPClient
  private let screenshotDownloadService: ScreenshotDownloadService
  private let rankingProvider: (any SearchRankingProvider)?
  private let rankingRefreshCoordinator: RankingRefreshCoordinator?
  private let rankingRefreshScheduler: OpenASOMCPRankingRefreshScheduler
  private let persistRankingRefreshAttempts: RankingRefreshAttemptsPersistence
  private let reviewService: AppStorefrontReviewService?
  private let keywordMetricsService: KeywordMetricsService?
  private let rankedAppPricingService: RankedAppPricingService
  private let visibleProductPricingService: VisibleProductPricingService
  private let appleAdsPlatformAPI: (any AppleAdsPlatformAPI)?
  private let appleAdsCredentialsProvider:
    @MainActor @Sendable () -> AppleAdsCredentials?
  private let appStoreConnectCredentialsProvider:
    @MainActor @Sendable () -> AppStoreConnectCredentials?
  private let metadataBaselineStore: MetadataBaselineStore?
  private let now: @Sendable () -> Date

  init(
    backgroundModelStore: BackgroundModelStore,
    keywordResearchProjectStore: (any KeywordResearchProjectReading)? = nil,
    appResolver: any AppResolver,
    appCatalogService: AppCatalogService,
    httpClient: any HTTPClient,
    screenshotDownloadService: ScreenshotDownloadService = ScreenshotDownloadService(),
    rankingProvider: (any SearchRankingProvider)? = nil,
    rankingRefreshCoordinator: RankingRefreshCoordinator? = nil,
    rankingRefreshScheduler: OpenASOMCPRankingRefreshScheduler = OpenASOMCPRankingRefreshScheduler(),
    persistRankingRefreshAttempts: RankingRefreshAttemptsPersistence? = nil,
    reviewService: AppStorefrontReviewService? = nil,
    keywordMetricsService: KeywordMetricsService? = nil,
    rankedAppPricingService: RankedAppPricingService? = nil,
    visibleProductPricingService: VisibleProductPricingService? = nil,
    appleAdsPlatformAPI: (any AppleAdsPlatformAPI)? = nil,
    appleAdsCredentialsProvider:
      @escaping @MainActor @Sendable () -> AppleAdsCredentials? = { nil },
    appStoreConnectCredentialsProvider:
      @escaping @MainActor @Sendable () -> AppStoreConnectCredentials? = { nil },
    metadataBaselineStore: MetadataBaselineStore? = nil,
    now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.backgroundModelStore = backgroundModelStore
    self.keywordResearchProjectStore = keywordResearchProjectStore
    self.appResolver = appResolver
    self.appCatalogService = appCatalogService
    self.httpClient = httpClient
    self.screenshotDownloadService = screenshotDownloadService
    self.rankingProvider = rankingProvider
    self.rankingRefreshCoordinator = rankingRefreshCoordinator
    self.rankingRefreshScheduler = rankingRefreshScheduler
    self.persistRankingRefreshAttempts = persistRankingRefreshAttempts ?? {
      [backgroundModelStore] requests, appStoreID, attemptedAt in
      try await backgroundModelStore.write { modelContext in
        for request in requests {
          try Self.upsertRankingRefreshAttempt(
            request: request,
            appStoreID: appStoreID,
            attemptedAt: attemptedAt,
            in: modelContext
          )
        }
      }
    }
    self.reviewService = reviewService
    self.keywordMetricsService = keywordMetricsService
    self.rankedAppPricingService = rankedAppPricingService
      ?? RankedAppPricingService(httpClient: httpClient, now: now)
    self.visibleProductPricingService = visibleProductPricingService
      ?? VisibleProductPricingService(httpClient: httpClient, now: now)
    self.appleAdsPlatformAPI = appleAdsPlatformAPI
    self.appleAdsCredentialsProvider = appleAdsCredentialsProvider
    self.appStoreConnectCredentialsProvider = appStoreConnectCredentialsProvider
    self.metadataBaselineStore = metadataBaselineStore
    self.now = now
  }

  func appleAdsPlatformCapabilities() throws -> AppleAdsPlatformCoverage {
    try requireAppleAdsPlatformAPI().coverage
  }

  func appleAdsPlatformStatus() async throws -> OpenASOMCPAppleAdsPlatformStatus {
    guard let credentials = await appleAdsCredentialsProvider() else {
      return OpenASOMCPAppleAdsPlatformStatus(
        isConfigured: false,
        connection: nil,
        nextStep: "Add Apple Ads Platform API credentials in OpenASO Settings."
      )
    }
    guard credentials.canVerify else {
      return OpenASOMCPAppleAdsPlatformStatus(
        isConfigured: false,
        connection: nil,
        nextStep: "Complete the client ID, team ID, key ID, and private key in OpenASO Settings."
      )
    }

    let connection = try await requireAppleAdsPlatformAPI().verify(credentials: credentials)
    return OpenASOMCPAppleAdsPlatformStatus(
      isConfigured: true,
      connection: connection,
      nextStep: "Apple Ads Platform API is ready."
    )
  }

  func searchAppleAdsPlatformApps(
    query: String?,
    limit: Int
  ) async throws -> [AppleAdsPromotedApp] {
    try await requireAppleAdsPlatformAPI().searchOwnedApps(
      named: query,
      using: try await requireAppleAdsCredentials(),
      limit: max(1, min(limit, 1_000))
    )
  }

  func listAppleAdsPlatformCampaigns(
    limit: Int
  ) async throws -> [AppleAdsPlatformCampaignSummary] {
    try await requireAppleAdsPlatformAPI().listCampaigns(
      using: try await requireAppleAdsCredentials(),
      limit: max(1, min(limit, 1_000))
    )
  }

  func searchAppleAdsTermPopularity(
    searchTerms: [String],
    countryOrRegion: String,
    recentWeekCount: Int
  ) async throws -> [AppleAdsSearchTermPopularity] {
    let searchTerms = searchTerms
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !searchTerms.isEmpty else {
      throw OpenASOError.providerUnavailable("Provide at least one search term.")
    }
    guard searchTerms.count <= 1_000 else {
      throw OpenASOError.providerUnavailable("Search at most 1,000 terms per request.")
    }

    return try await requireAppleAdsPlatformAPI().searchTermPopularity(
      for: searchTerms,
      countryOrRegion: countryOrRegion,
      window: .recentCompletedWeeks(
        asOf: now(),
        weekCount: max(1, min(recentWeekCount, 65))
      ),
      using: try await requireAppleAdsCredentials()
    )
  }

  private func requireAppleAdsPlatformAPI() throws -> any AppleAdsPlatformAPI {
    guard let appleAdsPlatformAPI else {
      throw OpenASOError.providerUnavailable(
        "Apple Ads Platform API is unavailable in this runtime."
      )
    }
    return appleAdsPlatformAPI
  }

  private func requireAppleAdsCredentials() async throws -> AppleAdsCredentials {
    guard let credentials = await appleAdsCredentialsProvider(), credentials.isComplete else {
      throw OpenASOError.providerUnavailable(
        "Configure and verify Apple Ads Platform API credentials in OpenASO Settings first."
      )
    }
    return credentials
  }

  private static func historyPageFromLookahead<Row>(
    rowsWithLookahead: [Row],
    kind: OpenASOMCPHistoryKind,
    scope: OpenASOMCPHistoryScope,
    page: OpenASOMCPPageRequest,
    timestamp: (Row) -> Date,
    tieKey: (Row) -> String
  ) throws -> (rows: [Row], nextCursor: String?) {
    let pageRows = Array(rowsWithLookahead.prefix(page.limit))
    let nextCursor: String?
    if rowsWithLookahead.count > page.limit, let last = pageRows.last {
      nextCursor = try OpenASOMCPHistoryCursorCodec.encode(
        kind: kind,
        scope: scope,
        timestamp: timestamp(last),
        tieKey: tieKey(last)
      )
    } else {
      nextCursor = nil
    }
    return (pageRows, nextCursor)
  }

  private static func boundedHistoryPage(
    _ page: OpenASOMCPPageRequest,
    resultLimit: Int
  ) -> OpenASOMCPPageRequest {
    let maximumParentRows = min(
      ResponseLimits.maximumHistoryParentRows,
      max(1, ResponseLimits.maximumHistoryRankedAppRows / resultLimit)
    )
    return OpenASOMCPPageRequest(
      limit: min(page.limit, maximumParentRows),
      cursor: page.cursor
    )
  }

  private struct BoundedHistoryRankedApps {
    var items: [OpenASOMCPStoredRankedApp] = []
    var total = 0
  }

  private static func trackedRankedApps(
    snapshots: [TrackedKeywordDailyRanking],
    limit: Int,
    in modelContext: ModelContext
  ) throws -> [ExactText: BoundedHistoryRankedApps] {
    guard !snapshots.isEmpty else { return [:] }
    let snapshotKeys = snapshots.map(\.snapshotKey)
    var descriptor = FetchDescriptor<TrackedRankingCrawlLink>(
      predicate: #Predicate { link in
        snapshotKeys.contains(link.snapshotKey)
      }
    )
    descriptor.relationshipKeyPathsForPrefetching = [\.crawl]
    let links = try modelContext.fetch(descriptor)
    let crawlAppsByKey = try crawlRankedApps(crawls: links.map(\.crawl), limit: limit, in: modelContext)
    return links.reduce(into: [:]) { result, link in
      result[link.snapshotKey] = crawlAppsByKey[link.crawl.observationKey]
    }
  }

  private static func crawlRankedApps(
    crawls: [RankingCrawlRecord],
    limit: Int,
    in modelContext: ModelContext
  ) throws -> [ExactText: BoundedHistoryRankedApps] {
    let lists = try RankingResultStore.lists(of: crawls, limit: limit, in: modelContext)
    return lists.reduce(into: [:]) { result, entry in
      result[entry.key] = BoundedHistoryRankedApps(
        items: entry.value.apps.map { Self.storedRankedApp($0, observationKey: entry.key.value) },
        total: entry.value.appCount
      )
    }
  }

  func listApps(
    includeUntrackedCatalogApps: Bool = false,
    folder: String? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPAppSummary> {
    try await backgroundModelStore.read { modelContext in
      let trackedApps = try modelContext.fetch(
        FetchDescriptor<TrackedApp>(
          sortBy: [
            SortDescriptor(\.sidebarSortOrder, order: .forward),
            SortDescriptor(\.createdAt, order: .forward),
          ]
        ))
      let listedApps = trackedApps.filter { trackedApp in
        guard let folder else { return true }
        return trackedApp.folder?.name.localizedCaseInsensitiveCompare(folder) == .orderedSame
      }
      var total = listedApps.count
      var items = try listedApps.dropFirst(page.offset).prefix(page.limit).map {
        try Self.appSummary(trackedApp: $0, in: modelContext)
      }

      if includeUntrackedCatalogApps {
        let trackedIDs = trackedApps.map(\.appStoreID)
        let isUntracked = #Predicate<StoreApp> { !trackedIDs.contains($0.appStoreID) }
        total += try modelContext.fetchCount(FetchDescriptor(predicate: isUntracked))
        if items.count < page.limit {
          var descriptor = FetchDescriptor(
            predicate: isUntracked,
            sortBy: [SortDescriptor(\.name, order: .forward), SortDescriptor(\.appStoreID)]
          )
          descriptor.fetchOffset = max(0, page.offset - listedApps.count)
          descriptor.fetchLimit = page.limit - items.count
          items += try modelContext.fetch(descriptor).map {
            try Self.appSummary(storeApp: $0, trackedApp: nil, in: modelContext)
          }
        }
      }

      return OpenASOMCPPage(
        items: items,
        nextCursor: OpenASOMCPValidation.nextCursor(
          offset: page.offset,
          limit: page.limit,
          returnedCount: items.count,
          totalCount: total
        ),
        total: total
      )
    }
  }

  func searchAppStoreApps(query: String, storefront: String, limit: Int? = nil) async throws
    -> [OpenASOMCPResolvedApp]
  {
    let query = try OpenASOMCPValidation.keyword(query)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let limit = OpenASOMCPValidation.cappedLimit(limit, default: 25, maximum: 50)
    return try await appResolver.searchApps(
      named: query,
      storefrontCode: storefront,
      limit: limit
    ).map(Self.resolvedApp)
  }

  func detectApp(query: String, storefront: String, limit: Int? = nil) async throws
    -> OpenASOMCPAppDetectionResult
  {
    let query = try OpenASOMCPValidation.keyword(query)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let candidates: [OpenASOMCPResolvedApp]
    if let appStoreID = Int64(query.trimmingCharacters(in: CharacterSet(charactersIn: " /"))) {
      candidates = [
        Self.resolvedApp(
          try await appResolver.resolve(appStoreID: appStoreID, storefrontCode: storefront))
      ]
    } else if let appStoreID = Self.appStoreID(fromPossibleURL: query) {
      candidates = [
        Self.resolvedApp(
          try await appResolver.resolve(appStoreID: appStoreID, storefrontCode: storefront))
      ]
    } else {
      candidates = try await searchAppStoreApps(query: query, storefront: storefront, limit: limit)
    }

    let recommended = candidates.first
    let confirmationPrompt: String
    if let recommended {
      confirmationPrompt =
        "Is this the app to onboard: \(recommended.name) (\(recommended.appStoreID)) by \(recommended.sellerName ?? "unknown seller")?"
    } else {
      confirmationPrompt =
        "No App Store candidates were found. Ask the user for an App Store URL or app ID."
    }
    return OpenASOMCPAppDetectionResult(
      query: query,
      storefront: storefront,
      candidates: candidates,
      recommendedAppStoreID: recommended?.appStoreID,
      requiresConfirmation: recommended != nil,
      confirmationPrompt: confirmationPrompt
    )
  }

  func addTrackedApp(appStoreID: Int64, storefront: String) async throws
    -> OpenASOMCPAddTrackedAppResult
  {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let resolvedApp = try await appResolver.resolve(
      appStoreID: appStoreID, storefrontCode: storefront)

    return try await backgroundModelStore.write { modelContext in
      let storeApp = try appCatalogService.upsertStoreApp(
        from: resolvedApp,
        storefrontCode: storefront,
        in: modelContext
      )
      storeApp.defaultStorefront = storefront

      var descriptor = FetchDescriptor<TrackedApp>(
        predicate: #Predicate { trackedApp in
          trackedApp.appStoreID == appStoreID
        }
      )
      descriptor.fetchLimit = 1

      let trackedApp: TrackedApp
      var summary = OpenASOMCPMutationSummary.empty
      if let existing = try modelContext.fetch(descriptor).first {
        existing.storeApp = storeApp
        existing.bundleID = resolvedApp.bundleID
        existing.name = resolvedApp.name
        existing.subtitle = resolvedApp.subtitle
        existing.sellerName = resolvedApp.sellerName
        existing.defaultPlatform = resolvedApp.defaultPlatform
        trackedApp = existing
        summary.updated = 1
      } else {
        let sidebarSortOrder =
          try modelContext.fetch(FetchDescriptor<TrackedApp>())
          .filter { $0.folder == nil }
          .map(\.sidebarSortOrder)
          .max()
          .map { $0 + 1 } ?? 0
        let inserted = TrackedApp(
          appStoreID: resolvedApp.appStoreID,
          storeApp: storeApp,
          sidebarSortOrder: sidebarSortOrder
        )
        modelContext.insert(inserted)
        trackedApp = inserted
        summary.inserted = 1
      }

      return OpenASOMCPAddTrackedAppResult(
        app: try Self.appSummary(trackedApp: trackedApp, in: modelContext),
        summary: summary
      )
    }
  }

  func getAppOverview(appStoreID: Int64) async throws -> OpenASOMCPAppOverview {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let asOf = now()
    return try await backgroundModelStore.read { modelContext in
      guard let storeApp = try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext) else {
        throw OpenASOError.appNotFound
      }
      let trackedApp = try Self.fetchTrackedApp(appStoreID: appStoreID, in: modelContext)
      let app = try Self.appSummary(storeApp: storeApp, trackedApp: trackedApp, in: modelContext)
      let listings = try StorefrontListingStore.listings(appStoreID: appStoreID, in: modelContext)
      var metadataDescriptor = FetchDescriptor<AppStorefrontMetadata>(
        predicate: #Predicate { $0.appStoreID == appStoreID },
        sortBy: [SortDescriptor(\.storefront, comparator: .lexical)]
      )
      metadataDescriptor.fetchLimit = ResponseLimits.overviewStorefrontMetadata
      let metadata = try modelContext.fetch(metadataDescriptor).map {
        Self.storefrontMetadata(
          $0,
          listing: listings[$0.storefront],
          descriptionLimit: ResponseLimits.overviewDescriptionCharacters,
          releaseNotesLimit: ResponseLimits.overviewReleaseNotesCharacters
        )
      }
      var ratingDescriptor = FetchDescriptor<LatestAppRating>(
        predicate: #Predicate { $0.appStoreID == appStoreID },
        sortBy: [SortDescriptor(\.storefront, comparator: .lexical)]
      )
      ratingDescriptor.fetchLimit = ResponseLimits.overviewRatings
      let ratings = try modelContext.fetch(ratingDescriptor).map(Self.ratingSummary)
      let reviews = try Self.reviewSummary(appStoreID: appStoreID, in: modelContext)
      let keywords =
        Self.keywordOverviewSummary(tracks: try Self.trackedKeywords(ofApp: appStoreID, in: modelContext))
      let screenshots = Self.screenshotSummary(listings: listings)
      let competitors = try Self.deriveCompetitors(
        appStoreID: appStoreID,
        storefronts: [],
        platform: nil,
        lookbackDays: 180,
        asOf: asOf,
        limit: ResponseLimits.overviewCompetitors,
        evidenceLimit: ResponseLimits.overviewCompetitorEvidence,
        in: modelContext
      )

      return OpenASOMCPAppOverview(
        app: app,
        storefrontMetadata: metadata,
        ratings: ratings,
        reviewSummary: reviews,
        keywordSummary: keywords,
        screenshotSummary: screenshots,
        topCompetitors: competitors,
        freshnessWarnings: Self.freshnessWarnings(
          app: app,
          reviewSummary: reviews,
          keywordSummary: keywords,
          screenshotSummary: screenshots,
          now: now()
        )
      )
    }
  }

  func listReviews(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    ratingMin: Int? = nil,
    ratingMax: Int? = nil,
    version: String? = nil,
    dateFrom: Date? = nil,
    dateTo: Date? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPReview> {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try OpenASOMCPValidation.storefronts(storefronts)
    let keys = StoredKeyRange(childrenOf: String(appStoreID))
    let (firstKey, endKey) = (keys.first, keys.end)
    let includesEveryStorefront = storefronts.isEmpty
    let includesEveryVersion = version == nil
    let (lowestRating, highestRating) = (ratingMin ?? .min, ratingMax ?? .max)
    let (earliestDate, latestDate) = (dateFrom ?? .distantPast, dateTo ?? .distantFuture)
    return try await backgroundModelStore.read { modelContext in
      // One predicate for all of this takes the compiler too long.
      let isInRange = #Predicate<AppStorefrontReview> { review in
        review.reviewKey >= firstKey && review.reviewKey < endKey
          && review.rating >= lowestRating && review.rating <= highestRating
          && review.reviewedAt >= earliestDate && review.reviewedAt <= latestDate
      }
      let isListed = #Predicate<AppStorefrontReview> { review in
        isInRange.evaluate(review)
          && (includesEveryStorefront || storefronts.contains(review.storefront))
          && (includesEveryVersion || review.version == version)
      }
      var descriptor = FetchDescriptor(
        predicate: isListed,
        sortBy: [
          SortDescriptor(\.reviewedAt, order: .reverse),
          SortDescriptor(\.reviewKey, comparator: .lexical),
        ]
      )
      descriptor.fetchOffset = page.offset
      descriptor.fetchLimit = page.limit
      let total = try modelContext.fetchCount(FetchDescriptor(predicate: isListed))
      let items = try modelContext.fetch(descriptor).map(Self.review)
      return OpenASOMCPPage(
        items: items,
        nextCursor: OpenASOMCPValidation.nextCursor(
          offset: page.offset,
          limit: page.limit,
          returnedCount: items.count,
          totalCount: total
        ),
        total: total
      )
    }
  }

  func listKeywords(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPKeywordSummary> {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)
    return try await backgroundModelStore.read { modelContext in
      let descriptor = FetchDescriptor<TrackedAppKeyword>(
        predicate: #Predicate { track in
          track.appStoreID == appStoreID
        },
        sortBy: [
          SortDescriptor(\.storefront, order: .forward),
          SortDescriptor(\.term, order: .forward),
        ]
      )
      let tracks = try modelContext.fetch(descriptor).filter { track in
        if !storefronts.isEmpty && !storefronts.contains(track.storefront) { return false }
        if let platform, track.platform != platform { return false }
        return true
      }
      let total = tracks.count
      let items = try Self.keywordSummaries(
        for: Array(tracks.dropFirst(page.offset).prefix(page.limit)), in: modelContext
      )
      return OpenASOMCPPage(
        items: items,
        nextCursor: OpenASOMCPValidation.nextCursor(
          offset: page.offset,
          limit: page.limit,
          returnedCount: items.count,
          totalCount: total
        ),
        total: total
      )
    }
  }

  func listKeywordRankingHistory(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    keyword: String? = nil,
    trackIdentityKey: String? = nil,
    queryKey: String? = nil,
    dateFrom: Date? = nil,
    dateTo: Date? = nil,
    resultLimit: Int? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPTrackedRankingSnapshot> {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let keyword = try keyword.map {
      try OpenASOMCPValidation.nonEmpty(
        $0,
        fieldName: "keyword",
        maximumLength: OpenASOMCPValidation.maximumHistoryKeywordLength
      )
    }
    let trackIdentityKey = try trackIdentityKey.map {
      try OpenASOMCPValidation.nonEmpty($0, fieldName: "track_identity_key").lowercased()
    }
    let queryKey = try queryKey.map {
      try OpenASOMCPValidation.nonEmpty($0, fieldName: "query_key").lowercased()
    }
    try OpenASOMCPValidation.dateRange(from: dateFrom, to: dateTo)
    let resultLimit = OpenASOMCPValidation.cappedLimit(
      resultLimit,
      default: ResponseLimits.defaultHistoryResultLimit,
      maximum: ResponseLimits.maximumHistoryResultLimit
    )
    let page = Self.boundedHistoryPage(page, resultLimit: resultLimit)
    let scope = OpenASOMCPHistoryScope(
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: platform,
      keyword: keyword,
      trackIdentityKey: trackIdentityKey,
      queryKey: queryKey,
      dateFrom: dateFrom,
      dateTo: dateTo,
      resultLimit: resultLimit
    )
    let historyCursor = try OpenASOMCPHistoryCursorCodec.decode(
      page.cursor,
      expectedKind: .trackedRankings,
      expectedScope: scope
    )

    return try await backgroundModelStore.readTransaction { modelContext in
      let trackDescriptor = FetchDescriptor<TrackedAppKeyword>(
        predicate: #Predicate { track in
          track.appStoreID == appStoreID
        }
      )
      let tracks = try modelContext.fetch(trackDescriptor).filter { track in
        if !storefronts.isEmpty && !storefronts.contains(track.storefront) { return false }
        if let platform, track.platform != platform { return false }
        if let keyword, track.term.lowercased() != keyword.lowercased() {
          return false
        }
        if let trackIdentityKey, track.identityKey.lowercased() != trackIdentityKey { return false }
        if let queryKey, track.queryKey.lowercased() != queryKey { return false }
        return true
      }
      let tracksByIdentityKey = Dictionary(uniqueKeysWithValues: tracks.map { (ExactText($0.identityKey), $0) })
      let trackIdentityKeys = tracks.map(\.identityKey)
      guard !trackIdentityKeys.isEmpty else {
        return OpenASOMCPPage(items: [], nextCursor: nil, total: 0)
      }

      let minimumDate = dateFrom ?? .distantPast
      let maximumDate = dateTo ?? .distantFuture
      let keys = StoredKeyRange(
        childrenOf: trackIdentityKeys.count == 1 ? trackIdentityKeys[0] : "\(appStoreID)")
      let (firstKey, endKey) = (keys.first, keys.end)
      let isInScope = #Predicate<TrackedKeywordDailyRanking> { snapshot in
        snapshot.snapshotKey >= firstKey && snapshot.snapshotKey < endKey
          && trackIdentityKeys.contains(snapshot.trackIdentityKey)
          && snapshot.searchedAt >= minimumDate
          && snapshot.searchedAt <= maximumDate
      }
      let total = try modelContext.fetchCount(
        FetchDescriptor<TrackedKeywordDailyRanking>(predicate: isInScope)
      )
      let hasCursor = historyCursor != nil
      let cursorTimestamp = historyCursor?.timestamp ?? .distantFuture
      let cursorTieKey = historyCursor?.tieKey ?? ""
      var snapshotDescriptor = FetchDescriptor<TrackedKeywordDailyRanking>(
        predicate: #Predicate { snapshot in
          isInScope.evaluate(snapshot)
            && (!hasCursor
              || snapshot.searchedAt < cursorTimestamp
              || (snapshot.searchedAt == cursorTimestamp && snapshot.snapshotKey > cursorTieKey))
        },
        sortBy: [
          SortDescriptor(\.searchedAt, order: .reverse),
          SortDescriptor(\.snapshotKey, comparator: .lexical, order: .forward),
        ]
      )
      snapshotDescriptor.fetchLimit = page.limit + 1
      let snapshotsWithLookahead = try modelContext.fetch(snapshotDescriptor)
      let pageSlice = try Self.historyPageFromLookahead(
        rowsWithLookahead: snapshotsWithLookahead,
        kind: .trackedRankings,
        scope: scope,
        page: page,
        timestamp: \.searchedAt,
        tieKey: \.snapshotKey
      )
      let rankedAppsBySnapshotKey = try Self.trackedRankedApps(
        snapshots: pageSlice.rows,
        limit: resultLimit,
        in: modelContext
      )
      let items = pageSlice.rows.map { snapshot in
        let rankedApps = rankedAppsBySnapshotKey[snapshot.snapshotKey]
          ?? BoundedHistoryRankedApps()
        return Self.trackedRankingSnapshot(
          snapshot,
          track: tracksByIdentityKey[snapshot.trackIdentityKey] ?? snapshot.keywordTrack,
          rankedApps: rankedApps.items,
          rankedAppsAvailableCount: rankedApps.total
        )
      }
      return OpenASOMCPPage(
        items: items,
        nextCursor: pageSlice.nextCursor,
        total: total
      )
    }
  }

  func listKeywordRankingResults(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    keyword: String? = nil,
    trackIdentityKey: String? = nil,
    queryKey: String? = nil,
    dateFrom: Date? = nil,
    dateTo: Date? = nil,
    resultLimit: Int? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPRankingCrawlSnapshot> {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let keyword = try keyword.map {
      try OpenASOMCPValidation.nonEmpty(
        $0,
        fieldName: "keyword",
        maximumLength: OpenASOMCPValidation.maximumHistoryKeywordLength
      )
    }
    let trackIdentityKey = try trackIdentityKey.map {
      try OpenASOMCPValidation.nonEmpty($0, fieldName: "track_identity_key").lowercased()
    }
    let queryKey = try queryKey.map {
      try OpenASOMCPValidation.nonEmpty($0, fieldName: "query_key").lowercased()
    }
    try OpenASOMCPValidation.dateRange(from: dateFrom, to: dateTo)
    let resultLimit = OpenASOMCPValidation.cappedLimit(
      resultLimit,
      default: ResponseLimits.defaultHistoryResultLimit,
      maximum: ResponseLimits.maximumHistoryResultLimit
    )
    let page = Self.boundedHistoryPage(page, resultLimit: resultLimit)
    let scope = OpenASOMCPHistoryScope(
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: platform,
      keyword: keyword,
      trackIdentityKey: trackIdentityKey,
      queryKey: queryKey,
      dateFrom: dateFrom,
      dateTo: dateTo,
      resultLimit: resultLimit
    )
    let historyCursor = try OpenASOMCPHistoryCursorCodec.decode(
      page.cursor,
      expectedKind: .rankingResults,
      expectedScope: scope
    )

    return try await backgroundModelStore.readTransaction { modelContext in
      let trackDescriptor = FetchDescriptor<TrackedAppKeyword>(
        predicate: #Predicate { track in
          track.appStoreID == appStoreID
        }
      )
      let tracks = try modelContext.fetch(trackDescriptor).filter { track in
        if !storefronts.isEmpty && !storefronts.contains(track.storefront) { return false }
        if let platform, track.platform != platform { return false }
        if let keyword, track.term.lowercased() != keyword.lowercased() {
          return false
        }
        if let trackIdentityKey, track.identityKey.lowercased() != trackIdentityKey { return false }
        if let queryKey, track.queryKey.lowercased() != queryKey { return false }
        return true
      }
      let queryKeys = Set(tracks.map { ExactText($0.queryKey) }).map(\.value)
      guard !queryKeys.isEmpty else {
        return OpenASOMCPPage(items: [], nextCursor: nil, total: 0)
      }

      let minimumDate = dateFrom ?? .distantPast
      let maximumDate = dateTo ?? .distantFuture
      let recoveryPrefix = RankingCrawlRecord.trackedRecoveryObservationKeyPrefix
      let isInScope = #Predicate<RankingCrawlRecord> { crawl in
        queryKeys.contains(crawl.queryKey)
          && crawl.observedAt >= minimumDate
          && crawl.observedAt <= maximumDate
          && !crawl.observationKey.starts(with: recoveryPrefix)
      }
      let total = try modelContext.fetchCount(
        FetchDescriptor<RankingCrawlRecord>(predicate: isInScope)
      )
      let hasCursor = historyCursor != nil
      let cursorTimestamp = historyCursor?.timestamp ?? .distantFuture
      let cursorTieKey = historyCursor?.tieKey ?? ""
      var crawlDescriptor = FetchDescriptor<RankingCrawlRecord>(
        predicate: #Predicate { crawl in
          isInScope.evaluate(crawl)
            && (!hasCursor
              || crawl.observedAt < cursorTimestamp
              || (crawl.observedAt == cursorTimestamp && crawl.observationKey > cursorTieKey))
        },
        sortBy: [
          SortDescriptor(\.observedAt, order: .reverse),
          SortDescriptor(\.observationKey, comparator: .lexical, order: .forward),
        ]
      )
      crawlDescriptor.fetchLimit = page.limit + 1
      let crawlsWithLookahead = try modelContext.fetch(crawlDescriptor)
      let pageSlice = try Self.historyPageFromLookahead(
        rowsWithLookahead: crawlsWithLookahead,
        kind: .rankingResults,
        scope: scope,
        page: page,
        timestamp: \.observedAt,
        tieKey: \.observationKey
      )
      let rankedAppsByCrawlKey = try Self.crawlRankedApps(
        crawls: pageSlice.rows,
        limit: resultLimit,
        in: modelContext
      )
      let items = pageSlice.rows.map { crawl in
        let rankedApps = rankedAppsByCrawlKey[crawl.observationKey]
          ?? BoundedHistoryRankedApps()
        return Self.rankingCrawlSnapshot(
          crawl,
          rankedApps: rankedApps.items,
          rankedAppsAvailableCount: rankedApps.total
        )
      }
      return OpenASOMCPPage(
        items: items,
        nextCursor: pageSlice.nextCursor,
        total: total
      )
    }
  }

  func listRatingHistory(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    dateFrom: Date? = nil,
    dateTo: Date? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPRatingSnapshot> {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    try OpenASOMCPValidation.dateRange(from: dateFrom, to: dateTo)
    let scope = OpenASOMCPHistoryScope(
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: nil,
      keyword: nil,
      trackIdentityKey: nil,
      queryKey: nil,
      dateFrom: dateFrom,
      dateTo: dateTo,
      resultLimit: nil
    )
    let historyCursor = try OpenASOMCPHistoryCursorCodec.decode(
      page.cursor,
      expectedKind: .ratings,
      expectedScope: scope
    )

    return try await backgroundModelStore.read { modelContext in
      let minimumDate = dateFrom ?? .distantPast
      let maximumDate = dateTo ?? .distantFuture
      let storefrontValues = Array(storefronts)
      let cursor = historyCursor.map { RatingHistoryStore.Cursor(observedAt: $0.timestamp, identityKey: $0.tieKey) }
      let history = try RatingHistoryStore.page(
        appStoreID: appStoreID, storefronts: storefrontValues,
        from: minimumDate, to: maximumDate, after: cursor, limit: page.limit + 1, in: modelContext
      )
      let total = history.total
      let ratingsWithLookahead = history.records
      let pageSlice = try Self.historyPageFromLookahead(
        rowsWithLookahead: ratingsWithLookahead,
        kind: .ratings,
        scope: scope,
        page: page,
        timestamp: \.observedAt,
        tieKey: \.identityKey
      )
      let items = pageSlice.rows.map(Self.ratingSnapshot)
      return OpenASOMCPPage(
        items: items,
        nextCursor: pageSlice.nextCursor,
        total: total
      )
    }
  }

  func getAppStoreMetadata(
    appStoreID: Int64,
    locale: String = "en-US",
    platform: String? = nil,
    scope: String = "live"
  ) async throws -> AppStoreMetadataSnapshot {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    guard locale.utf8.count <= 32,
          locale.range(of: "^[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*$", options: .regularExpression) != nil else {
      throw OpenASOError.providerUnavailable("Provide an exact App Store locale, such as en-US or de-DE.")
    }
    guard ["live", "editable"].contains(scope) else {
      throw OpenASOError.providerUnavailable("Metadata scope must be live or editable.")
    }
    let searchPlatform = try OpenASOMCPValidation.platform(platform)
    guard let credentials = await appStoreConnectCredentialsProvider(), credentials.isComplete else {
      throw OpenASOError.providerUnavailable("Connect App Store Connect in Settings to read owned metadata and the private keyword field.")
    }
    return try await Self.withRankingSearchTimeout(operationName: "App Store metadata") {
      try await AppStoreConnectMetadataService(httpClient: self.httpClient).snapshot(
        appStoreID: appStoreID, locale: locale,
        platform: searchPlatform == .mac ? "MAC_OS" : "IOS", scope: scope, credentials: credentials, now: self.now()
      )
    }
  }

  func auditKeywordTargeting(
    appStoreID: Int64, locale: String = "en-US", storefront: String = "us",
    platform: String? = nil, scope: String = "live", keywords: [String]? = nil,
    rankingLimit: Int = 5
  ) async throws -> KeywordTargetingAudit {
    let metadata = try await getAppStoreMetadata(appStoreID: appStoreID, locale: locale, platform: platform, scope: scope)
    let platform = try OpenASOMCPValidation.platform(platform)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let keywords = try await targetingKeywords(keywords, metadata: metadata, storefront: storefront, platform: platform)
    return try await makeTargetingAudit(
      metadata: metadata, storefront: storefront, platform: platform, keywords: keywords, rankingLimit: rankingLimit
    )
  }

  func compareMetadataDraft(
    appStoreID: Int64, locale: String = "en-US", storefront: String = "us", platform: String? = nil,
    scope: String = "live", keywords: [String]? = nil, proposedTitle: String? = nil,
    proposedSubtitle: String? = nil, proposedKeywords: String? = nil, expectedHash: String? = nil,
    rankingLimit: Int = 3
  ) async throws -> MetadataDraftComparison {
    guard proposedTitle != nil || proposedSubtitle != nil || proposedKeywords != nil else {
      throw OpenASOError.providerUnavailable("Provide at least one proposed metadata field.")
    }
    let metadata = try await getAppStoreMetadata(appStoreID: appStoreID, locale: locale, platform: platform, scope: scope)
    if let expectedHash, expectedHash != metadata.contentHash {
      throw OpenASOError.providerUnavailable("Metadata changed since the proposal baseline. Re-read and review the new snapshot.")
    }
    let platform = try OpenASOMCPValidation.platform(platform)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let keywords = try await targetingKeywords(keywords, metadata: metadata, storefront: storefront, platform: platform)
    let audit = try await makeTargetingAudit(
      metadata: metadata, storefront: storefront, platform: platform, keywords: keywords, rankingLimit: rankingLimit
    )
    return KeywordTargetingAnalysis.compare(audit, proposed: .init(
      title: proposedTitle ?? metadata.fields.title,
      subtitle: proposedSubtitle ?? metadata.fields.subtitle,
      keywords: proposedKeywords ?? metadata.fields.keywords
    ))
  }

  func recordMetadataBaseline(
    appStoreID: Int64, locale: String = "en-US", storefront: String = "us", platform: String? = nil,
    keywords: [String]? = nil, rankingLimit: Int = 5, label: String,
    acquisition: MetadataAcquisitionEvidence? = nil
  ) async throws -> MetadataBaseline {
    guard let metadataBaselineStore else {
      throw OpenASOError.providerUnavailable("Metadata baseline storage is unavailable in this runtime.")
    }
    let label = try OpenASOMCPValidation.nonEmpty(label, fieldName: "label", maximumLength: 200)
    try acquisition?.validate()
    let audit = try await auditKeywordTargeting(
      appStoreID: appStoreID, locale: locale, storefront: storefront, platform: platform,
      keywords: keywords, rankingLimit: rankingLimit
    )
    let record = MetadataBaseline(id: UUID(), label: label, capturedAt: now(), audit: audit, acquisition: acquisition)
    try await metadataBaselineStore.save(record)
    return record
  }

  func listMetadataBaselines(appStoreID: Int64, limit: Int = 20) async throws -> [MetadataBaselineSummary] {
    guard let metadataBaselineStore else {
      throw OpenASOError.providerUnavailable("Metadata baseline storage is unavailable in this runtime.")
    }
    return try await metadataBaselineStore.list(appStoreID: OpenASOMCPValidation.appStoreID(appStoreID), limit: limit)
  }

  func compareMetadataBaseline(
    baselineID: UUID, acquisition: MetadataAcquisitionEvidence? = nil
  ) async throws -> MetadataBaselineComparison {
    guard let metadataBaselineStore else {
      throw OpenASOError.providerUnavailable("Metadata baseline storage is unavailable in this runtime.")
    }
    try acquisition?.validate()
    let baseline = try await metadataBaselineStore.load(baselineID)
    let before = baseline.audit
    let metadata = try await getAppStoreMetadata(
      appStoreID: before.metadata.appStoreID, locale: before.metadata.locale, platform: before.searchPlatform
    )
    let after = try await makeTargetingAudit(
      metadata: metadata, storefront: before.storefront,
      platform: OpenASOMCPValidation.platform(before.searchPlatform),
      keywords: before.items.map(\.keyword), rankingLimit: 8,
      rankingKeywords: before.items.filter { $0.ranking != nil }.map(\.keyword)
    )
    let coverage = KeywordTargetingAnalysis.compare(before, proposed: metadata.fields)
    let afterByKeyword = Dictionary(uniqueKeysWithValues: after.items.map { ($0.keyword, $0) })
    let rankChanges = before.items.map { item in
      let left = item.ranking
      let right = afterByKeyword[item.keyword]?.ranking
      let comparable = left?.isNative == true && right?.isNative == true
        && (right?.observedAt ?? .distantPast) >= (left?.observedAt ?? .distantFuture)
      let improvement: Int?
      if comparable, let old = left?.rank, let current = right?.rank { improvement = old - current }
      else { improvement = nil }
      return MetadataRankChange(keyword: item.keyword, before: left, after: right, nativeRankImprovement: improvement)
    }
    var notes = [
      "The same keyword/storefront/platform set is compared before and after. Metadata coverage does not prove indexing.",
      "Rank deltas require native App Store observations with known positions in both samples. Fallback or absent ranks remain unknown.",
      "This is a before/after observation, not a randomized metadata experiment or proof of causality.",
      "Acquisition counts are caller-provided App Store Search aggregates, not per-keyword conversions; paid Apple Ads may be included.",
    ]
    if let old = baseline.acquisition, let current = acquisition,
       abs(old.periodEnd.timeIntervalSince(old.periodStart) - current.periodEnd.timeIntervalSince(current.periodStart)) > 1 {
      notes.append("Acquisition periods have different lengths; raw count changes are not directly comparable.")
    }
    let visibleChanged = before.metadata.fields.title != after.metadata.fields.title
      || before.metadata.fields.subtitle != after.metadata.fields.subtitle
    let metadataChanged: Bool? = visibleChanged ? true
      : (before.metadata.fields.keywords != nil && after.metadata.fields.keywords != nil
         ? before.metadata.fields.keywords != after.metadata.fields.keywords : nil)
    if metadataChanged == nil {
      notes.append("Private keyword availability is incomplete; a metadata change cannot be established from these snapshots.")
    }
    return .init(
      baselineID: baseline.id, label: baseline.label, before: before, after: after,
      metadataChanged: metadataChanged,
      versionChanged: before.metadata.versionID != after.metadata.versionID,
      gainedCoverage: coverage.gainedCoverage, lostCoverage: coverage.lostCoverage,
      rankChanges: rankChanges, acquisitionBefore: baseline.acquisition, acquisitionAfter: acquisition, notes: notes
    )
  }

  private func targetingKeywords(
    _ requested: [String]?, metadata: AppStoreMetadataSnapshot, storefront: String, platform: AppPlatform
  ) async throws -> [String] {
    let keywords: [String]
    if let requested { keywords = try OpenASOMCPValidation.keywords(requested) }
    else {
      keywords = try await backgroundModelStore.read { context in
        let appID = metadata.appStoreID
        let platformRaw = platform.rawValue
        let descriptor = FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate {
          $0.appStoreID == appID && $0.storefront == storefront && $0.platformRaw == platformRaw
        })
        let tracks = try context.fetch(descriptor)
        let metrics = try Self.metricValuesByQueryKey(queryKeys: tracks.map(\.queryKey), in: context)
        return tracks.sorted {
          let left = metrics[$0.queryKey]?.popularityScore ?? -1
          let right = metrics[$1.queryKey]?.popularityScore ?? -1
          return left == right ? $0.term < $1.term : left > right
        }.prefix(50).map(\.term)
      }
    }
    let selected = keywords.isEmpty && requested == nil
      ? try OpenASOMCPValidation.keywords([metadata.fields.title, metadata.fields.subtitle].filter { !$0.isEmpty })
      : keywords
    guard !selected.isEmpty, selected.count <= 50 else {
      throw OpenASOError.providerUnavailable("Audit between 1 and 50 distinct keywords.")
    }
    for term in selected { _ = try OpenASOMCPValidation.nonEmpty(term, fieldName: "keyword", maximumLength: 200) }
    return selected
  }

  private func makeTargetingAudit(
    metadata: AppStoreMetadataSnapshot, storefront: String, platform: AppPlatform,
    keywords: [String], rankingLimit: Int, rankingKeywords: [String]? = nil
  ) async throws -> KeywordTargetingAudit {
    let popularity = try await getKeywordPopularity(keywords: keywords, storefronts: [storefront], platform: platform.rawValue)
    let context = KeywordAppContext(
      name: metadata.fields.title,
      featureText: metadata.fields.subtitle + " " + (metadata.descriptionText ?? ""), locale: metadata.locale
    )
    var items = popularity.items.map {
      KeywordTargetingAnalysis.item(popularity: $0, metadata: metadata, context: context, ranking: nil)
    }.sorted {
      let left = $0.relevance.score >= 0.35
      let right = $1.relevance.score >= 0.35
      if left != right { return left }
      let leftScore = $0.popularity.popularityScore ?? -1
      let rightScore = $1.popularity.popularityScore ?? -1
      return leftScore == rightScore ? $0.keyword < $1.keyword : leftScore > rightScore
    }
    let selected = rankingKeywords ?? items.filter {
      $0.relevance.score >= 0.35 && (($0.popularity.popularityScore ?? 0) > 5 || $0.relevance.isOwnBrand)
    }.prefix(max(0, min(rankingLimit, 8))).map(\.keyword)
    var errors = popularity.providerErrors
    for keyword in selected.prefix(8) {
      try Task.checkCancellation()
      do {
        let row = try await getRankedAppsForKeyword(
          keyword: keyword, storefront: storefront, platform: platform.rawValue,
          targetAppStoreID: metadata.appStoreID, limit: 10
        )
        if let index = items.firstIndex(where: { $0.keyword == keyword }) {
          items[index] = KeywordTargetingAnalysis.item(
            popularity: items[index].popularity, metadata: metadata, context: context,
            ranking: .init(rank: row.targetRank, source: row.source, observedAt: row.observedAt, sampledResults: row.resultCount)
          )
          items[index].competition = KeywordTargetingCompetition.analyze(row)
        }
      } catch {
        try Task.checkCancellation()
        if let urlError = error as? URLError, urlError.code == .cancelled { throw CancellationError() }
        let mapped = OpenASOMCPErrorDTO(OpenASOError.map(error))
        errors.append(.init(storefront: storefront, error: .init(code: mapped.code, message: "\(keyword): \(mapped.message)")))
      }
    }
    return .init(
      metadata: metadata, metadataHash: metadata.contentHash, storefront: storefront,
      searchPlatform: platform.rawValue, generatedAt: now(), items: items,
      validation: KeywordTargetingAnalysis.validate(metadata.fields, locale: metadata.locale), providerErrors: errors,
      notes: [
        "Candidates are app-aware lexical hypotheses, not calibrated traffic or rank forecasts. Review semantic fit and competitor brands.",
        "Default candidates are the first 50 tracked terms ordered by stored popularity. Pass an explicit discovery shortlist to change this universe.",
        "Live rank checks sample ten results each; iTunes fallback never establishes native organic rank.",
        "Competition is a bounded native-result heuristic with confidence and evidence, not an Apple metric or rank forecast. Missing evidence is not low competition.",
        "Title/subtitle/keyword word presence and plural variants do not prove indexing. No metadata is published by this audit.",
      ]
    )
  }

  func scoreKeywords(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil
  ) async throws -> OpenASOMCPKeywordScoreResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let page = try await listKeywords(
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: platform,
      page: OpenASOMCPPageRequest(limit: 200, cursor: nil)
    )
    let contexts: [String: KeywordAppContext] = try await backgroundModelStore.read { modelContext in
      guard let app = try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext) else { return [:] }
      let storefronts = Set(page.items.map(\.storefront))
      let metadata = try Self.storefrontMetadata(
        appStoreID: appStoreID, storefronts: Array(storefronts), in: modelContext
      )
      let listings = try StorefrontListingStore.listings(of: Array(metadata.values), in: modelContext)
      return Dictionary(uniqueKeysWithValues: storefronts.map { storefront in
        let localized = metadata[storefront]
        let description = localized.flatMap { listings[$0.identityKey]?.descriptionText }
        return (storefront, KeywordAppContext(
          name: localized?.name ?? app.name,
          featureText: [localized?.subtitle ?? app.subtitle, description].compactMap { $0 }.joined(separator: " "),
          locale: localized?.servedLanguageCode ?? localized?.storefrontLanguageCode ?? "und"
        ))
      })
    }
    let scores = page.items.map {
      Self.keywordScore($0, context: contexts[$0.storefront] ?? KeywordAppContext(name: "", featureText: "", locale: "und"))
    }
    let summary = OpenASOMCPKeywordScoreSummary(
      totalCount: scores.count,
      defendCount: scores.filter { $0.priority == "defend" }.count,
      attackCount: scores.filter { $0.priority == "attack" }.count,
      longTailCount: scores.filter { $0.priority == "long_tail" }.count,
      brandCount: scores.filter { $0.priority == "brand" }.count,
      experimentalCount: scores.filter { $0.priority == "experimental" }.count,
      noisyCount: scores.filter { $0.priority == "noisy" }.count
    )
    return OpenASOMCPKeywordScoreResult(
      appStoreID: String(appStoreID),
      storefronts: Array(Set(scores.map(\.storefront))).sorted(),
      platform: platform,
      items: scores,
      summary: summary,
      notes: [
        "Scores use this app's localized metadata and own brand, not a category-specific keyword dictionary.",
        "Metadata overlap is a relevance hypothesis. Semantic fit and competitor intent still need review; popularity is not a relevance substitute.",
        "Use noisy keywords as pruning candidates unless separate ranking evidence proves relevance.",
        "Use defend keywords to monitor existing visibility and attack keywords to prioritize competitor opportunities.",
      ]
    )
  }

  func addKeywords(
    appStoreID: Int64,
    keywords: [String],
    storefronts: [String],
    platform: String? = nil
  ) async throws -> OpenASOMCPAddKeywordsResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let keywords = try OpenASOMCPValidation.keywords(keywords)
    let storefronts = try OpenASOMCPValidation.storefronts(storefronts)
    let platform = try OpenASOMCPValidation.platform(platform)
    guard !storefronts.isEmpty else {
      throw OpenASOError.providerUnavailable("Select at least one storefront.")
    }

    return try await backgroundModelStore.write { modelContext in
      guard try Self.fetchTrackedApp(appStoreID: appStoreID, in: modelContext) != nil else {
        throw OpenASOError.appNotFound
      }
      let candidates = storefronts.flatMap { storefront in
        keywords.map { AddKeywordsQueryResolver.Candidate(term: $0, storefront: storefront, platform: platform) }
      }
      let insertedTracks = try TrackedKeywordWriter.add(candidates, toApp: appStoreID, in: modelContext)
      var insertedKeys = Set(insertedTracks.map(\.identityKey))
      let skipped = candidates
        .filter { insertedKeys.remove($0.trackIdentityKey(appStoreID: appStoreID)) == nil }
        .map {
          OpenASOMCPSkippedKeyword(
            keyword: $0.term, storefront: $0.storefront, platform: $0.platform.rawValue, reason: "already_tracked"
          )
        }

      let metrics = try Self.metricsByQueryKey(
        queryKeys: insertedTracks.map(\.queryKey),
        in: modelContext
      )
      return OpenASOMCPAddKeywordsResult(
        summary: OpenASOMCPMutationSummary(
          inserted: insertedTracks.count,
          updated: 0,
          skipped: skipped.count,
          refreshed: 0,
          failed: 0
        ),
        inserted: insertedTracks.map {
          Self.keywordSummary(track: $0, recentRankings: [], metrics: metrics[$0.queryKey])
        },
        skipped: skipped
      )
    }
  }

  func removeKeywords(
    appStoreID: Int64, keywords: [String], storefronts: [String], platform: String? = nil
  ) async throws -> OpenASOMCPRemoveKeywordsResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let keywords = try OpenASOMCPValidation.keywords(keywords)
    let storefronts = try OpenASOMCPValidation.storefronts(storefronts)
    let platform = try OpenASOMCPValidation.platform(platform)
    guard !keywords.isEmpty, keywords.count <= 50, !storefronts.isEmpty, storefronts.count <= 3 else {
      throw OpenASOError.providerUnavailable("Provide 1...50 keywords and 1...3 explicit storefronts to untrack.")
    }
    return try await backgroundModelStore.write { modelContext in
      guard try Self.fetchTrackedApp(appStoreID: appStoreID, in: modelContext) != nil else {
        throw OpenASOError.appNotFound
      }
      let tracks = Dictionary(grouping: try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
        predicate: #Predicate { $0.appStoreID == appStoreID }
      )), by: \.identityKey)
      var removed: [TrackedAppKeyword] = []
      var skipped: [OpenASOMCPSkippedKeyword] = []
      for storefront in storefronts {
        for keyword in keywords {
          try Task.checkCancellation()
          let identity = TrackedAppKeyword.makeIdentityKey(appStoreID: appStoreID, term: keyword,
                                                         storefront: storefront, platform: platform)
          guard let matches = tracks[identity] else {
            skipped.append(.init(keyword: keyword, storefront: storefront, platform: platform.rawValue,
                                 reason: "not_tracked"))
            continue
          }
          removed += matches
        }
      }
      var summary = OpenASOMCPMutationSummary.empty
      summary.removed = removed.count
      summary.skipped = skipped.count
      let result = OpenASOMCPRemoveKeywordsResult(
        summary: summary,
        removed: removed.map { .init(keyword: $0.term, storefront: $0.storefront, platform: $0.platformRaw) },
        skipped: skipped
      )
      try TrackedKeywordWriter.delete(removed, in: modelContext)
      return result
    }
  }

  func updateKeywordNotes(
    appStoreID: Int64,
    keyword: String,
    storefront: String,
    platform: String?,
    notes: String
  ) async throws -> OpenASOMCPKeywordNotesResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let keyword = try OpenASOMCPValidation.keyword(keyword)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let platform = try OpenASOMCPValidation.platform(platform)
    let identityKey = TrackedAppKeyword.makeIdentityKey(
      appStoreID: appStoreID,
      term: keyword,
      storefront: storefront,
      platform: platform
    )

    return try await backgroundModelStore.write { modelContext in
      guard let track = try Self.fetchTrackedKeyword(identityKey: identityKey, in: modelContext) else {
        throw OpenASOError.appNotFound
      }
      track.notes = notes
      return OpenASOMCPKeywordNotesResult(
        track: try Self.keywordSummaries(for: [track], in: modelContext)[0],
        summary: OpenASOMCPMutationSummary(
          inserted: 0,
          updated: 1,
          skipped: 0,
          refreshed: 0,
          failed: 0
        )
      )
    }
  }

  func listScreenshots(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    page: OpenASOMCPPageRequest = OpenASOMCPPageRequest(limit: nil, cursor: nil)
  ) async throws -> OpenASOMCPPage<OpenASOMCPScreenshot> {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)
    return try await backgroundModelStore.read { modelContext in
      let screenshots = try Self.storedScreenshots(
        appStoreID: appStoreID, storefronts: storefronts, platform: platform, in: modelContext
      )
      let total = screenshots.count
      let items = Array(screenshots.dropFirst(page.offset).prefix(page.limit)).map(Self.screenshot)
      return OpenASOMCPPage(
        items: items,
        nextCursor: OpenASOMCPValidation.nextCursor(
          offset: page.offset,
          limit: page.limit,
          returnedCount: items.count,
          totalCount: total
        ),
        total: total
      )
    }
  }

  func exportScreenshots(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    destinationDirectoryPath: String
  ) async throws -> OpenASOMCPScreenshotExportResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let destinationDirectory = try OpenASOMCPValidation.writableDirectory(
      destinationDirectoryPath,
      createIfNeeded: true
    )

    let exportJobs = try await backgroundModelStore.read { modelContext in
      guard let storeApp = try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext) else {
        throw OpenASOError.appNotFound
      }

      return try Self.storedScreenshots(
        appStoreID: appStoreID, storefronts: storefronts, platform: platform, in: modelContext
      ).map { Self.screenshotDownloadJob($0, appName: storeApp.name) }
    }

    let result = await screenshotDownloadService.download(
      jobs: exportJobs, to: destinationDirectory)
    return OpenASOMCPScreenshotExportResult(
      destinationDirectoryPath: destinationDirectory.path,
      summary: OpenASOMCPMutationSummary(
        inserted: 0,
        updated: 0,
        skipped: 0,
        refreshed: result.completed.count,
        failed: result.failed.count
      ),
      completed: result.completed.map(Self.exportedScreenshot),
      failed: result.failed.map(Self.failedScreenshotExport)
    )
  }

  func compareAppPricing(
    appStoreIDs: [Int64],
    storefronts: [String]? = nil,
    platform: String? = nil,
    visibleProductAppStoreID: Int64? = nil
  ) async throws -> OpenASOMCPAppPricingComparison {
    let appStoreIDs = try Self.validatedPricingAppStoreIDs(appStoreIDs)
    let storefronts = try Self.validatedPricingStorefronts(storefronts)
    let platform = try OpenASOMCPValidation.platform(platform)
    let visibleProductAppStoreID = try visibleProductAppStoreID.map(
      OpenASOMCPValidation.appStoreID
    )
    if let visibleProductAppStoreID,
       !appStoreIDs.contains(visibleProductAppStoreID) {
      throw OpenASOError.providerUnavailable(
        "visibleProductAppStoreID must also appear in appStoreIDs."
      )
    }

    let rankedAppPricingService = rankedAppPricingService
    let visibleProductPricingService = visibleProductPricingService
    let outcomes = try await withThrowingTaskGroup(
      of: PricingFetchOutcome.self
    ) { group in
      for storefront in storefronts {
        group.addTask {
          do {
            let results = try await rankedAppPricingService.prices(
              for: appStoreIDs,
              storefrontCode: storefront,
              platform: platform
            )
            return .basePrices(
              storefront: storefront,
              results: results,
              error: nil
            )
          } catch is CancellationError {
            throw CancellationError()
          } catch {
            return .basePrices(
              storefront: storefront,
              results: nil,
              error: OpenASOMCPErrorDTO(OpenASOError.map(error))
            )
          }
        }

        if let visibleProductAppStoreID {
          group.addTask {
            do {
              let result = try await visibleProductPricingService.products(
                for: visibleProductAppStoreID,
                storefrontCode: storefront
              )
              return .visibleProducts(
                storefront: storefront,
                result: result,
                error: nil
              )
            } catch is CancellationError {
              throw CancellationError()
            } catch {
              return .visibleProducts(
                storefront: storefront,
                result: nil,
                error: OpenASOMCPErrorDTO(OpenASOError.map(error))
              )
            }
          }
        }
      }

      var collected: [PricingFetchOutcome] = []
      for try await outcome in group {
        collected.append(outcome)
      }
      return collected
    }
    try Task.checkCancellation()

    var baseResultsByStorefront: [String: [RankedAppPriceResult]] = [:]
    var visibleResultsByStorefront: [String: VisibleProductPriceResult] = [:]
    var failures: [OpenASOMCPPricingFailure] = []
    for outcome in outcomes {
      switch outcome {
      case .basePrices(let storefront, let results, let error):
        if let results {
          baseResultsByStorefront[storefront] = results
        } else if let error {
          failures.append(
            OpenASOMCPPricingFailure(
              scope: "base_price",
              appStoreID: nil,
              storefront: storefront,
              error: error
            )
          )
        }
      case .visibleProducts(let storefront, let result, let error):
        if let result {
          visibleResultsByStorefront[storefront] = result
        } else if let error {
          failures.append(
            OpenASOMCPPricingFailure(
              scope: "visible_products",
              appStoreID: visibleProductAppStoreID.map(String.init),
              storefront: storefront,
              error: error
            )
          )
        }
      }
    }

    let basePrices = storefronts.flatMap { storefront in
      let resultsByAppStoreID = Dictionary(
        uniqueKeysWithValues: (baseResultsByStorefront[storefront] ?? [])
          .map { ($0.appStoreID, $0) }
      )
      return appStoreIDs.compactMap { appStoreID in
        resultsByAppStoreID[appStoreID].map(Self.mcpBasePrice)
      }
    }
    let visibleProducts = storefronts.compactMap { storefront in
      visibleResultsByStorefront[storefront].map(Self.mcpVisibleProducts)
    }
    let orderedFailures = failures.sorted {
      if $0.storefront != $1.storefront {
        let lhsIndex = storefronts.firstIndex(of: $0.storefront)
          ?? storefronts.endIndex
        let rhsIndex = storefronts.firstIndex(of: $1.storefront)
          ?? storefronts.endIndex
        return lhsIndex < rhsIndex
      }
      return $0.scope < $1.scope
    }

    var notes = [
      "Base app prices come from Apple's public iTunes lookup endpoint and are cached in memory for six hours.",
      "Prices are returned exactly as displayed in each storefront; no currency conversion, tax estimate, or developer-proceeds estimate is applied.",
      "A storefront failure is reported without discarding successful storefront results.",
    ]
    if visibleProductAppStoreID != nil {
      notes.append(
        "Visible purchases come from the public App Store page, may be incomplete, and are limited to one selected app per request. Their names are the English ones where the app has them, and a page whose purchases can't be read is a failure, not an empty list."
      )
    }

    return OpenASOMCPAppPricingComparison(
      generatedAt: now(),
      appStoreIDs: appStoreIDs.map(String.init),
      storefronts: storefronts,
      platform: platform.rawValue,
      basePrices: basePrices,
      visibleProducts: visibleProducts,
      failures: orderedFailures,
      notes: notes
    )
  }

  func fetchWebsiteMarkdown(urlString: String) async throws -> OpenASOMCPWebsiteMarkdownResult {
    let sourceURL = try OpenASOMCPValidation.webURL(urlString)
    let markdownURL = try Self.markdownNewURL(for: sourceURL)
    var request = URLRequest(url: markdownURL)
    request.setValue("text/markdown,text/plain,*/*", forHTTPHeaderField: "Accept")

    let data = try await validatedData(for: request, using: httpClient)
    guard let markdown = String(data: data, encoding: .utf8) else {
      throw OpenASOError.providerUnavailable("The website's text could not be read, because it is not UTF-8.")
    }
    return OpenASOMCPWebsiteMarkdownResult(
      sourceURLString: sourceURL.absoluteString,
      markdownURLString: markdownURL.absoluteString,
      markdown: markdown,
      byteCount: data.count,
      fetchedAt: now()
    )
  }

  private static func validatedPricingAppStoreIDs(
    _ values: [Int64]
  ) throws -> [Int64] {
    guard !values.isEmpty else {
      throw OpenASOError.providerUnavailable(
        "Select at least one App Store ID."
      )
    }
    guard values.count <= ResponseLimits.maximumPricingAppCount else {
      throw OpenASOError.providerUnavailable(
        "Select at most \(ResponseLimits.maximumPricingAppCount) apps for pricing comparison."
      )
    }

    var seen = Set<Int64>()
    return try values.compactMap { value in
      let appStoreID = try OpenASOMCPValidation.appStoreID(value)
      return seen.insert(appStoreID).inserted ? appStoreID : nil
    }
  }

  private static func validatedPricingStorefronts(
    _ values: [String]?
  ) throws -> [String] {
    let requested = values ?? []
    guard requested.count <= ResponseLimits.maximumPricingStorefrontCount else {
      throw OpenASOError.providerUnavailable(
        "Select at most \(ResponseLimits.maximumPricingStorefrontCount) storefronts for pricing comparison."
      )
    }
    let storefronts = requested.isEmpty ? ["us"] : requested

    var seen = Set<String>()
    return try storefronts.compactMap { value in
      let validated = try OpenASOMCPValidation.storefront(value)
      let storefront = StorefrontCatalog.normalizedStorefrontCode(validated)
      guard storefront.count == 2,
            storefront.unicodeScalars.allSatisfy(
              CharacterSet.lowercaseLetters.contains
            ) else {
        throw OpenASOError.providerUnavailable(
          "Unsupported App Store storefront '\(value)'."
        )
      }
      return seen.insert(storefront).inserted ? storefront : nil
    }
  }

  private static func mcpBasePrice(
    _ result: RankedAppPriceResult
  ) -> OpenASOMCPAppStorefrontPrice {
    let kind: String
    let amount: Decimal?
    let displayPrice: String?
    let currencyCode: String?
    switch result.value {
    case .free(let value):
      kind = "free"
      amount = nil
      displayPrice = value
      currencyCode = nil
    case .paid(let value, let formattedValue, let currency):
      kind = "paid"
      amount = value
      displayPrice = formattedValue
      currencyCode = currency
    case .unavailable:
      kind = "unavailable"
      amount = nil
      displayPrice = nil
      currencyCode = nil
    }
    return OpenASOMCPAppStorefrontPrice(
      appStoreID: String(result.appStoreID),
      storefront: result.storefrontCode,
      kind: kind,
      amount: amount,
      displayPrice: displayPrice,
      currencyCode: currencyCode,
      observedAt: result.observedAt,
      source: "itunes_lookup"
    )
  }

  private static func mcpVisibleProducts(
    _ result: VisibleProductPriceResult
  ) -> OpenASOMCPVisibleProductPricing {
    OpenASOMCPVisibleProductPricing(
      appStoreID: String(result.appStoreID),
      storefront: result.storefrontCode,
      products: result.products.map {
        OpenASOMCPVisibleProductPrice(
          name: $0.name,
          displayPrice: $0.displayPrice
        )
      },
      observedAt: result.observedAt,
      isPotentiallyIncomplete: result.isPotentiallyIncomplete,
      isTruncated: result.isTruncated,
      source: "app_store_page"
    )
  }

  func fetchAppWebsiteMarkdown(appStoreID: Int64, storefront: String) async throws
    -> OpenASOMCPAppWebsiteMarkdownResult
  {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let resolved = try await appResolver.resolve(appStoreID: appStoreID, storefrontCode: storefront)
    let app = Self.resolvedApp(resolved)
    var discoveredURLs = Self.websiteCandidates(from: resolved)
    if discoveredURLs.isEmpty {
      let appStoreCandidates =
        (try? await fetchAppStoreWebsiteCandidates(from: resolved, storefront: storefront)) ?? []
      discoveredURLs = Self.deduplicatedWebsiteCandidates(discoveredURLs + appStoreCandidates)
    }
    guard let selectedURL = discoveredURLs.first else {
      return OpenASOMCPAppWebsiteMarkdownResult(
        app: app,
        discoveredURLs: [],
        selectedURLString: nil,
        markdownResult: nil,
        statusMessage:
          "No public seller, support, privacy, or developer website URL was available from App Store metadata."
      )
    }

    do {
      let markdown = try await fetchWebsiteMarkdown(urlString: selectedURL)
      return OpenASOMCPAppWebsiteMarkdownResult(
        app: app,
        discoveredURLs: discoveredURLs,
        selectedURLString: selectedURL,
        markdownResult: markdown,
        statusMessage: nil
      )
    } catch {
      return OpenASOMCPAppWebsiteMarkdownResult(
        app: app,
        discoveredURLs: discoveredURLs,
        selectedURLString: selectedURL,
        markdownResult: nil,
        statusMessage: OpenASOError.map(error).localizedDescription
      )
    }
  }

  private func fetchAppStoreWebsiteCandidates(from resolvedApp: ResolvedApp, storefront: String)
    async throws -> [String]
  {
    let appStoreURL = Self.appStorePageURL(from: resolvedApp, storefront: storefront)
    var request = URLRequest(url: appStoreURL, timeoutInterval: 20)
    request.setValue(
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
      forHTTPHeaderField: "User-Agent"
    )
    request.setValue(
      "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
      forHTTPHeaderField: "Accept")
    let data = try await validatedData(for: request, using: httpClient)
    guard let html = String(data: data, encoding: .utf8) else {
      throw OpenASOError.decodingFailed
    }
    return Self.websiteCandidates(fromAppStoreHTML: html)
  }

  func listCompetitors(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    limit: Int? = nil,
    lookbackDays: Int = 180,
    evidenceLimit: Int? = nil
  ) async throws -> [OpenASOMCPCompetitorSummary] {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try OpenASOMCPValidation.storefronts(storefronts)
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let limit = OpenASOMCPValidation.cappedLimit(limit, default: 12, maximum: 50)
    let evidenceLimit = OpenASOMCPValidation.cappedLimit(
      evidenceLimit,
      default: ResponseLimits.defaultCompetitorEvidence,
      maximum: ResponseLimits.maximumCompetitorEvidence
    )
    let asOf = now()
    return try await backgroundModelStore.read { modelContext in
      try Self.deriveCompetitors(
        appStoreID: appStoreID,
        storefronts: storefronts,
        platform: platform,
        lookbackDays: lookbackDays,
        asOf: asOf,
        limit: limit,
        evidenceLimit: evidenceLimit,
        in: modelContext
      )
    }
  }

  func getRankedAppsForKeyword(
    keyword: String,
    storefront: String,
    platform: String? = nil,
    targetAppStoreID: Int64? = nil,
    limit: Int? = nil
  ) async throws -> OpenASOMCPKeywordRankingEvidence {
    let provider = try requireRankingProvider()
    let keyword = try OpenASOMCPValidation.keyword(keyword)
    let storefront = try OpenASOMCPValidation.storefront(storefront)
    let platform = try OpenASOMCPValidation.platform(platform)
    let limit = OpenASOMCPValidation.cappedLimit(
      limit,
      default: ResponseLimits.defaultRankingAppLimit,
      maximum: ResponseLimits.maximumRankingAppLimit
    )
    let targetAppStoreID = try targetAppStoreID.map(OpenASOMCPValidation.appStoreID)
    let page = try await Self.withRankingSearchTimeout {
      try await provider.searchForList(
        keyword: keyword,
        storefrontCode: storefront,
        platform: platform,
        limit: limit,
        rankOf: targetAppStoreID
      )
    }
    return Self.keywordRankingEvidence(
      keyword: keyword,
      storefront: storefront,
      platform: platform,
      page: page,
      targetAppStoreID: targetAppStoreID,
      observedAt: now()
    )
  }

  func refreshKeywordRankings(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    limit: Int? = nil
  ) async throws -> OpenASOMCPKeywordRefreshResult {
    try Task.checkCancellation()
    let provider = try requireRankingProvider()
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let requestedLimit = limit
    let trackLimit = OpenASOMCPValidation.cappedLimit(
      requestedLimit,
      default: ResponseLimits.defaultKeywordRefreshTrackLimit,
      maximum: ResponseLimits.maximumKeywordRefreshTrackLimit
    )
    let resultLimit = SearchRankingCrawl.fullKeywordRankingLimit

    let reconciliationPlan = await rankingRefreshScheduler.makeReconciliationPlan()
    let candidateBatch: (
      candidates: [OpenASOMCPRankingRefreshScheduler.Candidate],
      totalCount: Int,
      activeAppIdentityKeys: Set<ExactText>,
      activeGlobalIdentityKeys: Set<ExactText>?
    )
    do {
      candidateBatch = try await backgroundModelStore.write { modelContext in
        let descriptor = FetchDescriptor<TrackedAppKeyword>(
          predicate: #Predicate { track in
            track.appStoreID == appStoreID
          }
        )
        let appTracks = try modelContext.fetch(descriptor)
        let activeAppIdentityKeys = Set(appTracks.map { ExactText($0.identityKey) })
        let matches = appTracks.filter { track in
          if !storefronts.isEmpty && !storefronts.contains(track.storefront) { return false }
          if let platform, track.platform != platform { return false }
          return true
        }

        let activeGlobalIdentityKeys: Set<ExactText>?
        let attemptsForApp: [TrackedAppKeywordRefreshAttempt]
        if reconciliationPlan.includesGlobalSweep {
          var activeIdentityDescriptor = FetchDescriptor<TrackedAppKeyword>()
          activeIdentityDescriptor.propertiesToFetch = [\.identityKey]
          let globalIdentityKeys = Set(
            try modelContext.fetch(activeIdentityDescriptor).map { ExactText($0.identityKey) }
          )
          activeGlobalIdentityKeys = globalIdentityKeys

          let allAttempts = try modelContext.fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
          )
          for attempt in allAttempts where !globalIdentityKeys.contains(ExactText(attempt.trackIdentityKey)) {
            modelContext.delete(attempt)
          }
          attemptsForApp = allAttempts.filter {
            $0.appStoreID == appStoreID
              && activeAppIdentityKeys.contains(ExactText($0.trackIdentityKey))
          }
        } else {
          activeGlobalIdentityKeys = nil
          let attemptDescriptor = FetchDescriptor<TrackedAppKeywordRefreshAttempt>(
            predicate: #Predicate { attempt in
              attempt.appStoreID == appStoreID
            }
          )
          let appAttempts = try modelContext.fetch(attemptDescriptor)
          for attempt in appAttempts where !activeAppIdentityKeys.contains(ExactText(attempt.trackIdentityKey)) {
            modelContext.delete(attempt)
          }
          attemptsForApp = appAttempts.filter {
            activeAppIdentityKeys.contains(ExactText($0.trackIdentityKey))
          }
        }

        let durableAttemptDateByIdentityKey = Dictionary(
          uniqueKeysWithValues: attemptsForApp.map {
            (ExactText($0.trackIdentityKey), $0.lastRankingRefreshAttemptAt)
          }
        )
        return (
          candidates: matches.map {
            OpenASOMCPRankingRefreshScheduler.Candidate(
              request: RankingRefreshRequest(track: $0),
              lastSuccessfulRefreshAt: $0.lastRefreshAt,
              lastDurableAttemptAt: durableAttemptDateByIdentityKey[$0.identityKey]
            )
          },
          totalCount: matches.count,
          activeAppIdentityKeys: activeAppIdentityKeys,
          activeGlobalIdentityKeys: activeGlobalIdentityKeys
        )
      }
      try Task.checkCancellation()
    } catch {
      await rankingRefreshScheduler.abandonGlobalSweep(reconciliationPlan.globalSweepToken)
      throw error
    }

    await rankingRefreshScheduler.reconcile(
      appStoreID: appStoreID,
      activeAppIdentityKeys: candidateBatch.activeAppIdentityKeys,
      activeGlobalIdentityKeys: candidateBatch.activeGlobalIdentityKeys,
      globalSweepToken: reconciliationPlan.globalSweepToken,
      attemptsBefore: reconciliationPlan.attemptsBefore
    )
    try Task.checkCancellation()
    let reservation = await rankingRefreshScheduler.reserve(
      appStoreID: appStoreID,
      candidates: candidateBatch.candidates,
      limit: trackLimit
    )

    if !reservation.requests.isEmpty {
      do {
        try Task.checkCancellation()
        let attemptedAt = now()
        // Commit the whole reservation before the first external call so a
        // failed attempt-state transaction leaves the provider untouched.
        try await persistRankingRefreshAttempts(
          reservation.requests,
          appStoreID,
          attemptedAt
        )
        for request in reservation.requests {
          try await rankingRefreshScheduler.markAttemptStarted(
            request,
            in: reservation,
            attemptedAt: attemptedAt
          )
        }
      } catch {
        await rankingRefreshScheduler.release(reservation)
        throw error
      }
    }

    var fetched: [(
      request: RankingRefreshRequest,
      page: SearchRankingPage?,
      fetchedAt: Date?,
      error: OpenASOError?
    )] = []
    do {
      for request in reservation.requests {
        try Task.checkCancellation()
        do {
          let page = try await Self.withRankingSearchTimeout {
            try await provider.search(
              keyword: request.term,
              storefrontCode: request.storefront,
              platform: request.platform,
              limit: resultLimit
            )
          }
          fetched.append((request, page, now(), nil))
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          try Task.checkCancellation()
          fetched.append((request, nil, nil, OpenASOError.map(error)))
        }
      }
      try Task.checkCancellation()

      // Every page is complete in itself. Short transactions let the app and
      // other processes write in between.
      let fetchedResults = fetched
      for batch in fetchedResults.batches(of: ResponseLimits.rankingPersistenceBatchSize) {
        let enrichmentPageResults = try await backgroundModelStore.write { modelContext in
          try batch.compactMap { item -> RankingRefreshPageResult? in
            guard let page = item.page, let observedAt = item.fetchedAt else {
              if let error = item.error,
                let track = try Self.fetchTrackedKeyword(
                  identityKey: item.request.identityKey, in: modelContext)
              {
                try TrackedKeywordRefreshStatusStore.set(
                  "Ranking failed to refresh. \(error.localizedDescription)",
                  domain: .ranking,
                  for: track,
                  updatedAt: now(),
                  in: modelContext
                )
              }
              return nil
            }
            guard let rankingRefreshCoordinator else {
              try Self.persistRankingPage(
                page,
                request: item.request,
                appStoreID: appStoreID,
                observedAt: observedAt,
                appCatalogService: appCatalogService,
                in: modelContext
              )
              return nil
            }
            let persistence = try rankingRefreshCoordinator.persistRankingPageTransaction(
              RankingRefreshPageResult(
                request: item.request,
                page: page,
                searchedAt: observedAt,
                observedHour: nil,
                submissionCount: 0,
                winningCount: 0,
                confidence: nil
              ),
              in: modelContext,
              rebuildDerivedStats: true
            )
            return persistence.appliedSharedObservation ? persistence.canonicalPageResult : nil
          }
        }
        for pageResult in enrichmentPageResults {
          rankingRefreshCoordinator?.scheduleTopRankingMetadataEnrichment(for: pageResult)
        }
      }

      let outcomes = try await backgroundModelStore.read { modelContext in
        let tracks = try Self.trackedKeywords(
          identityKeys: fetchedResults.map(\.request.identityKey), in: modelContext
        )
        let summaries = Dictionary(
          try Self.keywordSummaries(for: tracks, in: modelContext).map { (ExactText($0.trackIdentityKey), $0) },
          uniquingKeysWith: { first, _ in first }
        )
        return fetchedResults.compactMap { item -> OpenASOMCPKeywordRefreshOutcome? in
          guard let track = summaries[item.request.identityKey] else { return nil }
          var provenance: OpenASOMCPRankingProvenance?
          if let page = item.page, let fetchedAt = item.fetchedAt {
            provenance = Self.rankingProvenance(request: item.request, page: page, fetchedAt: fetchedAt)
          }
          return OpenASOMCPKeywordRefreshOutcome(
            track: track,
            rankingProvenance: provenance,
            error: item.error.map(OpenASOMCPErrorDTO.init)
          )
        }
      }
      let failures = outcomes.filter { $0.error != nil }.count
      let result = OpenASOMCPKeywordRefreshResult(
        summary: OpenASOMCPMutationSummary(
          inserted: 0,
          updated: 0,
          skipped: max(0, candidateBatch.totalCount - reservation.requests.count),
          refreshed: outcomes.count - failures,
          failed: failures
        ),
        outcomes: outcomes,
        notes: Self.keywordRankingRefreshNotes(
          requestedLimit: requestedLimit,
          appliedLimit: trackLimit
        )
      )
      await rankingRefreshScheduler.release(reservation)
      return result
    } catch {
      await rankingRefreshScheduler.release(reservation)
      throw error
    }
  }

  func refreshKeywordMetrics(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    keywords: [String]? = nil
  ) async throws -> OpenASOMCPKeywordRefreshResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = Set(try OpenASOMCPValidation.storefronts(storefronts))
    let platform = try platform.map(OpenASOMCPValidation.platform)

    let selectedKeywords: Set<String>?
    if let keywords {
      let normalized = try OpenASOMCPValidation.keywords(keywords)
      guard !normalized.isEmpty, normalized.count <= 50 else {
        throw OpenASOError.providerUnavailable("Select between 1 and 50 keywords for a filtered metric refresh.")
      }
      selectedKeywords = Set(normalized.map(AppleAdsSearchTermPopularity.normalized))
    } else {
      selectedKeywords = nil
    }

    let trackIdentityKeys = try await backgroundModelStore.read { modelContext in
      let descriptor = FetchDescriptor<TrackedAppKeyword>(
        predicate: #Predicate { track in
          track.appStoreID == appStoreID
        }
      )
      return try modelContext.fetch(descriptor).filter { track in
        if !storefronts.isEmpty && !storefronts.contains(track.storefront) { return false }
        if let platform, track.platform != platform { return false }
        if let selectedKeywords, !selectedKeywords.contains(AppleAdsSearchTermPopularity.normalized(track.term)) {
          return false
        }
        return true
      }.map(\.identityKey)
    }

    var refreshErrorsByIdentityKey: [String: String] = [:]
    var skippedIdentityKeys: Set<String> = []
    var batchSummary: OpenASOMCPKeywordRefreshBatchSummary?
    if let keywordMetricsService {
      let refreshResult = try await keywordMetricsService.refreshMetricsBatch(
        for: trackIdentityKeys,
        using: backgroundModelStore
      )
      let refreshState = try await backgroundModelStore.read { modelContext in
        var errors: [String: String] = [:]
        var skipped: Set<String> = []
        let identityKeys = Dictionary(
          try Self.trackedKeywords(identityKeys: trackIdentityKeys, in: modelContext)
            .map { ($0.persistentModelID, $0.identityKey) },
          uniquingKeysWith: { first, _ in first }
        )
        for outcome in refreshResult.outcomes {
          guard let identityKey = identityKeys[outcome.trackID] else { continue }
          if let errorMessage = outcome.errorMessage {
            errors[identityKey] = errorMessage
          }
          if outcome.isSkipped {
            skipped.insert(identityKey)
          }
        }
        return (errors: errors, skipped: skipped)
      }
      refreshErrorsByIdentityKey = refreshState.errors
      skippedIdentityKeys = refreshState.skipped
      if refreshResult.skippedCount > 0 || !refreshResult.batchErrors.isEmpty {
        batchSummary = OpenASOMCPKeywordRefreshBatchSummary(
          skipped: refreshResult.skippedCount,
          errors: refreshResult.batchErrors.map {
            OpenASOMCPErrorDTO(code: $0.code.rawValue, message: $0.message)
          }
        )
      }
    } else {
      let message = "Popularity failed to fetch. \(AppleAdsPopularityFallbackMessaging.anyConnectionRequired)"
      try await backgroundModelStore.write { modelContext in
        for track in try Self.trackedKeywords(identityKeys: trackIdentityKeys, in: modelContext) {
          try TrackedKeywordRefreshStatusStore.set(
            message,
            domain: .popularity,
            for: track,
            updatedAt: now(),
            in: modelContext
          )
        }
      }
      refreshErrorsByIdentityKey = Dictionary(trackIdentityKeys.map { ($0, message) }) { first, _ in first }
    }

    let refreshErrors = refreshErrorsByIdentityKey
    let skippedTracks = skippedIdentityKeys
    let refreshBatchSummary = batchSummary
    return try await backgroundModelStore.read { modelContext in
      let tracks = try Self.trackedKeywords(identityKeys: trackIdentityKeys, in: modelContext)
      let outcomes = try Self.keywordSummaries(for: tracks, in: modelContext).map { track in
        let error = skippedTracks.contains(track.trackIdentityKey)
          ? nil
          : refreshErrors[track.trackIdentityKey]
            ?? track.popularityStatusMessage
        return OpenASOMCPKeywordRefreshOutcome(
          track: track,
          rankingProvenance: nil,
          error: error.map {
            OpenASOMCPErrorDTO(
              code: $0.localizedCaseInsensitiveContains("Connect Apple Ads")
                ? "apple_ads_not_configured"
                : "keyword_popularity_unavailable",
              message: $0
            )
          }
        )
      }
      let perTrackFailures = outcomes.filter { $0.error != nil }.count
      let batchFailures = refreshBatchSummary?.errors.count ?? 0
      let skipped = refreshBatchSummary?.skipped ?? 0
      let updated = max(0, outcomes.count - skipped)
      return OpenASOMCPKeywordRefreshResult(
        summary: OpenASOMCPMutationSummary(
          inserted: 0,
          updated: updated,
          skipped: skipped,
          refreshed: max(0, updated - perTrackFailures),
          failed: perTrackFailures + batchFailures
        ),
        outcomes: outcomes,
        batchSummary: refreshBatchSummary
      )
    }
  }

  /// Queries popularity for discovery terms without requiring tracked keywords.
  func getKeywordPopularity(
    keywords: [String],
    storefronts: [String]? = nil,
    platform: String? = nil
  ) async throws -> OpenASOMCPKeywordPopularityResult {
    let keywords = try OpenASOMCPValidation.keywords(keywords)
    guard !keywords.isEmpty, keywords.count <= 50 else {
      throw OpenASOError.providerUnavailable("Look up between 1 and 50 distinct keywords per call.")
    }
    for keyword in keywords {
      _ = try OpenASOMCPValidation.nonEmpty(keyword, fieldName: "keyword", maximumLength: 200)
    }
    let requested = try OpenASOMCPValidation.storefronts(storefronts)
    let storefronts = requested.isEmpty ? ["us"] : requested
    guard storefronts.count <= 3 else {
      throw OpenASOError.providerUnavailable("Look up popularity in at most three storefronts per call.")
    }
    let platform = try OpenASOMCPValidation.platform(platform)
    var items: [OpenASOMCPKeywordPopularity] = []
    var errors: [OpenASOMCPKeywordSuggestionProviderError] = []
    for storefront in storefronts {
      try Task.checkCancellation()
      var rows: [KeywordPopularityLookup] = []
      var failure: String?
      do {
        guard let keywordMetricsService else {
          throw OpenASOError.providerUnavailable("Apple Ads popularity lookup is unavailable in this runtime.")
        }
        rows = try await Self.withRankingSearchTimeout(operationName: "Keyword popularity") {
          try await keywordMetricsService.lookupPopularity(
            for: keywords, storefront: storefront, now: self.now
          )
        }
      } catch {
        try Task.checkCancellation()
        if let error = error as? URLError, error.code == .cancelled { throw CancellationError() }
        let mapped = OpenASOError.map(error)
        failure = mapped.localizedDescription
        errors.append(.init(storefront: storefront, error: OpenASOMCPErrorDTO(mapped)))
      }
      let byKeyword = Dictionary(uniqueKeysWithValues: rows.map {
        (AppleAdsSearchTermPopularity.normalized($0.keyword), $0)
      })
      items.append(contentsOf: keywords.map { keyword in
        let row = byKeyword[AppleAdsSearchTermPopularity.normalized(keyword)]
        return OpenASOMCPKeywordPopularity(
          keyword: keyword,
          storefront: storefront,
          platform: platform.rawValue,
          popularityScore: row?.popularityScore,
          source: row?.source,
          observedAt: row?.observedAt ?? now(),
          unavailableReason: row?.unavailableReason ?? failure
        )
      })
    }
    return .init(items: items, providerErrors: errors, notes: [
      "Fresh market popularity uses the official Apple Ads API, then the saved web session for missing terms. This lookup creates no tracks and stores no metrics.",
      "A missing score is unknown, not zero. A score at or below 5 is weak demand evidence; prioritize relevant terms above that floor. Popularity is an index, not exact search volume."
    ])
  }

  func suggestKeywords(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    limit: Int? = nil,
    websiteMarkdown: String? = nil,
    seedKeyword: String? = nil,
    offset: Int = 0,
    rankingLimit: Int? = nil
  ) async throws -> OpenASOMCPKeywordSuggestionResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try await normalizedDiscoveryStorefronts(storefronts, appStoreID: appStoreID)
    let platform = try OpenASOMCPValidation.platform(platform)
    let limit = OpenASOMCPValidation.cappedLimit(
      limit,
      default: ResponseLimits.defaultLandscapeKeywordLimit,
      maximum: ResponseLimits.maximumLandscapeKeywordLimit
    )
    let app = try await appSummaryResolvingCatalog(
      appStoreID: appStoreID, storefront: storefronts.first ?? "us")
    let seedKeyword = try seedKeyword.map {
      try OpenASOMCPValidation.nonEmpty($0, fieldName: "seed_keyword", maximumLength: 200)
    }
    guard (0...1_000).contains(offset) else {
      throw OpenASOError.providerUnavailable("Suggestion offset must be between 0 and 1000.")
    }
    let rankingLimit = max(0, min(rankingLimit ?? ResponseLimits.keywordVerificationSearchBudget,
                                  ResponseLimits.keywordVerificationSearchBudget))
    var seeds = try await seedKeywords(
      appStoreID: appStoreID,
      storefronts: storefronts,
      limit: limit * 2,
      websiteMarkdown: websiteMarkdown
    )
    let metadataSeeds = seeds.map(\.keyword)
    var appleAds = try await appleAdsSuggestions(
      appStoreID: appStoreID,
      storefronts: storefronts,
      seedKeyword: seedKeyword,
      limit: limit,
      offset: offset
    )
    let trackedKeys = try await trackedQueryKeys(appStoreID: appStoreID)
    var freshMetrics: [String: KeywordMetricValue] = [:]
    for index in appleAds.suggestions.indices {
      let row = appleAds.suggestions[index]
      appleAds.suggestions[index].isTracked = trackedKeys.contains(
        TrackedAppKeyword.makeQueryKey(term: row.keyword, storefront: row.requestedStorefront, platform: platform)
      )
    }
    for storefront in storefronts.prefix(3) {
      let keywords = appleAds.suggestions.filter { $0.requestedStorefront == storefront }.map(\.keyword)
      guard !keywords.isEmpty, keywordMetricsService != nil else { continue }
      let popularity = try await getKeywordPopularity(
        keywords: keywords, storefronts: [storefront], platform: platform.rawValue
      )
      appleAds.errors.append(contentsOf: popularity.providerErrors)
      let byKeyword = Dictionary(uniqueKeysWithValues: popularity.items.map {
        (AppleAdsSearchTermPopularity.normalized($0.keyword), $0)
      })
      for index in appleAds.suggestions.indices where appleAds.suggestions[index].requestedStorefront == storefront {
        let term = appleAds.suggestions[index].keyword
        let key = TrackedAppKeyword.makeQueryKey(term: term, storefront: storefront, platform: platform)
        let evidence = byKeyword[AppleAdsSearchTermPopularity.normalized(term)]
        appleAds.suggestions[index].popularity = evidence
        appleAds.suggestions[index].isTracked = trackedKeys.contains(key)
        if let score = evidence?.popularityScore {
          freshMetrics[key] = .init(popularityScore: score, difficultyScore: nil)
        }
      }
    }
    appleAds.suggestions.sort {
      let left = $0.popularity?.popularityScore ?? -1
      let right = $1.popularity?.popularityScore ?? -1
      if left != right { return left > right }
      if $0.suggestionScore != $1.suggestionScore {
        return ($0.suggestionScore ?? -1) > ($1.suggestionScore ?? -1)
      }
      return $0.keyword < $1.keyword
    }
    appleAds.notes.append("Suggestions are ordered by fresh market popularity, then contextual suggestion score. Use relevant above-floor terms as new seed_keyword values; use suggestionPages.nextOffset to explore another page. ranking_limit: 0 skips ranking searches during expansion.")
    // Put Apple's candidates inside the existing verification budget. Keep the
    // complete bounded suggestion page in the response even when ranking is capped.
    var seedsByKeyword = Dictionary(uniqueKeysWithValues: seeds.map { ($0.keyword, $0) })
    var appleKeywords: [String] = []
    for suggestion in appleAds.suggestions {
      let keyword = AppleAdsSearchTermPopularity.normalized(suggestion.keyword)
      if !appleKeywords.contains(keyword) { appleKeywords.append(keyword) }
      if var existing = seedsByKeyword[keyword] {
        existing.sources.insert("apple_ads_keyword_suggestions")
        seedsByKeyword[keyword] = existing
      } else {
        seedsByKeyword[keyword] = KeywordSeed(
          keyword: keyword,
          sources: ["apple_ads_keyword_suggestions"],
          storefronts: []
        )
      }
      if seedsByKeyword[keyword]?.storefronts != nil {
        seedsByKeyword[keyword]?.storefronts?.insert(suggestion.requestedStorefront)
      }
      seedsByKeyword[keyword]?.appleAdsStorefronts.insert(suggestion.requestedStorefront)
    }
    seeds = appleKeywords.compactMap { seedsByKeyword.removeValue(forKey: $0) }
      + seeds.filter { seedsByKeyword[$0.keyword] != nil }
    let candidates: KeywordVerificationResult
    if rankingLimit == 0 {
      candidates = KeywordVerificationResult(candidates: [], errors: [])
    } else {
      candidates = try await verifyKeywordSeeds(
        seeds, appStoreID: appStoreID, storefronts: storefronts, platform: platform,
        limit: limit, searchBudget: rankingLimit, metricsOverride: freshMetrics
      )
    }
    return OpenASOMCPKeywordSuggestionResult(
      app: app,
      generatedAt: now(),
      candidates: candidates.candidates,
      errors: candidates.errors,
      appleAdsSuggestions: appleAds.suggestions,
      providerErrors: appleAds.errors,
      notes: appleAds.notes,
      suggestionPages: appleAds.pages,
      metadataSeeds: metadataSeeds
    )
  }

  private func appleAdsSuggestions(
    appStoreID: Int64,
    storefronts: [String],
    seedKeyword: String?,
    limit: Int,
    offset: Int
  ) async throws -> (
    suggestions: [OpenASOMCPAppleAdsKeywordSuggestion],
    errors: [OpenASOMCPKeywordSuggestionProviderError],
    notes: [String],
    pages: [OpenASOMCPKeywordSuggestionPage]
  ) {
    guard let api = appleAdsPlatformAPI,
          let credentials = await appleAdsCredentialsProvider(), credentials.canVerify else {
      return ([], [], ["Apple Ads API credentials are unavailable; candidates use app metadata and optional website text."], [])
    }
    var suggestions: [OpenASOMCPAppleAdsKeywordSuggestion] = []
    var errors: [OpenASOMCPKeywordSuggestionProviderError] = []
    var pages: [OpenASOMCPKeywordSuggestionPage] = []
    var notes = [
      "Apple Ads suggestionScore is contextual to the app and seed, not country-wide market popularity. requestedStorefront records the request; Apple does not return a country with each suggestion.",
      "Apple Ads suggestions may lack ranking verification when the live-search budget is exhausted. This tool does not add keywords or change stored popularity."
    ]
    for storefront in storefronts.prefix(3) {
      try Task.checkCancellation()
      do {
        let rows = try await Self.withRankingSearchTimeout(operationName: "Apple Ads suggestions") {
          try await api.keywordSuggestions(
            appStoreID: appStoreID,
            countryOrRegion: storefront,
            seedKeyword: seedKeyword,
            limit: limit,
            offset: offset,
            using: credentials
          )
        }
        try Task.checkCancellation()
        pages.append(.init(
          requestedStorefront: storefront, seedKeyword: seedKeyword, offset: offset,
          limit: limit, returnedCount: rows.count,
          nextOffset: rows.count == limit && offset + limit <= 1_000 ? offset + limit : nil
        ))
        suggestions.append(contentsOf: rows.prefix(limit).map {
          OpenASOMCPAppleAdsKeywordSuggestion(
            keyword: $0.keyword,
            suggestionScore: $0.suggestionScore,
            requestedStorefront: storefront,
            seedKeyword: seedKeyword,
            observedAt: now()
          )
        })
      } catch is CancellationError {
        throw CancellationError()
      } catch let error as URLError where error.code == .cancelled {
        throw CancellationError()
      } catch {
        try Task.checkCancellation()
        errors.append(.init(storefront: storefront, error: OpenASOMCPErrorDTO(OpenASOError.map(error))))
      }
    }
    if storefronts.count > 3 {
      notes.append("Apple Ads discovery is capped at the first three storefronts per call. Request remaining storefronts in another call.")
    }
    if suggestions.isEmpty {
      notes.append("Apple Ads returned no candidates; metadata and optional website candidates remain available.")
    }
    return (suggestions, errors, notes, pages)
  }

  func refreshReviews(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    limitPerStorefront: Int? = nil
  ) async throws -> OpenASOMCPReviewRefreshResult {
    guard let reviewService else {
      throw OpenASOError.providerUnavailable(
        "Review refresh is not configured for this MCP server.")
    }
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try await normalizedDiscoveryStorefronts(storefronts, appStoreID: appStoreID)
    let reviewLimit = OpenASOMCPValidation.cappedLimit(
      limitPerStorefront,
      default: ResponseLimits.defaultReviewRefreshLimit,
      maximum: ResponseLimits.maximumReviewRefreshLimit
    )

    _ = try await appSummaryResolvingCatalog(
      appStoreID: appStoreID, storefront: storefronts.first ?? "us")

    var fetchedByStorefront:
      [(
        storefront: String, reviews: [AppStorefrontReviewResult], reachedLimit: Bool,
        error: OpenASOError?
      )] = []
    for storefront in storefronts {
      do {
        var reviews: [AppStorefrontReviewResult] = []
        _ = try await reviewService.fetchReviewPages(appStoreID: appStoreID, storefront: storefront)
        { page in
          reviews.append(contentsOf: page)
          return reviews.count < reviewLimit
        }
        let reachedLimit = reviews.count >= reviewLimit
        fetchedByStorefront.append(
          (storefront, Array(reviews.prefix(reviewLimit)), reachedLimit, nil))
      } catch {
        fetchedByStorefront.append((storefront, [], false, OpenASOError.map(error)))
      }
    }

    let fetchedResults = fetchedByStorefront
    return try await backgroundModelStore.write { modelContext in
      guard let storeApp = try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext) else {
        throw OpenASOError.appNotFound
      }
      var outcomes: [OpenASOMCPReviewRefreshOutcomeDTO] = []
      for fetched in fetchedResults {
        if let error = fetched.error {
          outcomes.append(
            OpenASOMCPReviewRefreshOutcomeDTO(
              appStoreID: String(appStoreID),
              storefront: fetched.storefront,
              fetchedReviews: 0,
              storedReviews: 0,
              reachedLimit: false,
              error: OpenASOMCPErrorDTO(error)
            ))
          continue
        }
        let stored = try reviewService.upsert(fetched.reviews, storeApp: storeApp, in: modelContext)
        outcomes.append(
          OpenASOMCPReviewRefreshOutcomeDTO(
            appStoreID: String(appStoreID),
            storefront: fetched.storefront,
            fetchedReviews: fetched.reviews.count,
            storedReviews: stored,
            reachedLimit: fetched.reachedLimit,
            error: nil
          ))
      }

      let failures = outcomes.filter { $0.error != nil }.count
      return OpenASOMCPReviewRefreshResult(
        summary: OpenASOMCPMutationSummary(
          inserted: outcomes.reduce(0) { $0 + $1.storedReviews },
          updated: 0,
          skipped: 0,
          refreshed: outcomes.reduce(0) { $0 + $1.fetchedReviews },
          failed: failures
        ),
        outcomes: outcomes,
        reviewLimitPerStorefront: reviewLimit,
        notes: outcomes.contains { $0.reachedLimit }
          ? [
            "Review refresh stopped at the per-storefront cap. Use list_reviews pagination to inspect stored reviews."
          ]
          : []
      )
    }
  }

  func downloadAllReviews(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    batchPageCount: Int? = nil
  ) async throws -> OpenASOMCPReviewDownloadResult {
    guard let reviewService else {
      throw OpenASOError.providerUnavailable(
        "Review refresh is not configured for this MCP server.")
    }
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try await normalizedDiscoveryStorefronts(storefronts, appStoreID: appStoreID)
    let batchPageCount = OpenASOMCPValidation.cappedLimit(
      batchPageCount,
      default: ResponseLimits.defaultReviewDownloadBatchPageCount,
      maximum: ResponseLimits.maximumReviewDownloadBatchPageCount
    )

    _ = try await appSummaryResolvingCatalog(
      appStoreID: appStoreID, storefront: storefronts.first ?? "us")

    var outcomes: [OpenASOMCPReviewDownloadOutcomeDTO] = []
    for storefront in storefronts {
      var pendingReviews: [AppStorefrontReviewResult] = []
      var pendingPageCount = 0
      var fetchedReviews = 0
      var storedReviews = 0
      var batchCount = 0

      func flushPendingReviews() async throws {
        guard !pendingReviews.isEmpty else { return }
        let batch = pendingReviews
        let stored = try await backgroundModelStore.write { modelContext in
          guard let storeApp = try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext)
          else {
            throw OpenASOError.appNotFound
          }
          return try reviewService.upsert(batch, storeApp: storeApp, in: modelContext)
        }
        pendingReviews.removeAll(keepingCapacity: true)
        pendingPageCount = 0
        storedReviews += stored
        batchCount += 1
      }

      do {
        _ = try await reviewService.fetchReviewPages(appStoreID: appStoreID, storefront: storefront)
        { page in
          pendingReviews.append(contentsOf: page)
          pendingPageCount += 1
          fetchedReviews += page.count
          if pendingPageCount >= batchPageCount {
            try await flushPendingReviews()
          }
          return true
        }
        try await flushPendingReviews()
        outcomes.append(
          OpenASOMCPReviewDownloadOutcomeDTO(
            appStoreID: String(appStoreID),
            storefront: storefront,
            fetchedReviews: fetchedReviews,
            storedReviews: storedReviews,
            batchCount: batchCount,
            exhausted: true,
            error: nil
          ))
      } catch {
        var outcomeError = OpenASOError.map(error)
        if !pendingReviews.isEmpty {
          do {
            try await flushPendingReviews()
          } catch {
            outcomeError = OpenASOError.map(error)
          }
        }
        outcomes.append(
          OpenASOMCPReviewDownloadOutcomeDTO(
            appStoreID: String(appStoreID),
            storefront: storefront,
            fetchedReviews: fetchedReviews,
            storedReviews: storedReviews,
            batchCount: batchCount,
            exhausted: false,
            error: OpenASOMCPErrorDTO(outcomeError)
          ))
      }
    }

    let failures = outcomes.filter { $0.error != nil }.count
    return OpenASOMCPReviewDownloadResult(
      summary: OpenASOMCPMutationSummary(
        inserted: outcomes.reduce(0) { $0 + $1.storedReviews },
        updated: 0,
        skipped: 0,
        refreshed: outcomes.reduce(0) { $0 + $1.fetchedReviews },
        failed: failures
      ),
      outcomes: outcomes,
      batchPageCount: batchPageCount,
      notes: [
        "This tool exhausts each selected storefront and can be slow for large apps. Use refresh_reviews for a bounded most-recent sample.",
        PublicReviewFeed.limitText,
        "Review pages are persisted in batches so large downloads do not need to remain in memory.",
      ]
    )
  }

  func discoverKeywordLandscape(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    keywordLimit: Int? = nil,
    competitorLimit: Int? = nil,
    reviewsPerStorefront: Int? = nil,
    includeReviews: Bool = true,
    websiteMarkdown: String? = nil
  ) async throws -> OpenASOMCPKeywordLandscapeResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try await normalizedDiscoveryStorefronts(storefronts, appStoreID: appStoreID)
    let platform = try OpenASOMCPValidation.platform(platform)
    let keywordLimit = OpenASOMCPValidation.cappedLimit(
      keywordLimit,
      default: ResponseLimits.defaultLandscapeKeywordLimit,
      maximum: ResponseLimits.maximumLandscapeKeywordLimit
    )
    let competitorLimit = OpenASOMCPValidation.cappedLimit(competitorLimit, default: 5, maximum: 10)
    let reviewsPerStorefront = OpenASOMCPValidation.cappedLimit(
      reviewsPerStorefront,
      default: 100,
      maximum: ResponseLimits.maximumReviewsPerLandscapeApp
    )
    let app = try await appSummaryResolvingCatalog(
      appStoreID: appStoreID, storefront: storefronts.first ?? "us")
    let seeds = try await seedKeywords(
      appStoreID: appStoreID,
      storefronts: storefronts,
      limit: keywordLimit * 2,
      websiteMarkdown: websiteMarkdown
    )
    let verification = try await verifyKeywordSeeds(
      seeds,
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: platform,
      limit: keywordLimit,
      persistResults: true
    )
    let competitors = try await landscapeCompetitors(
      from: verification.candidates,
      appStoreID: appStoreID,
      storefronts: storefronts,
      reviewLimitPerStorefront: reviewsPerStorefront,
      competitorLimit: competitorLimit,
      includeReviews: includeReviews
    )
    let notes = Self.landscapeNotes(
      candidates: verification.candidates, competitors: competitors, includeReviews: includeReviews)
    return OpenASOMCPKeywordLandscapeResult(
      app: app,
      generatedAt: now(),
      seedKeywords: seeds.map(\.keyword),
      verifiedKeywords: verification.candidates,
      competitors: competitors,
      notes: notes,
      errors: verification.errors
    )
  }

  func refreshCompetitorReviews(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    competitorLimit: Int? = nil,
    reviewsPerStorefront: Int? = nil
  ) async throws -> OpenASOMCPCompetitorReviewRefreshResult {
    guard let reviewService else {
      throw OpenASOError.providerUnavailable(
        "Review refresh is not configured for this MCP server.")
    }
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try await normalizedDiscoveryStorefronts(storefronts, appStoreID: appStoreID)
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let competitorLimit = OpenASOMCPValidation.cappedLimit(competitorLimit, default: 5, maximum: 10)
    let reviewLimit = OpenASOMCPValidation.cappedLimit(
      reviewsPerStorefront,
      default: ResponseLimits.defaultCompetitorReviewLimit,
      maximum: ResponseLimits.maximumCompetitorReviewLimit
    )
    let competitors = try await listCompetitors(
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: platform?.rawValue,
      limit: competitorLimit,
      evidenceLimit: 8
    )

    var fetched:
      [(
        competitor: OpenASOMCPCompetitorSummary, storefront: String,
        reviews: [AppStorefrontReviewResult], reachedLimit: Bool, error: OpenASOError?
      )] = []
    for competitor in competitors {
      guard let competitorID = Int64(competitor.appStoreID) else { continue }
      for storefront in storefronts {
        var reviews: [AppStorefrontReviewResult] = []
        do {
          _ = try await reviewService.fetchReviewPages(
            appStoreID: competitorID, storefront: storefront
          ) { page in
            reviews.append(contentsOf: page)
            return reviews.count < reviewLimit
          }
          fetched.append(
            (
              competitor, storefront, Array(reviews.prefix(reviewLimit)),
              reviews.count >= reviewLimit, nil
            ))
        } catch {
          fetched.append((competitor, storefront, [], false, OpenASOError.map(error)))
        }
      }
    }

    let fetchedResults = fetched
    return try await backgroundModelStore.write { modelContext in
      var outcomes: [OpenASOMCPReviewRefreshOutcomeDTO] = []
      for item in fetchedResults {
        guard let competitorID = Int64(item.competitor.appStoreID) else { continue }
        if let error = item.error {
          outcomes.append(
            OpenASOMCPReviewRefreshOutcomeDTO(
              appStoreID: item.competitor.appStoreID,
              storefront: item.storefront,
              fetchedReviews: 0,
              storedReviews: 0,
              reachedLimit: false,
              error: OpenASOMCPErrorDTO(error)
            ))
          continue
        }
        let storeApp =
          try Self.fetchStoreApp(appStoreID: competitorID, in: modelContext)
          ?? StoreApp(
            appStoreID: competitorID,
            bundleID: item.competitor.bundleID,
            name: item.competitor.name,
            sellerName: item.competitor.sellerName,
            iconURLString: item.competitor.iconURLString,
            defaultStorefront: item.storefront,
            defaultPlatform: platform ?? .iphone
          )
        if storeApp.modelContext == nil {
          modelContext.insert(storeApp)
        }
        let stored = try reviewService.upsert(item.reviews, storeApp: storeApp, in: modelContext)
        outcomes.append(
          OpenASOMCPReviewRefreshOutcomeDTO(
            appStoreID: item.competitor.appStoreID,
            storefront: item.storefront,
            fetchedReviews: item.reviews.count,
            storedReviews: stored,
            reachedLimit: item.reachedLimit,
            error: nil
          ))
      }
      let failures = outcomes.filter { $0.error != nil }.count
      return OpenASOMCPCompetitorReviewRefreshResult(
        competitors: competitors,
        summary: OpenASOMCPMutationSummary(
          inserted: outcomes.reduce(0) { $0 + $1.storedReviews },
          updated: 0,
          skipped: 0,
          refreshed: outcomes.reduce(0) { $0 + $1.fetchedReviews },
          failed: failures
        ),
        outcomes: outcomes,
        reviewLimitPerStorefront: reviewLimit,
        notes: [
          "Reviews were stored for follow-up analysis. Call list_reviews for each competitor appStoreID to summarize praise, complaints, feature requests, and version-specific issues.",
          "Competitors are selected from shared keyword ranking evidence, ordered by repeated appearances before rating volume.",
          "The review limit is applied per storefront. Select one storefront, such as us, for a compact recent sample.",
        ]
      )
    }
  }

  func exportCompetitorScreenshots(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    competitorLimit: Int? = nil,
    destinationDirectoryPath: String
  ) async throws -> OpenASOMCPCompetitorScreenshotExportResult {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let storefronts = try await normalizedDiscoveryStorefronts(storefronts, appStoreID: appStoreID)
    let platform = try platform.map(OpenASOMCPValidation.platform)
    let competitorLimit = OpenASOMCPValidation.cappedLimit(competitorLimit, default: 5, maximum: 10)
    let competitors = try await listCompetitors(
      appStoreID: appStoreID,
      storefronts: storefronts,
      platform: platform?.rawValue,
      limit: competitorLimit,
      evidenceLimit: 8
    )
    var exports: [OpenASOMCPScreenshotExportResult] = []
    var failures: [OpenASOMCPCompetitorScreenshotExportFailure] = []
    for competitor in competitors {
      guard let competitorID = Int64(competitor.appStoreID) else {
        failures.append(
          OpenASOMCPCompetitorScreenshotExportFailure(
            competitor: competitor,
            error: OpenASOMCPErrorDTO(
              code: "invalid_app_store_id",
              message: "Competitor appStoreID is not numeric: \(competitor.appStoreID)"
            )
          ))
        continue
      }
      do {
        exports.append(
          try await exportScreenshots(
            appStoreID: competitorID,
            storefronts: storefronts,
            platform: platform?.rawValue,
            destinationDirectoryPath: destinationDirectoryPath
          ))
      } catch {
        failures.append(
          OpenASOMCPCompetitorScreenshotExportFailure(
            competitor: competitor,
            error: OpenASOMCPErrorDTO(OpenASOError.map(error))
          ))
      }
    }
    let completed = exports.reduce(0) { $0 + $1.completed.count }
    let failed = exports.reduce(0) { $0 + $1.failed.count }
    let notes =
      completed == 0
      ? [
        "No competitor screenshots were exported. Run discover_keyword_landscape first so ranking metadata and screenshots can be stored."
      ]
      : [
        "Screenshots were exported for agent-side visual analysis. OpenASO does not perform OCR or vision captioning in-process."
      ]
    return OpenASOMCPCompetitorScreenshotExportResult(
      competitors: competitors,
      summary: OpenASOMCPMutationSummary(
        inserted: 0, updated: 0, skipped: 0, refreshed: completed, failed: failed + failures.count),
      exports: exports,
      failures: failures,
      notes: notes
    )
  }

  func getLocalizationResearchContext(
    appStoreID: Int64,
    storefronts: [String]? = nil,
    platform: String? = nil,
    competitorLimit: Int? = nil,
    includeTargetApp: Bool = true,
    refreshMissingMetadata: Bool = true,
    destinationDirectoryPath: String? = nil
  ) async throws -> OpenASOMCPLocalizationResearchContext {
    let appStoreID = try OpenASOMCPValidation.appStoreID(appStoreID)
    let requestedStorefronts = try OpenASOMCPValidation.storefronts(storefronts)
    let storefronts =
      requestedStorefronts.isEmpty ? Self.defaultLocalizationStorefronts : requestedStorefronts
    let analysisStorefronts = Self.storefrontsIncludingLocalizationBaseline(storefronts)
    let platform = try OpenASOMCPValidation.platform(platform)
    let competitorLimit = OpenASOMCPValidation.cappedLimit(
      competitorLimit,
      default: ResponseLimits.defaultLocalizationCompetitorLimit,
      maximum: ResponseLimits.maximumLocalizationCompetitorLimit
    )

    let competitors = try await listCompetitors(
      appStoreID: appStoreID,
      storefronts: analysisStorefronts,
      platform: platform.rawValue,
      limit: competitorLimit,
      evidenceLimit: ResponseLimits.overviewCompetitorEvidence
    )

    var subjects: [(role: String, appStoreID: Int64)] = []
    if includeTargetApp {
      subjects.append(("target", appStoreID))
    }
    for competitor in competitors {
      guard let competitorID = Int64(competitor.appStoreID),
        !subjects.contains(where: { $0.appStoreID == competitorID })
      else {
        continue
      }
      subjects.append(("competitor", competitorID))
    }

    var fetchErrors: [OpenASOMCPLocalizationFetchError] = []
    var summariesByAppID: [Int64: OpenASOMCPAppSummary] = [:]
    for subject in subjects {
      do {
        summariesByAppID[subject.appStoreID] = try await appSummaryResolvingCatalog(
          appStoreID: subject.appStoreID,
          storefront: Self.localizationBaselineStorefront
        )
      } catch {
        fetchErrors.append(
          OpenASOMCPLocalizationFetchError(
            appStoreID: String(subject.appStoreID),
            storefront: Self.localizationBaselineStorefront,
            error: OpenASOMCPErrorDTO(OpenASOError.map(error))
          ))
      }
    }

    if refreshMissingMetadata {
      for subject in subjects where summariesByAppID[subject.appStoreID] != nil {
        fetchErrors.append(
          contentsOf: try await refreshMissingLocalizationMetadata(
            appStoreID: subject.appStoreID,
            storefronts: analysisStorefronts
          ))
      }
    }

    var screenshotExportsByAppID: [Int64: OpenASOMCPScreenshotExportResult] = [:]
    if let destinationDirectoryPath {
      _ = try OpenASOMCPValidation.writableDirectory(destinationDirectoryPath, createIfNeeded: true)
      for subject in subjects where summariesByAppID[subject.appStoreID] != nil {
        screenshotExportsByAppID[subject.appStoreID] = try await exportScreenshots(
          appStoreID: subject.appStoreID,
          storefronts: analysisStorefronts,
          platform: platform.rawValue,
          destinationDirectoryPath: destinationDirectoryPath
        )
      }
    }

    let finalSubjects = subjects
    let finalSummariesByAppID = summariesByAppID
    let finalScreenshotExportsByAppID = screenshotExportsByAppID
    let appContexts = try await backgroundModelStore.read { modelContext in
      let languageCodesByStorefront = try Self.languageCodesByStorefront(in: modelContext)
      return try finalSubjects.compactMap { subject -> OpenASOMCPLocalizationAppContext? in
        guard
          let storeApp = try Self.fetchStoreApp(appStoreID: subject.appStoreID, in: modelContext),
          let app = finalSummariesByAppID[subject.appStoreID]
        else {
          return nil
        }
        return try Self.localizationAppContext(
          role: subject.role,
          app: app,
          storeApp: storeApp,
          storefronts: storefronts,
          baselineStorefront: Self.localizationBaselineStorefront,
          platform: platform,
          languageCodesByStorefront: languageCodesByStorefront,
          screenshotExport: finalScreenshotExportsByAppID[subject.appStoreID],
          in: modelContext
        )
      }
    }

    return OpenASOMCPLocalizationResearchContext(
      appStoreID: String(appStoreID),
      generatedAt: now(),
      baselineStorefront: Self.localizationBaselineStorefront,
      storefronts: storefronts,
      platform: platform.rawValue,
      apps: appContexts,
      notes: Self.localizationResearchNotes(
        refreshMissingMetadata: refreshMissingMetadata,
        destinationDirectoryPath: destinationDirectoryPath
      ),
      errors: fetchErrors
    )
  }

  private func requireRankingProvider() throws -> any SearchRankingProvider {
    guard let rankingProvider else {
      throw OpenASOError.providerUnavailable(
        "Ranking search is not configured for this MCP server.")
    }
    return rankingProvider
  }

  private static func upsertRankingRefreshAttempt(
    request: RankingRefreshRequest,
    appStoreID: Int64,
    attemptedAt: Date,
    in modelContext: ModelContext
  ) throws {
    let trackIdentityKey = request.identityKey
    let descriptor = FetchDescriptor<TrackedAppKeywordRefreshAttempt>(
      predicate: #Predicate { attempt in
        attempt.trackIdentityKey == trackIdentityKey
      }
    )

    if let existing = try modelContext.fetch(descriptor)
      .first(where: \.trackIdentityKey, isExactly: trackIdentityKey)
    {
      existing.appStoreID = appStoreID
      existing.lastRankingRefreshAttemptAt = max(
        existing.lastRankingRefreshAttemptAt,
        attemptedAt
      )
      return
    }

    modelContext.insert(TrackedAppKeywordRefreshAttempt(
      trackIdentityKey: trackIdentityKey,
      appStoreID: appStoreID,
      lastRankingRefreshAttemptAt: attemptedAt
    ))
  }

  private static func keywordRankingRefreshNotes(
    requestedLimit: Int?,
    appliedLimit: Int
  ) -> [String] {
    var notes = [
      "Candidates with neither a successful nor attempted refresh are selected first, then by least-recent activity using the latest successful, durable-attempt, and process-attempt times, with stable identity-key ties.",
      "Attempt recency persists across OpenASO relaunches, while in-flight reservations are shared across MCP connections for the current process; lastRefreshAt remains the time of the latest successful refresh.",
      "Separate OpenASO processes do not share in-flight reservations, so simultaneous stdio processes can make duplicate attempts even though later calls observe the durable attempt recency.",
    ]
    if let requestedLimit, requestedLimit != appliedLimit {
      notes.append(
        "The requested track limit of \(requestedLimit) was clamped to \(appliedLimit); the supported range is 1...\(ResponseLimits.maximumKeywordRefreshTrackLimit)."
      )
    } else if requestedLimit == nil {
      notes.append("Applied the default track limit of \(appliedLimit).")
    } else {
      notes.append("Applied the requested track limit of \(appliedLimit).")
    }
    return notes
  }

  static func withRankingSearchTimeout<T: Sendable>(
    operationName: String = "Ranking search",
    operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
      group.addTask {
        try await operation()
      }
      group.addTask {
        try await Task.sleep(nanoseconds: ResponseLimits.rankingSearchTimeoutNanoseconds)
        throw OpenASOError.providerUnavailable(
          "\(operationName) timed out after \(ResponseLimits.rankingSearchTimeoutSeconds) seconds. Reduce the keyword/storefront batch size and retry."
        )
      }

      guard let result = try await group.next() else {
        throw OpenASOError.providerUnavailable("\(operationName) did not return a result.")
      }
      group.cancelAll()
      return result
    }
  }
}

extension OpenASOMCPService {
  fileprivate struct KeywordSeed: Hashable, Sendable {
    let keyword: String
    var sources: Set<String>
    /// Nil means metadata/website evidence that can be checked in every requested market.
    var storefronts: Set<String>? = nil
    var appleAdsStorefronts: Set<String> = []
  }

  fileprivate struct KeywordVerificationResult: Sendable {
    let candidates: [OpenASOMCPKeywordCandidate]
    let errors: [OpenASOMCPKeywordVerificationError]
  }

  fileprivate struct KeywordMetricValue: Sendable {
    let popularityScore: Int?
    let difficultyScore: Int?
  }

  fileprivate struct LandscapeCompetitorAccumulator: Sendable {
    var app: OpenASOMCPRankedApp
    var occurrenceCount = 0
    var rankSum = 0
    var bestRank = Int.max
    var evidenceKeywords: Set<String> = []
    var totalRatingCount = 0

    mutating func add(keyword: String, app: OpenASOMCPRankedApp) {
      self.app = app
      occurrenceCount += 1
      rankSum += app.position
      bestRank = min(bestRank, app.position)
      evidenceKeywords.insert(keyword)
      totalRatingCount += app.ratingCount ?? 0
    }

    func result(reviews: [OpenASOMCPReview], screenshots: [OpenASOMCPScreenshot])
      -> OpenASOMCPLandscapeCompetitor
    {
      OpenASOMCPLandscapeCompetitor(
        id: app.appStoreID,
        app: app,
        occurrenceCount: occurrenceCount,
        bestRank: bestRank,
        averageRank: occurrenceCount == 0 ? 0 : Double(rankSum) / Double(occurrenceCount),
        totalRatingCount: totalRatingCount,
        evidenceKeywords: evidenceKeywords.sorted(),
        recentReviews: reviews,
        screenshots: screenshots
      )
    }
  }

  fileprivate func appSummaryResolvingCatalog(appStoreID: Int64, storefront: String) async throws
    -> OpenASOMCPAppSummary
  {
    if let summary = try await backgroundModelStore.read({ modelContext in
      try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext).map { storeApp in
        let trackedApp = try Self.fetchTrackedApp(appStoreID: appStoreID, in: modelContext)
        return try Self.appSummary(storeApp: storeApp, trackedApp: trackedApp, in: modelContext)
      }
    }) {
      return summary
    }

    let resolved = try await appResolver.resolve(appStoreID: appStoreID, storefrontCode: storefront)
    return try await backgroundModelStore.write { modelContext in
      let storeApp = try appCatalogService.upsertStoreApp(
        from: resolved, storefrontCode: storefront, in: modelContext)
      let trackedApp = try Self.fetchTrackedApp(appStoreID: appStoreID, in: modelContext)
      return try Self.appSummary(storeApp: storeApp, trackedApp: trackedApp, in: modelContext)
    }
  }

  fileprivate func refreshMissingLocalizationMetadata(
    appStoreID: Int64,
    storefronts: [String]
  ) async throws -> [OpenASOMCPLocalizationFetchError] {
    let missingStorefronts = try await backgroundModelStore.read { modelContext in
      try storefronts.filter { storefront in
        let key = AppStorefrontMetadata.makeIdentityKey(
          appStoreID: appStoreID, storefront: storefront)
        return try Self.fetchStorefrontMetadata(identityKey: key, in: modelContext) == nil
      }
    }

    var errors: [OpenASOMCPLocalizationFetchError] = []
    for storefront in missingStorefronts {
      do {
        let resolved = try await appResolver.resolve(
          appStoreID: appStoreID, storefrontCode: storefront)
        try await backgroundModelStore.write { modelContext in
          _ = try appCatalogService.upsertStoreApp(
            from: resolved,
            storefrontCode: storefront,
            in: modelContext
          )
        }
      } catch {
        errors.append(
          OpenASOMCPLocalizationFetchError(
            appStoreID: String(appStoreID),
            storefront: storefront,
            error: OpenASOMCPErrorDTO(OpenASOError.map(error))
          ))
      }
    }
    return errors
  }

  fileprivate func normalizedDiscoveryStorefronts(_ storefronts: [String]?, appStoreID: Int64)
    async throws -> [String]
  {
    let normalized = try OpenASOMCPValidation.storefronts(storefronts)
    if !normalized.isEmpty { return normalized }
    return ["us"]
  }

  fileprivate func seedKeywords(
    appStoreID: Int64,
    storefronts: [String],
    limit: Int,
    websiteMarkdown: String? = nil
  ) async throws -> [KeywordSeed] {
    let (text, appNameSeeds) = try await backgroundModelStore.read { modelContext in
      guard let storeApp = try Self.fetchStoreApp(appStoreID: appStoreID, in: modelContext) else {
        throw OpenASOError.appNotFound
      }
      return (
        try Self.keywordSeedText(storeApp: storeApp, storefronts: storefronts, in: modelContext),
        Self.nameBasedKeywordSeeds(name: storeApp.name, subtitle: storeApp.subtitle)
      )
    }

    let extracted = Self.extractKeywordSeeds(from: text)
    let websiteExtracted = websiteMarkdown.map(Self.extractKeywordSeeds(from:)) ?? []
    var seedsByKeyword: [String: KeywordSeed] = [:]
    for seed in appNameSeeds {
      seedsByKeyword[seed.keyword, default: KeywordSeed(keyword: seed.keyword, sources: [])].sources
        .formUnion(seed.sources)
    }
    for keyword in extracted {
      seedsByKeyword[keyword, default: KeywordSeed(keyword: keyword, sources: [])].sources.insert(
        "app_metadata")
    }
    for keyword in websiteExtracted {
      seedsByKeyword[keyword, default: KeywordSeed(keyword: keyword, sources: [])].sources.insert(
        "website_markdown")
    }
    return seedsByKeyword.values
      .sorted {
        if $0.sources.count == $1.sources.count {
          return $0.keyword < $1.keyword
        }
        return $0.sources.count > $1.sources.count
      }
      .prefix(limit)
      .map { $0 }
  }

  fileprivate func verifyKeywordSeeds(
    _ seeds: [KeywordSeed],
    appStoreID: Int64,
    storefronts: [String],
    platform: AppPlatform,
    limit: Int,
    persistResults: Bool = false,
    searchBudget: Int = ResponseLimits.keywordVerificationSearchBudget,
    metricsOverride: [String: KeywordMetricValue] = [:]
  ) async throws -> KeywordVerificationResult {
    let provider = try requireRankingProvider()
    let trackedKeys = try await trackedQueryKeys(appStoreID: appStoreID)
    var metrics: [String: KeywordMetricValue] = try await backgroundModelStore.read {
      modelContext in
      try Self.metricValuesByQueryKey(
        queryKeys: seeds.flatMap { seed in
          storefronts.map {
            TrackedAppKeyword.makeQueryKey(term: seed.keyword, storefront: $0, platform: platform)
          }
        },
        in: modelContext
      )
    }
    metrics.merge(metricsOverride) { _, fresh in fresh }
    var candidates: [OpenASOMCPKeywordCandidate] = []
    var errors: [OpenASOMCPKeywordVerificationError] = []
    var searchedCount = 0
    seedLoop: for seed in seeds {
      for storefront in storefronts {
        if let allowed = seed.storefronts, !allowed.contains(storefront) { continue }
        try Task.checkCancellation()
        guard searchedCount < searchBudget else {
          errors.append(
            OpenASOMCPKeywordVerificationError(
              keyword: seed.keyword,
              storefront: storefront,
              platform: platform.rawValue,
              error: OpenASOMCPErrorDTO(
                code: "verification_budget_exceeded",
                message:
                  "Keyword verification stopped after \(searchBudget) ranking searches to keep the MCP response inside the tool timeout. Use get_ranked_apps_for_keyword for selected terms or refresh_keyword_rankings after adding tracks."
              )
            ))
          break seedLoop
        }
        let queryKey = TrackedAppKeyword.makeQueryKey(
          term: seed.keyword, storefront: storefront, platform: platform)
        let page: SearchRankingPage
        do {
          searchedCount += 1
          page = try await Self.withRankingSearchTimeout {
            try await provider.search(
              keyword: seed.keyword,
              storefrontCode: storefront,
              platform: platform,
              limit: persistResults
                ? SearchRankingCrawl.fullKeywordRankingLimit
                : ResponseLimits.defaultRankingAppLimit
            )
          }
        } catch {
          errors.append(
            OpenASOMCPKeywordVerificationError(
              keyword: seed.keyword,
              storefront: storefront,
              platform: platform.rawValue,
              error: OpenASOMCPErrorDTO(OpenASOError.map(error))
            ))
          continue
        }
        let evidence = Self.keywordRankingEvidence(
          keyword: seed.keyword,
          storefront: storefront,
          platform: platform,
          page: page,
          targetAppStoreID: appStoreID,
          observedAt: now()
        )
        let metric = metrics[queryKey]
        let confidence = Self.keywordConfidence(
          evidence: evidence, popularityScore: metric?.popularityScore)
        let reason = Self.keywordReason(
          evidence: evidence, popularityScore: metric?.popularityScore)
        var isTracked = trackedKeys.contains(queryKey)
        if persistResults {
          let request = RankingRefreshRequest(
            identityKey: TrackedAppKeyword.makeIdentityKey(
              appStoreID: appStoreID,
              term: seed.keyword,
              storefront: storefront,
              platform: platform
            ),
            queryKey: queryKey,
            term: seed.keyword,
            storefront: storefront,
            platform: platform
          )
          let enrichmentPageResults = try await backgroundModelStore.write { modelContext in
            let observedAt = now()
            if let rankingRefreshCoordinator {
              let track = try Self.ensureTrackedKeyword(
                request: request,
                appStoreID: appStoreID,
                in: modelContext
              )
              let pageResult = RankingRefreshPageResult(
                request: RankingRefreshRequest(track: track),
                page: page,
                searchedAt: observedAt,
                observedHour: nil,
                submissionCount: 0,
                winningCount: 0,
                confidence: nil
              )
              let persistence = try rankingRefreshCoordinator.persistRankingPageTransaction(
                pageResult,
                in: modelContext,
                rebuildDerivedStats: true
              )
              return persistence.appliedSharedObservation
                ? [persistence.canonicalPageResult]
                : []
            } else {
              _ = try Self.persistRankingPage(
                page,
                request: request,
                appStoreID: appStoreID,
                observedAt: observedAt,
                appCatalogService: appCatalogService,
                in: modelContext
              )
              return []
            }
          }
          if let rankingRefreshCoordinator {
            for pageResult in enrichmentPageResults {
              rankingRefreshCoordinator.scheduleTopRankingMetadataEnrichment(for: pageResult)
            }
          }
          isTracked = true
        }
        candidates.append(
          OpenASOMCPKeywordCandidate(
            id: queryKey,
            keyword: seed.keyword,
            storefront: storefront,
            platform: platform.rawValue,
            sources: seed.sources.filter {
              $0 != "apple_ads_keyword_suggestions" || seed.appleAdsStorefronts.contains(storefront)
            }.sorted(),
            reason: reason,
            confidence: confidence,
            isTracked: isTracked,
            popularityScore: metric?.popularityScore,
            targetRank: evidence.targetRank,
            resultCount: evidence.resultCount,
            topRatedAppCount: evidence.topRatedAppCount,
            maximumRatingCount: evidence.maximumRatingCount,
            topApps: evidence.topApps,
            rankingProvenance: OpenASOMCPRankingProvenance(
              source: evidence.source,
              storefront: evidence.storefront,
              platform: evidence.platform,
              fetchedAt: evidence.observedAt,
              fallbackContext: evidence.fallbackContext
            )
          ))
      }
    }
    let sortedCandidates =
      candidates
      .sorted {
        if $0.confidence == $1.confidence {
          return ($0.maximumRatingCount ?? 0) > ($1.maximumRatingCount ?? 0)
        }
        return $0.confidence > $1.confidence
      }
      .prefix(limit)
      .map { $0 }
    return KeywordVerificationResult(candidates: sortedCandidates, errors: errors)
  }

  fileprivate func trackedQueryKeys(appStoreID: Int64) async throws -> Set<String> {
    try await backgroundModelStore.read { modelContext in
      Set(try Self.trackedKeywords(ofApp: appStoreID, in: modelContext).map(\.queryKey))
    }
  }

  fileprivate func landscapeCompetitors(
    from candidates: [OpenASOMCPKeywordCandidate],
    appStoreID: Int64,
    storefronts: [String],
    reviewLimitPerStorefront: Int,
    competitorLimit: Int,
    includeReviews: Bool
  ) async throws -> [OpenASOMCPLandscapeCompetitor] {
    var accumulators: [String: LandscapeCompetitorAccumulator] = [:]
    for candidate in candidates {
      for app in candidate.topApps where app.appStoreID != String(appStoreID) {
        var accumulator = accumulators[app.appStoreID] ?? LandscapeCompetitorAccumulator(app: app)
        accumulator.add(keyword: candidate.keyword, app: app)
        accumulators[app.appStoreID] = accumulator
      }
    }

    let selected = accumulators.values
      .sorted {
        if $0.occurrenceCount == $1.occurrenceCount {
          return $0.totalRatingCount > $1.totalRatingCount
        }
        return $0.occurrenceCount > $1.occurrenceCount
      }
      .prefix(competitorLimit)

    var results: [OpenASOMCPLandscapeCompetitor] = []
    for accumulator in selected {
      let competitorID = Int64(accumulator.app.appStoreID) ?? 0
      let reviews =
        includeReviews
        ? await fetchRecentReviewSamples(
          appStoreID: competitorID, storefronts: storefronts,
          limitPerStorefront: reviewLimitPerStorefront)
        : []
      let screenshots = try await screenshotSamples(appStoreID: competitorID)
      results.append(accumulator.result(reviews: reviews, screenshots: screenshots))
    }
    return results
  }

  fileprivate func fetchRecentReviewSamples(
    appStoreID: Int64, storefronts: [String], limitPerStorefront: Int
  ) async -> [OpenASOMCPReview] {
    guard let reviewService else { return [] }
    var reviews: [OpenASOMCPReview] = []
    for storefront in storefronts {
      var storefrontReviews: [OpenASOMCPReview] = []
      do {
        _ = try await reviewService.fetchReviewPages(appStoreID: appStoreID, storefront: storefront)
        { page in
          storefrontReviews.append(contentsOf: page.map(Self.reviewResult))
          return storefrontReviews.count < limitPerStorefront
        }
      } catch {
        continue
      }
      reviews.append(contentsOf: storefrontReviews.prefix(limitPerStorefront))
    }
    return reviews.sorted { $0.reviewedAt > $1.reviewedAt }
  }

  fileprivate func screenshotSamples(appStoreID: Int64) async throws -> [OpenASOMCPScreenshot] {
    try await backgroundModelStore.read { modelContext in
      // The first screenshot of every page before the second of any.
      try Self.storedScreenshots(appStoreID: appStoreID, in: modelContext)
        .enumerated()
        .sorted { ($0.element.value.sortOrder, $0.offset) < ($1.element.value.sortOrder, $1.offset) }
        .prefix(ResponseLimits.maximumScreenshotsPerLandscapeApp)
        .map { Self.screenshot($0.element) }
    }
  }

  fileprivate static func keywordRankingEvidence(
    keyword: String,
    storefront: String,
    platform: AppPlatform,
    page: SearchRankingPage,
    targetAppStoreID: Int64?,
    observedAt: Date
  ) -> OpenASOMCPKeywordRankingEvidence {
    let topApps = page.items
      .sorted { $0.position < $1.position }
      .prefix(ResponseLimits.defaultRankingAppLimit)
      .map(Self.rankedApp)
    let topTen = topApps.prefix(10)
    return OpenASOMCPKeywordRankingEvidence(
      keyword: keyword,
      storefront: storefront,
      platform: platform.rawValue,
      resultCount: page.resultCount,
      source: page.source.rawValue,
      observedAt: observedAt,
      fallbackContext: page.fallbackContext.map(Self.rankingFallbackContext),
      targetRank: targetAppStoreID.flatMap { id in
        page.items.first { $0.appStoreID == id }?.position
      },
      topRatedAppCount: topTen.filter {
        ($0.ratingCount ?? 0) >= ResponseLimits.bigAppRatingThreshold
      }.count,
      maximumRatingCount: topApps.compactMap(\.ratingCount).max(),
      topApps: topApps
    )
  }

  fileprivate static func rankingProvenance(
    request: RankingRefreshRequest,
    page: SearchRankingPage,
    fetchedAt: Date
  ) -> OpenASOMCPRankingProvenance {
    OpenASOMCPRankingProvenance(
      source: page.source.rawValue,
      storefront: request.storefront,
      platform: request.platform.rawValue,
      fetchedAt: fetchedAt,
      fallbackContext: page.fallbackContext.map(rankingFallbackContext)
    )
  }

  fileprivate static func rankingFallbackContext(
    _ context: SearchRankingFailureContext
  ) -> OpenASOMCPRankingFallbackContext {
    let category: String
    let transportCode: Int?
    let httpStatus: Int?
    let responseFailure: String?
    switch context.category {
    case .transport(let code):
      category = "transport"
      transportCode = code
      httpStatus = nil
      responseFailure = nil
    case .httpStatus(let status):
      category = "httpStatus"
      transportCode = nil
      httpStatus = status
      responseFailure = nil
    case .response(let failure):
      category = "response"
      transportCode = nil
      httpStatus = nil
      responseFailure = failure.rawValue
    case .provider:
      category = "provider"
      transportCode = nil
      httpStatus = nil
      responseFailure = nil
    case .other:
      category = "other"
      transportCode = nil
      httpStatus = nil
      responseFailure = nil
    }
    return OpenASOMCPRankingFallbackContext(
      provider: context.provider.rawValue,
      category: category,
      transportCode: transportCode,
      httpStatus: httpStatus,
      responseFailure: responseFailure
    )
  }

  fileprivate static func rankedApp(_ item: SearchRankingItem) -> OpenASOMCPRankedApp {
    OpenASOMCPRankedApp(
      id: String(item.appStoreID),
      appStoreID: String(item.appStoreID),
      position: item.position,
      name: item.name,
      subtitle: item.subtitle,
      sellerName: item.sellerName,
      bundleID: item.bundleID,
      iconURLString: item.iconURLString,
      primaryGenreName: item.primaryGenreName,
      ratingCount: item.ratingCount,
      averageRating: item.averageRating,
      screenshotURLs: item.screenshotURLs
    )
  }

  fileprivate static func reviewResult(_ result: AppStorefrontReviewResult) -> OpenASOMCPReview {
    OpenASOMCPReview(
      reviewKey: AppStorefrontReview.makeReviewKey(
        appStoreID: result.appStoreID,
        storefront: result.storefront,
        reviewID: result.reviewID
      ),
      appStoreID: String(result.appStoreID),
      storefront: result.storefront,
      reviewID: result.reviewID,
      reviewerName: result.reviewerName,
      title: result.title,
      content: result.content,
      rating: result.rating,
      reviewedAt: result.reviewedAt,
      version: result.version,
      source: result.source.rawValue,
      observedAt: result.observedAt,
      assumedLanguageCode: nil,
      developerResponseBody: result.developerResponseBody,
      developerResponseState: result.developerResponseState
    )
  }

  fileprivate static func keywordSeedText(
    storeApp: StoreApp, storefronts: [String], in modelContext: ModelContext
  ) throws -> String {
    let metadata = try storefrontMetadata(
      appStoreID: storeApp.appStoreID, storefronts: storefronts, in: modelContext
    ).values.sorted { $0.storefront < $1.storefront }
    let listings = try StorefrontListingStore.listings(of: metadata, in: modelContext)
    let metadataText = metadata
      .flatMap { metadata in
        [
          metadata.name,
          metadata.subtitle,
          metadata.primaryGenreName,
          listings[metadata.identityKey]?.descriptionText,
          listings[metadata.identityKey]?.releaseNotes,
        ].compactMap { $0 }
      }
      .joined(separator: " ")
    return [
      storeApp.name,
      storeApp.subtitle,
      storeApp.primaryGenreName,
      metadataText,
    ].compactMap { $0 }.joined(separator: " ")
  }

  fileprivate static func nameBasedKeywordSeeds(name: String, subtitle: String?) -> [KeywordSeed] {
    var seeds: [KeywordSeed] = []
    let cleanedName = normalizedKeyword(name.replacingOccurrences(of: "-", with: " "))
    if !cleanedName.isEmpty {
      seeds.append(KeywordSeed(keyword: cleanedName, sources: ["app_name"]))
    }
    if let subtitleKeyword = subtitle.map(normalizedKeyword), !subtitleKeyword.isEmpty {
      seeds.append(KeywordSeed(keyword: subtitleKeyword, sources: ["subtitle"]))
    }
    let tokens = keywordTokens(from: [name, subtitle].compactMap { $0 }.joined(separator: " "))
    for bigram in ngrams(tokens: tokens, size: 2).prefix(8) {
      seeds.append(KeywordSeed(keyword: bigram, sources: ["app_name"]))
    }
    return seeds
  }

  fileprivate static func extractKeywordSeeds(from text: String) -> [String] {
    let tokens = keywordTokens(from: text)
    let phrases = ngrams(tokens: tokens, size: 2) + ngrams(tokens: tokens, size: 3)
    var counts: [String: Int] = [:]
    for phrase in phrases {
      counts[phrase, default: 0] += 1
    }
    return
      counts
      .filter { isUsefulKeywordSeed($0.key, count: $0.value) }
      .sorted {
        if $0.value == $1.value { return $0.key < $1.key }
        return $0.value > $1.value
      }
      .map(\.key)
  }

  private static let keywordIntentTerms: Set<String> = [
    "block", "blocker", "blocking", "detox", "focus", "limit", "limits", "lock", "restrict",
    "restriction", "schedule", "screen", "screentime", "time", "tracker", "web", "website",
    "websites", "zeitlimit", "bildschirmzeit", "sperre", "sperren", "bloqueo", "bloquear",
    "pantalla", "tiempo",
  ]

  fileprivate static func isUsefulKeywordSeed(_ phrase: String, count: Int) -> Bool {
    let terms = phrase.split(separator: " ").map(String.init)
    guard (2...4).contains(terms.count) else { return false }
    if terms.contains(where: { keywordIntentTerms.contains($0) }) { return true }
    if phrase.contains("ai") || phrase.contains("tracker") || phrase.contains("counter") {
      return true
    }
    return count > 2
  }

  fileprivate static func keywordTokens(from text: String) -> [String] {
    let stopwords: Set<String> = [
      "the", "and", "for", "with", "your", "you", "our", "are", "this", "that", "from", "into",
      "will",
      "app", "apps", "get", "use", "using", "help", "helps", "any", "all", "new", "best", "less",
      "more",
      "have", "has", "but", "not", "can", "than", "then", "there", "their", "them", "was", "were",
      "out", "just", "simply", "whether", "need", "ace", "achieve", "build", "conquer", "master",
      "dein", "deine", "deinen", "deiner", "der", "die", "das", "und", "oder", "mit", "von", "zu",
      "para", "por", "con", "las", "los", "una", "uno", "del",
    ]
    return
      text
      .lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { $0.count > 1 && !stopwords.contains($0) && Int($0) == nil }
  }

  fileprivate static func ngrams(tokens: [String], size: Int) -> [String] {
    guard tokens.count >= size else { return [] }
    return (0...(tokens.count - size)).map { index in
      tokens[index..<(index + size)].joined(separator: " ")
    }
  }

  fileprivate static func normalizedKeyword(_ value: String) -> String {
    value
      .lowercased()
      .components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  fileprivate static func keywordConfidence(
    evidence: OpenASOMCPKeywordRankingEvidence, popularityScore: Int?
  ) -> Double {
    var score = 0.2
    if let targetRank = evidence.targetRank {
      score += max(0, 0.35 - (Double(targetRank - 1) * 0.02))
    }
    score += min(0.25, Double(evidence.topRatedAppCount) * 0.05)
    if let maximumRatingCount = evidence.maximumRatingCount,
      maximumRatingCount >= ResponseLimits.bigAppRatingThreshold
    {
      score += 0.1
    }
    if let popularityScore {
      score += min(0.25, Double(popularityScore) / 400.0)
    }
    return min(score, 1.0)
  }

  fileprivate static func keywordReason(
    evidence: OpenASOMCPKeywordRankingEvidence, popularityScore: Int?
  ) -> String {
    var parts: [String] = []
    if let targetRank = evidence.targetRank {
      parts.append("target app ranks #\(targetRank)")
    } else {
      parts.append("target app is not in the sampled ranking results")
    }
    if evidence.topRatedAppCount > 0 {
      parts.append(
        "\(evidence.topRatedAppCount) top apps have at least \(ResponseLimits.bigAppRatingThreshold) ratings"
      )
    }
    if let popularityScore {
      parts.append("Apple Ads popularity \(popularityScore)")
    }
    return parts.joined(separator: "; ")
  }

  fileprivate static func landscapeNotes(
    candidates: [OpenASOMCPKeywordCandidate],
    competitors: [OpenASOMCPLandscapeCompetitor],
    includeReviews: Bool
  ) -> [String] {
    var notes: [String] = []
    if candidates.isEmpty {
      notes.append("No verified keyword candidates were found from the available app metadata.")
    }
    if competitors.isEmpty {
      notes.append("No competitors were derived from the verified keyword result sets.")
    }
    if includeReviews && competitors.allSatisfy(\.recentReviews.isEmpty) {
      notes.append(
        "No competitor review samples were returned; review feeds may be empty, unavailable, or not configured for the selected storefronts."
      )
    }
    return notes
  }

  fileprivate static func resolvedApp(_ app: ResolvedApp) -> OpenASOMCPResolvedApp {
    OpenASOMCPResolvedApp(
      id: String(app.appStoreID),
      appStoreID: String(app.appStoreID),
      bundleID: app.bundleID,
      name: app.name,
      subtitle: app.subtitle,
      sellerName: app.sellerName,
      iconURLString: app.iconURLString,
      version: app.version,
      primaryGenreName: app.primaryGenreName,
      defaultPlatform: app.defaultPlatform.rawValue,
      sellerURLString: app.sellerURLString,
      trackViewURLString: app.trackViewURLString,
      screenshotURLs: app.screenshotURLs,
      ipadScreenshotURLs: app.ipadScreenshotURLs,
      appletvScreenshotURLs: app.appletvScreenshotURLs
    )
  }

  fileprivate static func appSummary(trackedApp: TrackedApp, in modelContext: ModelContext) throws
    -> OpenASOMCPAppSummary
  {
    try appSummary(storeApp: trackedApp.storeApp, trackedApp: trackedApp, in: modelContext)
  }

  fileprivate static func appSummary(
    storeApp: StoreApp, trackedApp: TrackedApp?, in modelContext: ModelContext
  ) throws -> OpenASOMCPAppSummary {
    let appStoreID = storeApp.appStoreID
    let keywordCount = trackedApp == nil ? 0 : try modelContext.fetchCount(
      FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.appStoreID == appStoreID }))
    var latestRating = FetchDescriptor<LatestAppRating>(
      predicate: #Predicate { $0.appStoreID == appStoreID },
      sortBy: [SortDescriptor(\.observedAt, order: .reverse)]
    )
    latestRating.fetchLimit = 1
    return OpenASOMCPAppSummary(
      id: String(storeApp.appStoreID),
      appStoreID: String(storeApp.appStoreID),
      bundleID: storeApp.bundleID,
      name: storeApp.name,
      subtitle: storeApp.subtitle,
      sellerName: storeApp.sellerName,
      iconURLString: storeApp.iconURLString,
      defaultStorefront: storeApp.defaultStorefront,
      defaultPlatform: storeApp.defaultPlatform.rawValue,
      folder: trackedApp?.folder?.name,
      isTracked: trackedApp != nil,
      isPinned: trackedApp?.isPinned ?? false,
      createdAt: trackedApp?.createdAt,
      keywordCount: keywordCount,
      reviewCount: try modelContext.fetchCount(
        FetchDescriptor(predicate: isReview(ofApp: appStoreID))),
      screenshotCount: try StorefrontListingStore.screenshotCounts(
        appStoreIDs: [appStoreID], in: modelContext)[appStoreID] ?? 0,
      latestRating: try modelContext.fetch(latestRating).first.map(ratingSummary),
      lastMetadataRefreshAt: storeApp.lastMetadataRefreshAt
    )
  }

  /// Every review key starts with its app's identifier.
  fileprivate static func isReview(ofApp appStoreID: Int64) -> Predicate<AppStorefrontReview> {
    let keys = StoredKeyRange(childrenOf: String(appStoreID))
    let (firstKey, endKey) = (keys.first, keys.end)
    return #Predicate { $0.reviewKey >= firstKey && $0.reviewKey < endKey }
  }

  fileprivate static func storefrontMetadata(
    _ metadata: AppStorefrontMetadata,
    listing: StorefrontListing?,
    descriptionLimit: Int? = nil,
    releaseNotesLimit: Int? = nil
  ) -> OpenASOMCPStorefrontMetadata {
    OpenASOMCPStorefrontMetadata(
      storefront: metadata.storefront,
      name: metadata.name,
      subtitle: metadata.subtitle,
      sellerName: metadata.sellerName,
      descriptionText: listing?.descriptionText.map { truncated($0, to: descriptionLimit) },
      releaseNotes: listing?.releaseNotes.map { truncated($0, to: releaseNotesLimit) },
      iconURLString: metadata.iconURLString,
      version: metadata.version,
      primaryGenreName: metadata.primaryGenreName,
      source: metadata.source.rawValue,
      isAvailable: metadata.isAvailable,
      lastFetchedAt: metadata.lastFetchedAt,
      screenshotCount: listing?.screenshots.count ?? 0
    )
  }

  fileprivate static func truncated(_ value: String, to limit: Int?) -> String {
    guard let limit, value.count > limit else { return value }
    return String(value.prefix(limit))
  }

  fileprivate static func ratingSummary(_ rating: LatestAppRating) -> OpenASOMCPRatingSummary {
    OpenASOMCPRatingSummary(
      storefront: rating.storefront,
      ratingCount: rating.ratingCount,
      averageRating: rating.averageRating,
      oneStarRatingCount: rating.oneStarRatingCount,
      twoStarRatingCount: rating.twoStarRatingCount,
      threeStarRatingCount: rating.threeStarRatingCount,
      fourStarRatingCount: rating.fourStarRatingCount,
      fiveStarRatingCount: rating.fiveStarRatingCount,
      observedAt: rating.observedAt,
      source: rating.source.rawValue
    )
  }

  fileprivate static func reviewSummary(appStoreID: Int64, in modelContext: ModelContext) throws
    -> OpenASOMCPReviewSummary
  {
    var descriptor = FetchDescriptor(predicate: isReview(ofApp: appStoreID))
    descriptor.propertiesToFetch = [\.storefront, \.rating, \.reviewedAt]
    let reviews = try modelContext.fetch(descriptor)
    let totalRating = reviews.reduce(0) { $0 + $1.rating }
    return OpenASOMCPReviewSummary(
      totalCount: reviews.count,
      storefronts: Array(Set(reviews.map(\.storefront))).sorted(),
      latestReviewedAt: reviews.map(\.reviewedAt).max(),
      averageRating: reviews.isEmpty ? nil : Double(totalRating) / Double(reviews.count)
    )
  }

  fileprivate static func keywordOverviewSummary(tracks: [TrackedAppKeyword])
    -> OpenASOMCPKeywordOverviewSummary
  {
    OpenASOMCPKeywordOverviewSummary(
      totalCount: tracks.count,
      storefronts: Array(Set(tracks.map(\.storefront))).sorted(),
      latestRefreshAt: tracks.compactMap(\.lastRefreshAt).max()
    )
  }

  fileprivate static func screenshotSummary(listings: [String: StorefrontListing])
    -> OpenASOMCPScreenshotSummary
  {
    let screenshots = listings.values.flatMap(\.screenshots)
    return OpenASOMCPScreenshotSummary(
      totalCount: screenshots.count,
      storefronts: listings.filter { !$0.value.screenshots.isEmpty }.keys.sorted(),
      platforms: Array(Set(screenshots.map(\.platformRaw))).sorted(),
      latestFetchedAt: screenshots.map(\.lastFetchedAt).max()
    )
  }

  fileprivate static func localizationAppContext(
    role: String,
    app: OpenASOMCPAppSummary,
    storeApp: StoreApp,
    storefronts: [String],
    baselineStorefront: String,
    platform: AppPlatform,
    languageCodesByStorefront: [String: String],
    screenshotExport: OpenASOMCPScreenshotExportResult?,
    in modelContext: ModelContext
  ) throws -> OpenASOMCPLocalizationAppContext {
    let appStoreID = storeApp.appStoreID
    let metadataByStorefront = try storefrontMetadata(
      appStoreID: appStoreID, storefronts: storefronts + [baselineStorefront], in: modelContext
    )
    let listings = try StorefrontListingStore.listings(of: Array(metadataByStorefront.values), in: modelContext)
    let pages = metadataByStorefront.mapValues { metadata in
      LocalizedPage(metadata: metadata, listing: listings[metadata.identityKey] ?? StorefrontListing())
    }
    let baselinePage = pages[baselineStorefront]
    let baselineMetadata = baselinePage?.metadata
    let baselineSnapshot = baselinePage.map(localizationMetadataSnapshot)
    let baselineScreenshots = localizationScreenshots(page: baselinePage, platform: platform)
    let exportedFiles = screenshotExport?.completed ?? []

    let contexts = storefronts.map { storefront in
      let page = pages[storefront]
      let metadata = page?.metadata
      let screenshots = localizationScreenshots(page: page, platform: platform)
      let storefrontExports = exportedFiles.filter {
        $0.metadata["storefront"] == storefront && $0.metadata["platform"] == platform.rawValue
      }
      var notes: [String] = []
      if metadata == nil {
        notes.append("No storefront metadata is stored for \(storefront).")
      }
      if baselineMetadata == nil {
        notes.append("No US baseline metadata is stored for comparison.")
      }
      if screenshots.isEmpty {
        notes.append("No \(platform.rawValue) screenshots are stored for \(storefront).")
      }
      if baselineScreenshots.isEmpty {
        notes.append("No US baseline \(platform.rawValue) screenshots are stored for comparison.")
      }

      return OpenASOMCPLocalizationStorefrontContext(
        storefront: storefront,
        languageCode: languageCodesByStorefront[storefront],
        metadata: page.map(localizationMetadataSnapshot),
        baselineMetadata: baselineSnapshot,
        comparison: localizationMetadataComparison(page: page, baseline: baselinePage),
        screenshots: screenshots,
        baselineScreenshots: baselineScreenshots,
        screenshotComparisons: localizationScreenshotComparisons(
          screenshots: screenshots,
          baselineScreenshots: baselineScreenshots,
          platform: platform
        ),
        exportedScreenshots: storefrontExports,
        notes: notes
      )
    }

    var notes: [String] = []
    if storeApp.supportedLanguageCodes.isEmpty {
      notes.append("No supported in-app language codes are stored for this app.")
    }
    if baselineMetadata == nil {
      notes.append(
        "US baseline metadata is missing; comparison fields default to false until it is fetched.")
    }

    return OpenASOMCPLocalizationAppContext(
      id: app.appStoreID,
      role: role,
      app: app,
      supportedLanguageCodes: storeApp.supportedLanguageCodes,
      supportedLanguageCodesSource: storeApp.supportedLanguageCodesSourceRaw,
      supportedLanguageCodesFetchedAt: storeApp.supportedLanguageCodesFetchedAt,
      baseline: baselineSnapshot,
      storefronts: contexts,
      screenshotExport: screenshotExport,
      notes: notes
    )
  }

  fileprivate static func localizationMetadataSnapshot(_ page: LocalizedPage)
    -> OpenASOMCPLocalizationMetadataSnapshot
  {
    let metadata = page.metadata
    return OpenASOMCPLocalizationMetadataSnapshot(
      storefront: metadata.storefront,
      name: metadata.name,
      subtitle: metadata.subtitle,
      descriptionText: page.listing.descriptionText.map {
        truncated($0, to: ResponseLimits.localizationDescriptionCharacters)
      },
      releaseNotes: page.listing.releaseNotes.map {
        truncated($0, to: ResponseLimits.localizationReleaseNotesCharacters)
      },
      primaryGenreName: metadata.primaryGenreName,
      version: metadata.version,
      source: metadata.source.rawValue,
      isAvailable: metadata.isAvailable,
      lastFetchedAt: metadata.lastFetchedAt,
      screenshotCount: page.listing.screenshots.count
    )
  }

  fileprivate static func localizationMetadataComparison(
    page: LocalizedPage?,
    baseline: LocalizedPage?
  ) -> OpenASOMCPLocalizationMetadataComparison {
    guard let page, let baseline else {
      return OpenASOMCPLocalizationMetadataComparison(
        nameDiffersFromUS: false,
        subtitleDiffersFromUS: false,
        descriptionDiffersFromUS: false
      )
    }
    return OpenASOMCPLocalizationMetadataComparison(
      nameDiffersFromUS: normalizedComparisonText(page.metadata.name)
        != normalizedComparisonText(baseline.metadata.name),
      subtitleDiffersFromUS: optionalComparisonTextDiffers(
        page.metadata.subtitle, baseline.metadata.subtitle),
      descriptionDiffersFromUS: optionalComparisonTextDiffers(
        page.listing.descriptionText, baseline.listing.descriptionText)
    )
  }

  /// A page keeps its screenshots sorted by platform, display type and position.
  fileprivate static func localizationScreenshots(
    page: LocalizedPage?,
    platform: AppPlatform
  ) -> [OpenASOMCPScreenshot] {
    guard let page else { return [] }
    return page.listing.screenshots
      .filter { $0.platformRaw == platform.rawValue }
      .map {
        screenshot(StoredScreenshot(
          appStoreID: page.metadata.appStoreID, storefront: page.metadata.storefront, value: $0))
      }
  }

  fileprivate static func localizationScreenshotComparisons(
    screenshots: [OpenASOMCPScreenshot],
    baselineScreenshots: [OpenASOMCPScreenshot],
    platform: AppPlatform
  ) -> [OpenASOMCPLocalizationScreenshotComparison] {
    let displayTypes = Set(screenshots.map(\.displayType)).union(
      baselineScreenshots.map(\.displayType)
    ).sorted()
    return displayTypes.map { displayType in
      let storefrontURLs =
        screenshots
        .filter { $0.displayType == displayType }
        .sorted { $0.sortOrder < $1.sortOrder }
        .map(\.urlString)
      let baselineURLs =
        baselineScreenshots
        .filter { $0.displayType == displayType }
        .sorted { $0.sortOrder < $1.sortOrder }
        .map(\.urlString)
      let storefrontURLSet = Set(storefrontURLs)
      let baselineURLSet = Set(baselineURLs)
      let added = storefrontURLSet.subtracting(baselineURLSet)
      let removed = baselineURLSet.subtracting(storefrontURLSet)
      return OpenASOMCPLocalizationScreenshotComparison(
        platform: platform.rawValue,
        displayType: displayType,
        screenshotURLsDifferFromUS: storefrontURLSet != baselineURLSet,
        screenshotURLAddedCount: added.count,
        screenshotURLRemovedCount: removed.count,
        screenshotURLSharedCount: storefrontURLSet.intersection(baselineURLSet).count,
        hasStorefrontScreenshots: !storefrontURLs.isEmpty,
        hasBaselineScreenshots: !baselineURLs.isEmpty,
        storefrontScreenshotURLs: storefrontURLs,
        baselineScreenshotURLs: baselineURLs
      )
    }
  }

  fileprivate static func languageCodesByStorefront(in modelContext: ModelContext) throws
    -> [String: String]
  {
    let stored = try modelContext.fetch(FetchDescriptor<Storefront>())
    var values = Dictionary(uniqueKeysWithValues: stored.map { ($0.code, $0.languageCode) })
    for (storefront, languageCode) in fallbackLocalizationLanguageCodes
    where values[storefront] == nil {
      values[storefront] = languageCode
    }
    return values
  }

  fileprivate static var fallbackLocalizationLanguageCodes: [String: String] {
    [
      "us": "en-US", "jp": "ja-JP", "cn": "zh-Hans", "gb": "en-GB", "de": "de-DE",
      "fr": "fr-FR", "ca": "en-CA", "au": "en-AU", "kr": "ko-KR", "br": "pt-BR",
      "mx": "es-MX", "es": "es-ES", "it": "it-IT", "nl": "nl-NL", "se": "sv-SE",
      "ch": "de-CH", "tr": "tr-TR", "in": "en-IN", "id": "id-ID", "sa": "ar-SA",
    ]
  }

  fileprivate static func storefrontsIncludingLocalizationBaseline(_ storefronts: [String])
    -> [String]
  {
    Array(Set(storefronts + [localizationBaselineStorefront])).sorted()
  }

  fileprivate static func localizationResearchNotes(
    refreshMissingMetadata: Bool,
    destinationDirectoryPath: String?
  ) -> [String] {
    var notes = [
      "OpenASO returns deterministic metadata and screenshot URL comparisons only; the agent should perform OCR, visual interpretation, and final localization recommendations.",
      "Supported language codes indicate in-app language availability and should not be treated as proof of localized App Store metadata.",
    ]
    if refreshMissingMetadata {
      notes.append(
        "Missing storefront metadata was refreshed where public App Store lookup data was available."
      )
    } else {
      notes.append(
        "Missing storefront metadata was not refreshed because refresh_missing_metadata was false.")
    }
    if destinationDirectoryPath == nil {
      notes.append(
        "No screenshot destination was provided, so screenshot file paths were not exported.")
    }
    return notes
  }

  fileprivate static func normalizedComparisonText(_ value: String?) -> String {
    value?
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ") ?? ""
  }

  fileprivate static func optionalComparisonTextDiffers(_ value: String?, _ baseline: String?)
    -> Bool
  {
    let normalizedValue = normalizedComparisonText(value)
    let normalizedBaseline = normalizedComparisonText(baseline)
    guard !normalizedValue.isEmpty || !normalizedBaseline.isEmpty else { return false }
    return normalizedValue != normalizedBaseline
  }

  fileprivate static func review(_ review: AppStorefrontReview) -> OpenASOMCPReview {
    OpenASOMCPReview(
      reviewKey: review.reviewKey,
      appStoreID: String(review.appStoreID),
      storefront: review.storefront,
      reviewID: review.reviewID,
      reviewerName: review.reviewerName,
      title: review.title,
      content: review.content,
      rating: review.rating,
      reviewedAt: review.reviewedAt,
      version: review.version,
      source: review.source.rawValue,
      observedAt: review.observedAt,
      assumedLanguageCode: review.assumedLanguageCode,
      developerResponseBody: review.developerResponseBody,
      developerResponseState: review.developerResponseState
    )
  }

  fileprivate static func storedRankedApp(
    _ result: TrackedKeywordRankedResult
  ) -> OpenASOMCPStoredRankedApp {
    OpenASOMCPStoredRankedApp(
      id: [result.snapshotKey, String(result.appStoreID)].joined(separator: "::"),
      position: result.position,
      appStoreID: String(result.appStoreID),
      bundleID: result.bundleID,
      name: result.name,
      subtitle: result.subtitle,
      sellerName: result.sellerName
    )
  }

  fileprivate static func storedRankedApp(
    _ app: RankedApp,
    observationKey: String
  ) -> OpenASOMCPStoredRankedApp {
    OpenASOMCPStoredRankedApp(
      id: RankingFact.makeItemKey(observationKey: observationKey, appStoreID: app.appStoreID),
      position: app.position,
      appStoreID: String(app.appStoreID),
      bundleID: app.bundleID,
      name: app.name,
      subtitle: app.subtitle,
      sellerName: app.sellerName
    )
  }

  fileprivate static func trackedRankingSnapshot(
    _ snapshot: TrackedKeywordDailyRanking,
    track: TrackedAppKeyword,
    rankedApps: [OpenASOMCPStoredRankedApp],
    rankedAppsAvailableCount: Int
  ) -> OpenASOMCPTrackedRankingSnapshot {
    return OpenASOMCPTrackedRankingSnapshot(
      id: snapshot.snapshotKey,
      snapshotKey: snapshot.snapshotKey,
      trackIdentityKey: snapshot.trackIdentityKey,
      appStoreID: String(track.appStoreID),
      keyword: track.term,
      queryKey: track.queryKey,
      storefront: track.storefront,
      platform: track.platformRaw,
      rank: snapshot.validRank,
      searchedAt: snapshot.searchedAt,
      source: snapshot.sourceRaw,
      resultCount: snapshot.resultCount,
      errorMessage: snapshot.errorMessage,
      rankedAppsAvailableCount: rankedAppsAvailableCount,
      rankedAppsTruncated: rankedAppsAvailableCount > rankedApps.count,
      rankedApps: rankedApps
    )
  }

  fileprivate static func rankingCrawlSnapshot(
    _ crawl: RankingCrawlRecord,
    rankedApps: [OpenASOMCPStoredRankedApp],
    rankedAppsAvailableCount: Int
  ) -> OpenASOMCPRankingCrawlSnapshot {
    return OpenASOMCPRankingCrawlSnapshot(
      id: crawl.observationKey,
      observationKey: crawl.observationKey,
      queryKey: crawl.queryKey,
      keyword: crawl.keyword,
      storefront: crawl.storefront,
      platform: crawl.platformRaw,
      observedAt: crawl.observedAt,
      observedHour: crawl.observedHour,
      source: crawl.sourceRaw,
      resultCount: crawl.resultCount,
      submissionCount: crawl.submissionCount,
      winningCount: crawl.winningCount,
      confidence: crawl.confidenceRaw,
      rankedAppsAvailableCount: rankedAppsAvailableCount,
      rankedAppsTruncated: rankedAppsAvailableCount > rankedApps.count,
      rankedApps: rankedApps
    )
  }

  fileprivate static func ratingSnapshot(_ rating: RatingHistoryRecord) -> OpenASOMCPRatingSnapshot {
    OpenASOMCPRatingSnapshot(
      id: rating.identityKey,
      identityKey: rating.identityKey,
      appStoreID: String(rating.appStoreID),
      storefront: rating.storefront,
      ratingDate: rating.ratingDate,
      ratingCount: rating.ratingCount,
      averageRating: rating.averageRating,
      oneStarRatingCount: rating.oneStarRatingCount,
      twoStarRatingCount: rating.twoStarRatingCount,
      threeStarRatingCount: rating.threeStarRatingCount,
      fourStarRatingCount: rating.fourStarRatingCount,
      fiveStarRatingCount: rating.fiveStarRatingCount,
      observedAt: rating.observedAt,
      submissionCount: rating.submissionCount,
      winningCount: rating.winningCount,
      confidence: rating.confidenceRaw,
      source: rating.sourceRaw
    )
  }

  fileprivate static func keywordSummaries(
    for tracks: [TrackedAppKeyword], in modelContext: ModelContext
  ) throws -> [OpenASOMCPKeywordSummary] {
    let metrics = try metricsByQueryKey(
      queryKeys: tracks.map(\.queryKey), in: modelContext
    )
    let refreshStatuses = try TrackedKeywordRefreshStatusStore.snapshots(
      for: tracks.map(\.identityKey), in: modelContext
    )
    return try tracks.map { track in
      keywordSummary(
        track: track,
        recentRankings: try recentRankings(trackIdentityKey: track.identityKey, in: modelContext),
        metrics: metrics[track.queryKey],
        refreshStatus: refreshStatuses[track.identityKey]
      )
    }
  }

  /// The two newest saved daily rankings, without reading the whole history.
  fileprivate static func recentRankings(
    trackIdentityKey: String, in modelContext: ModelContext
  ) throws -> [TrackedKeywordDailyRanking] {
    let keys = StoredKeyRange(childrenOf: trackIdentityKey)
    let (firstKey, endKey) = (keys.first, keys.end)
    var descriptor = FetchDescriptor<TrackedKeywordDailyRanking>(
      predicate: #Predicate {
        $0.snapshotKey >= firstKey && $0.snapshotKey < endKey && $0.trackIdentityKey == trackIdentityKey
      },
      sortBy: [SortDescriptor(\.searchedAt, order: .reverse)]
    )
    descriptor.fetchLimit = 2
    return try modelContext.fetch(descriptor)
  }

  /// `recentRankings` are newest first.
  fileprivate static func keywordSummary(
    track: TrackedAppKeyword,
    recentRankings: [TrackedKeywordDailyRanking],
    metrics: KeywordDailyMetric?,
    refreshStatus: KeywordRefreshStatusSnapshot? = nil
  )
    -> OpenASOMCPKeywordSummary
  {
    let latest = recentRankings.first
    let previous = recentRankings.dropFirst().first
    let change = RankChange.over([previous, latest].compactMap { check in
      check.map { CheckedRank(rank: $0.validRank, source: $0.source) }
    })

    let resolvedStatus = TrackedKeywordRefreshStatusStore.snapshot(
      for: track,
      persisted: refreshStatus
    )
    return OpenASOMCPKeywordSummary(
      id: track.identityKey,
      trackIdentityKey: track.identityKey,
      appStoreID: String(track.appStoreID),
      keyword: track.term,
      queryKey: track.queryKey,
      storefront: track.storefront,
      platform: track.platform.rawValue,
      latestRank: latest?.validRank,
      previousRank: previous?.validRank,
      rankDelta: change?.places,
      resultCount: latest?.resultCount ?? track.rankingAppCount,
      popularityScore: resolvedStatus.popularityMessage?.hasPrefix("Popularity unavailable.") == true
        ? nil
        : metrics?.popularityScore,
      difficultyScore: metrics?.difficultyScore,
      notes: track.notes,
      rankingStatusMessage: resolvedStatus.rankingMessage,
      popularityStatusMessage: resolvedStatus.popularityMessage,
      statusMessage: resolvedStatus.preferredMessage,
      lastRefreshAt: track.lastRefreshAt,
      latestRankingSource: latest.map { $0.source.origin(ofRank: $0.rank).rawValue },
      latestRankingObservedAt: latest?.searchedAt,
      createdAt: track.createdAt
    )
  }

  fileprivate static func keywordScore(
    _ keyword: OpenASOMCPKeywordSummary, context: KeywordAppContext
  ) -> OpenASOMCPKeywordScore {
    let words = KeywordTargetingText.tokens(keyword.keyword)
    let evidence = context.relevance(keyword.keyword)
    let filler = KeywordTargetingText.filler(context.locale)
    let genericRatio = words.isEmpty ? 1 : Double(words.filter { filler.contains($0) }.count) / Double(words.count)
    let nativeRank = keyword.latestRankingSource == RankingSource.appStoreWeb.rawValue ? keyword.latestRank : nil
    let hasDemand = (keyword.popularityScore ?? 0) > 5
    let noiseScore = words.isEmpty || genericRatio >= 0.6 ? 0.9 : (evidence.score == 0 ? 0.4 : 0.0)
    let priority: String
    if evidence.isOwnBrand { priority = "brand" }
    else if noiseScore >= 0.65 { priority = "noisy" }
    else if let rank = nativeRank, rank <= 3 { priority = "defend" }
    else if evidence.score >= 0.35 && (hasDemand || (nativeRank.map { $0 <= 10 } ?? false)) { priority = "attack" }
    else if words.count >= 3 && evidence.score >= 0.35 { priority = "long_tail" }
    else { priority = "experimental" }
    var rationale = ["Relevance is derived from this app's metadata; semantic intent still needs review."]
    if evidence.isOwnBrand { rationale.append("Matches this app's own brand.") }
    if !evidence.matchedTerms.isEmpty { rationale.append("Metadata matches: " + evidence.matchedTerms.joined(separator: ", ")) }
    if let popularity = keyword.popularityScore { rationale.append("Market popularity \(popularity)") }
    if keyword.latestRank != nil && nativeRank == nil {
      rationale.append("Observed rank is not verified native App Store evidence.")
    }
    if let nativeRank { rationale.append("Native rank \(nativeRank)") }
    return OpenASOMCPKeywordScore(
      keyword: keyword.keyword, storefront: keyword.storefront, platform: keyword.platform,
      latestRank: keyword.latestRank, popularityScore: keyword.popularityScore, resultCount: keyword.resultCount,
      priority: priority, intent: evidence.isOwnBrand ? "brand" : (evidence.score > 0 ? "metadata_match" : "needs_relevance_review"),
      noiseScore: noiseScore, relevanceScore: evidence.score, rationale: rationale
    )
  }

  /// Ordered by storefront, platform and position on the page.
  fileprivate static func storedScreenshots(
    appStoreID: Int64,
    storefronts: Set<String> = [],
    platform: AppPlatform? = nil,
    in modelContext: ModelContext
  ) throws -> [StoredScreenshot] {
    try StorefrontListingStore.listings(appStoreID: appStoreID, in: modelContext)
      .filter { storefronts.isEmpty || storefronts.contains($0.key) }
      .sorted { $0.key < $1.key }
      .flatMap { storefront, listing in
        listing.screenshots
          .filter { platform == nil || $0.platformRaw == platform?.rawValue }
          .sorted {
            ($0.platformRaw, $0.sortOrder, $0.displayTypeRaw, $0.urlString)
              < ($1.platformRaw, $1.sortOrder, $1.displayTypeRaw, $1.urlString)
          }
          .map { StoredScreenshot(appStoreID: appStoreID, storefront: storefront, value: $0) }
      }
  }

  fileprivate static func screenshot(_ screenshot: StoredScreenshot) -> OpenASOMCPScreenshot {
    OpenASOMCPScreenshot(
      id: screenshot.id,
      appStoreID: String(screenshot.appStoreID),
      storefront: screenshot.storefront,
      platform: screenshot.value.platformRaw,
      displayType: screenshot.value.displayTypeRaw,
      sortOrder: screenshot.value.sortOrder,
      urlString: screenshot.value.urlString,
      width: screenshot.value.width,
      height: screenshot.value.height,
      source: screenshot.value.source.rawValue,
      lastFetchedAt: screenshot.value.lastFetchedAt
    )
  }

  fileprivate static func screenshotDownloadJob(_ screenshot: StoredScreenshot, appName: String)
    -> ScreenshotDownloadJob
  {
    let (value, sortOrder) = (screenshot.value, String(screenshot.value.sortOrder))
    return ScreenshotDownloadJob(
      id: screenshot.id,
      urlString: value.urlString,
      relativeDirectoryComponents: [
        "OpenASO Screenshots",
        "\(appName) (\(screenshot.appStoreID))",
        screenshot.storefront,
        value.platformRaw,
      ],
      filenameStem: "\(value.displayTypeRaw)-\(sortOrder)",
      metadata: [
        "appStoreID": String(screenshot.appStoreID),
        "storefront": screenshot.storefront,
        "platform": value.platformRaw,
        "displayType": value.displayTypeRaw,
        "sortOrder": sortOrder,
      ],
      fallbackExtension: "jpg"
    )
  }

  fileprivate static func exportedScreenshot(_ download: DownloadedScreenshot)
    -> OpenASOMCPScreenshotExportedFile
  {
    OpenASOMCPScreenshotExportedFile(
      screenshotID: download.jobID,
      urlString: download.urlString,
      relativePath: download.relativePath,
      filePath: download.fileURL.path,
      byteCount: download.byteCount,
      metadata: download.metadata
    )
  }

  fileprivate static func failedScreenshotExport(_ failure: FailedScreenshotDownload)
    -> OpenASOMCPScreenshotExportFailure
  {
    OpenASOMCPScreenshotExportFailure(
      screenshotID: failure.jobID,
      urlString: failure.urlString,
      relativePath: failure.relativePath,
      errorDescription: failure.errorDescription,
      metadata: failure.metadata
    )
  }

  fileprivate static func markdownNewURL(for sourceURL: URL) throws -> URL {
    guard let url = URL(string: "https://markdown.new/\(sourceURL.absoluteString)") else {
      throw OpenASOError.providerUnavailable("Unable to construct markdown.new URL.")
    }
    return url
  }

  fileprivate static func appStoreID(fromPossibleURL value: String) -> Int64? {
    guard let url = URL(string: value) else { return nil }
    let path = url.path
    if let range = path.range(of: #"id(\d+)"#, options: .regularExpression) {
      return Int64(path[range].dropFirst(2))
    }
    return nil
  }

  fileprivate static func websiteCandidates(from resolvedApp: ResolvedApp) -> [String] {
    deduplicatedWebsiteCandidates(
      [
        resolvedApp.sellerURLString
      ].compactMap { value in
        guard let value, let url = try? OpenASOMCPValidation.webURL(value) else { return nil }
        guard !Self.isAppStoreURL(url) else { return nil }
        return url.absoluteString
      })
  }

  fileprivate static func appStorePageURL(from resolvedApp: ResolvedApp, storefront: String) -> URL
  {
    if let trackViewURLString = resolvedApp.trackViewURLString,
      let trackViewURL = URL(string: trackViewURLString),
      Self.isAppStoreURL(trackViewURL)
    {
      return trackViewURL
    }
    return URL(string: "https://apps.apple.com/\(storefront)/app/id\(resolvedApp.appStoreID)")!
  }

  fileprivate static func websiteCandidates(fromAppStoreHTML html: String) -> [String] {
    let normalizedHTML = htmlDecoded(html.replacingOccurrences(of: #"\/"#, with: "/"))
    let patterns = [
      #"https?://[^\s"'<>\\]+"#,
      #"href\s*=\s*["']([^"']+)["']"#,
    ]
    var candidates: [String] = []
    for pattern in patterns {
      guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
      else { continue }
      let range = NSRange(normalizedHTML.startIndex..<normalizedHTML.endIndex, in: normalizedHTML)
      for match in regex.matches(in: normalizedHTML, range: range) {
        let captureIndex = match.numberOfRanges > 1 ? 1 : 0
        guard let captureRange = Range(match.range(at: captureIndex), in: normalizedHTML) else {
          continue
        }
        let value = String(normalizedHTML[captureRange])
        guard let url = try? OpenASOMCPValidation.webURL(value) else { continue }
        guard !Self.isAppStoreURL(url), !Self.isAppleAssetURL(url) else { continue }
        let contextStart = normalizedHTML.index(
          captureRange.lowerBound,
          offsetBy: -min(
            120,
            normalizedHTML.distance(from: normalizedHTML.startIndex, to: captureRange.lowerBound))
        )
        let contextEnd = normalizedHTML.index(
          captureRange.upperBound,
          offsetBy: min(
            120, normalizedHTML.distance(from: captureRange.upperBound, to: normalizedHTML.endIndex)
          )
        )
        let context = String(normalizedHTML[contextStart..<contextEnd]).lowercased()
        guard
          Self.looksLikeDeveloperWebsiteContext(context) || Self.looksLikeDeveloperWebsiteURL(url)
        else { continue }
        candidates.append(url.absoluteString)
      }
    }
    return deduplicatedWebsiteCandidates(candidates)
  }

  fileprivate static func deduplicatedWebsiteCandidates(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return values.compactMap { value in
      guard let url = try? OpenASOMCPValidation.webURL(value), !Self.isAppStoreURL(url),
        !Self.isAppleAssetURL(url)
      else {
        return nil
      }
      let string = url.absoluteString
      return seen.insert(string).inserted ? string : nil
    }
  }

  fileprivate static func looksLikeDeveloperWebsiteContext(_ value: String) -> Bool {
    [
      "privacy",
      "support",
      "developer website",
      "developer",
      "seller",
      "website",
      "marketing",
    ].contains { value.contains($0) }
  }

  fileprivate static func looksLikeDeveloperWebsiteURL(_ url: URL) -> Bool {
    let string = url.absoluteString.lowercased()
    return string.contains("privacy") || string.contains("support")
  }

  fileprivate static func htmlDecoded(_ value: String) -> String {
    value
      .replacingOccurrences(of: "&amp;", with: "&")
      .replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
      .replacingOccurrences(of: "&lt;", with: "<")
      .replacingOccurrences(of: "&gt;", with: ">")
  }

  fileprivate static func isAppStoreURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else { return false }
    return host == "apps.apple.com" || host.hasSuffix(".apps.apple.com")
  }

  fileprivate static func isAppleAssetURL(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else { return false }
    return host == "is1-ssl.mzstatic.com"
      || host == "is2-ssl.mzstatic.com"
      || host == "is3-ssl.mzstatic.com"
      || host == "is4-ssl.mzstatic.com"
      || host == "is5-ssl.mzstatic.com"
      || host.hasSuffix(".mzstatic.com")
      || host == "itunes.apple.com"
  }

  fileprivate static func fetchStoreApp(appStoreID: Int64, in modelContext: ModelContext) throws
    -> StoreApp?
  {
    var descriptor = FetchDescriptor<StoreApp>(
      predicate: #Predicate { storeApp in
        storeApp.appStoreID == appStoreID
      }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first
  }

  fileprivate static func fetchStorefrontMetadata(
    identityKey: String, in modelContext: ModelContext
  ) throws -> AppStorefrontMetadata? {
    let targetIdentityKey = identityKey
    var descriptor = FetchDescriptor<AppStorefrontMetadata>(
      predicate: #Predicate { metadata in
        metadata.identityKey == targetIdentityKey
      }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first
  }

  /// By storefront. No storefronts means all of them.
  fileprivate static func storefrontMetadata(
    appStoreID: Int64, storefronts: [String], in modelContext: ModelContext
  ) throws -> [String: AppStorefrontMetadata] {
    let includesEveryStorefront = storefronts.isEmpty
    let metadata = try modelContext.fetch(FetchDescriptor<AppStorefrontMetadata>(
      predicate: #Predicate {
        $0.appStoreID == appStoreID
          && (includesEveryStorefront || storefronts.contains($0.storefront))
      }
    ))
    return Dictionary(uniqueKeysWithValues: metadata.map { ($0.storefront, $0) })
  }

  fileprivate static func fetchTrackedApp(appStoreID: Int64, in modelContext: ModelContext) throws
    -> TrackedApp?
  {
    var descriptor = FetchDescriptor<TrackedApp>(
      predicate: #Predicate { trackedApp in
        trackedApp.appStoreID == appStoreID
      }
    )
    descriptor.fetchLimit = 1
    return try modelContext.fetch(descriptor).first
  }

  /// Also finds a keyword that is stored with other bytes for the same accents.
  fileprivate static func fetchTrackedKeyword(identityKey: String, in modelContext: ModelContext)
    throws -> TrackedAppKeyword?
  {
    let identityKeys = ExactText.spellings(of: [identityKey])
    let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
      predicate: #Predicate { identityKeys.contains($0.identityKey) }
    ))
    return tracks.first { ExactText($0.identityKey) == ExactText(identityKey) } ?? tracks.first
  }

  /// `TrackedApp.keywordTracks` can miss rows from older versions.
  fileprivate static func trackedKeywords(
    ofApp appStoreID: Int64, in modelContext: ModelContext
  ) throws -> [TrackedAppKeyword] {
    try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
      predicate: #Predicate { $0.appStoreID == appStoreID }
    ))
  }

  /// In the order of the given keys. Keys without a keyword are left out.
  fileprivate static func trackedKeywords(
    identityKeys: [String], in modelContext: ModelContext
  ) throws -> [TrackedAppKeyword] {
    let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>(
      predicate: #Predicate { identityKeys.contains($0.identityKey) }
    ))
    let tracksByKey = Dictionary(uniqueKeysWithValues: tracks.map { (ExactText($0.identityKey), $0) })
    return identityKeys.compactMap { tracksByKey[$0] }
  }

  @discardableResult
  fileprivate static func ensureTrackedKeyword(
    request: RankingRefreshRequest,
    appStoreID: Int64,
    in modelContext: ModelContext
  ) throws -> TrackedAppKeyword {
    if let existing = try fetchTrackedKeyword(identityKey: request.identityKey, in: modelContext) {
      return existing
    }
    guard let trackedApp = try fetchTrackedApp(appStoreID: appStoreID, in: modelContext) else {
      throw OpenASOError.appNotFound
    }
    let query = try KeywordQuery.fetchOrInsert(
      term: request.term,
      storefront: request.storefront,
      platform: request.platform,
      in: modelContext
    )
    let track = TrackedAppKeyword(
      term: request.term,
      storefront: request.storefront,
      platform: request.platform,
      trackedApp: trackedApp,
      query: query
    )
    trackedApp.keywordTracks.append(track)
    modelContext.insert(track)
    return track
  }

  @discardableResult
  fileprivate static func persistRankingPage(
    _ page: SearchRankingPage,
    request: RankingRefreshRequest,
    appStoreID: Int64,
    observedAt: Date,
    appCatalogService: AppCatalogService,
    in modelContext: ModelContext
  ) throws -> TrackedAppKeyword {
    guard let trackedApp = try fetchTrackedApp(appStoreID: appStoreID, in: modelContext) else {
      throw OpenASOError.appNotFound
    }
    let track = try ensureTrackedKeyword(
      request: request, appStoreID: trackedApp.appStoreID, in: modelContext)
    let query = track.query

    var catalogCache = try appCatalogService.makeSearchRankingPageCache(
      items: page.items,
      storefrontCode: track.storefront,
      in: modelContext
    )
    for item in page.items {
      _ = try appCatalogService.upsertStoreApp(
        from: item,
        storefrontCode: track.storefront,
        rankingSource: page.source,
        fetchedAt: observedAt,
        requestedPlatform: track.platform,
        in: modelContext,
        cache: &catalogCache
      )
    }

    let source = page.source
    let snapshotKey = TrackedKeywordDailyRanking.makeSnapshotKey(
      trackIdentityKey: track.identityKey,
      searchedAt: observedAt,
      source: source
    )
    let snapshotDescriptor = FetchDescriptor<TrackedKeywordDailyRanking>(
      predicate: #Predicate { snapshot in
        snapshot.snapshotKey == snapshotKey
      }
    )
    let snapshot =
      try modelContext.fetch(snapshotDescriptor).first(where: \.snapshotKey, isExactly: snapshotKey)
      ?? TrackedKeywordDailyRanking(
        rank: RankingMatcher.rank(for: trackedApp, in: page.items),
        searchedAt: observedAt,
        source: source,
        resultCount: page.resultCount,
        keywordTrack: track
      )
    if snapshot.modelContext == nil {
      modelContext.insert(snapshot)
      track.snapshots.append(snapshot)
    }
    snapshot.rank = RankingMatcher.rank(for: trackedApp, in: page.items)
    snapshot.source = source
    snapshot.searchedAt = observedAt
    snapshot.resultCount = page.resultCount
    snapshot.errorMessage = nil

    let observationKey = RankingCrawlRecord.makeObservationKey(
      queryKey: track.queryKey,
      observedAt: observedAt,
      source: source
    )
    let observationDescriptor = FetchDescriptor<RankingCrawlRecord>(
      predicate: #Predicate { crawl in
        crawl.observationKey == observationKey
      }
    )
    let observation =
      try modelContext.fetch(observationDescriptor).first(where: \.observationKey, isExactly: observationKey)
      ?? RankingCrawlRecord(
        keyword: track.term,
        storefront: track.storefront,
        platform: track.platform,
        observedAt: observedAt,
        source: source,
        resultCount: page.resultCount,
        query: query
      )
    if observation.modelContext == nil {
      modelContext.insert(observation)
    }
    observation.source = source
    observation.resultCount = page.resultCount

    try RankingResultStore.replaceList(
      of: observation,
      with: page.items.map(RankedApp.init),
      in: modelContext
    )

    let linkDescriptor = FetchDescriptor<TrackedRankingCrawlLink>(
      predicate: #Predicate { link in
        link.snapshotKey == snapshotKey
      }
    )
    if let link = try modelContext.fetch(linkDescriptor).first(where: \.snapshotKey, isExactly: snapshotKey) {
      link.crawl = observation
    } else {
      modelContext.insert(TrackedRankingCrawlLink(snapshotKey: snapshotKey, crawl: observation))
    }

    try TrackedKeywordRefreshStatusStore.set(
      nil,
      domain: .ranking,
      for: track,
      updatedAt: observedAt,
      in: modelContext
    )
    track.lastRefreshAt = observedAt
    track.rankingAppCount = page.resultCount
    return track
  }

  fileprivate static func metricsByQueryKey(
    queryKeys: [String],
    in modelContext: ModelContext
  ) throws -> [String: KeywordDailyMetric] {
    try KeywordDailyMetric.byQueryKey(queryKeys, in: modelContext)
  }

  fileprivate static func metricValuesByQueryKey(
    queryKeys: [String],
    in modelContext: ModelContext
  ) throws -> [String: KeywordMetricValue] {
    try metricsByQueryKey(queryKeys: queryKeys, in: modelContext).mapValues {
      KeywordMetricValue(
        popularityScore: $0.popularityScore,
        difficultyScore: $0.difficultyScore
      )
    }
  }

  fileprivate static func deriveCompetitors(
    appStoreID: Int64,
    storefronts: [String],
    platform: AppPlatform?,
    lookbackDays: Int,
    asOf: Date,
    limit: Int,
    evidenceLimit: Int,
    in modelContext: ModelContext
  ) throws -> [OpenASOMCPCompetitorSummary] {
    let storefrontSet = Set(storefronts)
    let searches = Set(try trackedKeywords(ofApp: appStoreID, in: modelContext).map(CompetitorSearch.init)).filter { search in
      if !storefrontSet.isEmpty && !storefrontSet.contains(search.storefront) { return false }
      if let platform, search.platform != platform { return false }
      return true
    }
    guard !searches.isEmpty else { return [] }

    let cutoff = asOf.addingTimeInterval(-Double(max(1, lookbackDays)) * 86_400)
    let chunks = try RankingResultStore.chunks(
      queryKeys: searches.map(\.queryKey.value),
      since: cutoff,
      in: modelContext
    )
    let chunksByQueryKey = Dictionary(grouping: chunks) { ExactText($0.queryKey) }
    let evidence = try Array(searches).concurrentMap(batchSize: 4) { search in
      try CompetitorRanks.inTopTen(
        of: chunksByQueryKey[search.queryKey] ?? [],
        since: cutoff,
        excluding: appStoreID
      ).map { (search, $0) }
    }

    var evidenceByApp: [Int64: CompetitorAccumulator] = [:]
    for (search, ranks) in evidence.joined() {
      evidenceByApp[ranks.app.appStoreID, default: CompetitorAccumulator(app: ranks.app)]
        .add(ranks, search: search)
    }

    let competitors = evidenceByApp.values
      .sorted {
        if $0.evidence.count == $1.evidence.count {
          if $0.occurrenceCount == $1.occurrenceCount {
            return $0.averageRank < $1.averageRank
          }
          return $0.occurrenceCount > $1.occurrenceCount
        }
        return $0.evidence.count > $1.evidence.count
      }
      .prefix(limit)
    let storeApps = try storeAppsByID(appStoreIDs: competitors.map(\.app.appStoreID), in: modelContext)
    return competitors.map { accumulator in
      accumulator.summary(
        storeApp: storeApps[accumulator.app.appStoreID],
        evidenceLimit: evidenceLimit
      )
    }
  }

  fileprivate static func storeAppsByID(appStoreIDs: [Int64], in modelContext: ModelContext) throws
    -> [Int64: StoreApp]
  {
    guard !appStoreIDs.isEmpty else { return [:] }
    let descriptor = FetchDescriptor<StoreApp>(
      predicate: #Predicate { app in
        appStoreIDs.contains(app.appStoreID)
      }
    )
    return Dictionary(
      uniqueKeysWithValues: try modelContext.fetch(descriptor).map { ($0.appStoreID, $0) })
  }

  fileprivate static func freshnessWarnings(
    app: OpenASOMCPAppSummary,
    reviewSummary: OpenASOMCPReviewSummary,
    keywordSummary: OpenASOMCPKeywordOverviewSummary,
    screenshotSummary: OpenASOMCPScreenshotSummary,
    now: Date
  ) -> [String] {
    var warnings: [String] = []
    if app.keywordCount == 0 {
      warnings.append("No tracked keywords are available for this app.")
    }
    if reviewSummary.totalCount == 0 {
      warnings.append("No stored reviews are available for this app.")
    }
    if screenshotSummary.totalCount == 0 {
      warnings.append("No screenshot metadata is available for this app.")
    }
    if let latestRefreshAt = keywordSummary.latestRefreshAt,
      now.timeIntervalSince(latestRefreshAt) > 14 * 86_400
    {
      warnings.append("Keyword ranking data is older than 14 days.")
    }
    if let latestReviewedAt = reviewSummary.latestReviewedAt,
      now.timeIntervalSince(latestReviewedAt) > 90 * 86_400
    {
      warnings.append("Latest stored review is older than 90 days.")
    }
    return warnings
  }
}

/// One tracked search whose result lists show who competes for it.
private struct CompetitorSearch: Hashable, Sendable {
  let queryKey: ExactText
  let keyword: String
  let storefront: String
  let platform: AppPlatform

  init(_ track: TrackedAppKeyword) {
    let components = KeywordQuery.components(from: track.queryKey)
    queryKey = ExactText(track.queryKey)
    keyword = components?.term ?? track.queryKey
    storefront = components?.storefront
      ?? track.storefront.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    platform = components?.platform ?? track.platform
  }
}

/// How often and how high one app ranked in the lists of one search.
private struct CompetitorRanks: Sendable {
  /// As the newest of these lists showed it.
  let app: RankedApp
  let latestObservedAt: Date
  let latestSource: RankingSource
  private(set) var rankSum: Int
  private(set) var occurrenceCount = 1
  private(set) var bestRank: Int

  private init(app: RankedApp, crawl: RankingResultLists.Crawl) {
    self.app = app
    latestObservedAt = crawl.observedAt
    latestSource = crawl.source
    rankSum = app.position
    bestRank = app.position
  }

  private mutating func add(position: Int) {
    rankSum += position
    occurrenceCount += 1
    bestRank = min(bestRank, position)
  }

  /// Counts the first ten places of every list. Expects the oldest chunk first.
  static func inTopTen(
    of chunks: [PackedRankingChunk],
    since cutoff: Date,
    excluding appStoreID: Int64
  ) throws -> [CompetitorRanks] {
    var ranksByApp: [Int64: CompetitorRanks] = [:]
    for chunk in chunks.reversed() {
      let lists = try chunk.expandedLists()
      let texts = try chunk.expandedTexts()
      for (index, crawl) in lists.crawls.enumerated().reversed() where crawl.observedAt >= cutoff {
        for entry in try lists.entries(inCrawl: index, maximumPosition: 10) {
          let competitorID = lists.appStoreIDs[entry.record]
          guard competitorID != appStoreID else { continue }
          if ranksByApp[competitorID]?.add(position: entry.position) == nil {
            ranksByApp[competitorID] = CompetitorRanks(
              app: try texts.app(record: entry.record, position: entry.position, appStoreID: competitorID),
              crawl: crawl
            )
          }
        }
      }
    }
    return Array(ranksByApp.values)
  }
}

private struct CompetitorAccumulator {
  private(set) var app: RankedApp
  private(set) var occurrenceCount = 0
  private(set) var evidence: [OpenASOMCPCompetitorKeywordEvidence] = []
  private var rankSum = 0
  private var bestRank = Int.max
  private var latestObservedAt = Date.distantPast

  var averageRank: Double {
    occurrenceCount == 0 ? 0 : Double(rankSum) / Double(occurrenceCount)
  }

  init(app: RankedApp) {
    self.app = app
  }

  mutating func add(_ ranks: CompetitorRanks, search: CompetitorSearch) {
    rankSum += ranks.rankSum
    occurrenceCount += ranks.occurrenceCount
    bestRank = min(bestRank, ranks.bestRank)
    if ranks.latestObservedAt > latestObservedAt {
      latestObservedAt = ranks.latestObservedAt
      app = ranks.app
    }
    evidence.append(
      OpenASOMCPCompetitorKeywordEvidence(
        queryKey: search.queryKey.value,
        keyword: search.keyword,
        storefront: search.storefront,
        platform: search.platform.rawValue,
        bestRank: ranks.bestRank,
        latestRank: ranks.app.position,
        latestObservedAt: ranks.latestObservedAt,
        source: ranks.latestSource.origin(ofRank: ranks.app.position).rawValue
      )
    )
  }

  func summary(storeApp: StoreApp?, evidenceLimit: Int) -> OpenASOMCPCompetitorSummary {
    OpenASOMCPCompetitorSummary(
      id: String(app.appStoreID),
      appStoreID: String(app.appStoreID),
      name: storeApp?.name ?? app.name,
      sellerName: storeApp?.sellerName ?? app.sellerName,
      bundleID: storeApp?.bundleID ?? app.bundleID,
      iconURLString: storeApp?.iconURLString,
      sharedKeywordCount: evidence.count,
      occurrenceCount: occurrenceCount,
      bestRank: bestRank,
      averageRank: averageRank,
      latestObservedAt: latestObservedAt,
      evidence: evidence.sorted {
        if $0.bestRank == $1.bestRank {
          return $0.latestObservedAt > $1.latestObservedAt
        }
        return $0.bestRank < $1.bestRank
      }
      .prefix(evidenceLimit)
      .map { $0 }
    )
  }
}
