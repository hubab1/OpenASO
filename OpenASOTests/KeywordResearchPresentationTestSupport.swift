import Foundation
import SwiftData
@testable import OpenASO

let testDate = Date(timeIntervalSinceReferenceDate: 807_000_000)

/// Adds one app to the stored result list of a crawl.
func addRankedApp(
    position: Int,
    appStoreID: Int64,
    bundleID: String?,
    name: String,
    subtitle: String? = nil,
    sellerName: String?,
    to crawl: RankingCrawlRecord,
    in modelContext: ModelContext
) throws {
    let app = RankedApp(
        position: position, appStoreID: appStoreID, bundleID: bundleID, name: name,
        subtitle: subtitle, sellerName: sellerName
    )
    let stored = try RankingResultStore.list(of: crawl, in: modelContext).apps
    try RankingResultStore.replaceList(
        of: crawl, with: (stored + [app]).sorted { $0.position < $1.position }, in: modelContext
    )
}

/// The stored result lists of these crawls, or of every crawl, as one list.
func storedRankedApps(
    of crawls: [RankingCrawlRecord]? = nil, in modelContext: ModelContext
) throws -> [RankedApp] {
    let crawls = try crawls ?? modelContext.fetch(FetchDescriptor<RankingCrawlRecord>())
    let lists = try RankingResultStore.lists(of: crawls, in: modelContext)
    return crawls.flatMap { lists[$0.observationKey]?.apps ?? [] }
}

/// The stored screenshots of an app, storefront by storefront.
func storedScreenshots(ofApp appStoreID: Int64, in modelContext: ModelContext) throws -> [ListingScreenshot] {
    try StorefrontListingStore.listings(appStoreID: appStoreID, in: modelContext)
        .sorted { $0.key < $1.key }.flatMap(\.value.screenshots)
}

func storedScreenshotCount(in modelContext: ModelContext) throws -> Int {
    try modelContext.fetch(FetchDescriptor<StorefrontListingArchive>()).reduce(0) { $0 + $1.screenshotCount }
}

func makeListingScreenshot(
    platform: String = "iphone",
    displayType: String = "unknown",
    sortOrder: Int,
    url: String,
    width: Int? = nil,
    height: Int? = nil,
    source: AppStorefrontMetadataSource = .appStoreWeb,
    lastFetchedAt: Date = testDate
) -> ListingScreenshot {
    ListingScreenshot(
        platformRaw: platform, displayTypeRaw: displayType, sortOrder: sortOrder, urlString: url,
        width: width, height: height, sourceRaw: source.rawValue, lastFetchedAt: lastFetchedAt
    )
}

struct PageCall: Equatable, Sendable {
    let offset: Int
    let limit: Int
}

struct SecretTestError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

actor Recorder<Value: Sendable> {
    private(set) var values: [Value] = []

    func record(_ value: Value) {
        values.append(value)
    }
}

actor ControlledOperation<Value: Sendable> {
    private var continuations: [CheckedContinuation<Value, any Error>] = []
    private var callCountWaiters: [(
        count: Int,
        continuation: CheckedContinuation<Void, Never>
    )] = []
    private(set) var callCount = 0

    func call() async throws -> Value {
        callCount += 1
        resumeSatisfiedWaiters()
        return try await withCheckedThrowingContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func waitForCallCount(_ expectedCount: Int) async {
        guard callCount < expectedCount else { return }
        await withCheckedContinuation { continuation in
            callCountWaiters.append((expectedCount, continuation))
        }
    }

    func succeed(at index: Int, with value: Value) {
        continuations.remove(at: index).resume(returning: value)
    }

    func fail(at index: Int, with error: any Error) {
        continuations.remove(at: index).resume(throwing: error)
    }

    private func resumeSatisfiedWaiters() {
        var pending: [(Int, CheckedContinuation<Void, Never>)] = []
        for waiter in callCountWaiters {
            if callCount >= waiter.count {
                waiter.continuation.resume()
            } else {
                pending.append(waiter)
            }
        }
        callCountWaiters = pending
    }
}

struct KeywordResearchKeywordAddition: Equatable, Sendable {
    let project: KeywordResearchProjectSnapshot
    let keyword: KeywordResearchKeywordSnapshot
}

extension KeywordResearchProjectStore {
    /// Adds one keyword, with a known ID if the test needs one.
    func addKeyword(
        id: UUID? = nil,
        to revision: KeywordResearchProjectRevision,
        term: String,
        storefront: String,
        platform: AppPlatform,
        notes: String = ""
    ) async throws -> KeywordResearchKeywordAddition {
        let addition = if let id {
            try await restoreKeywords([
                KeywordResearchKeywordSnapshot(
                    id: id,
                    incarnationID: UUID(),
                    projectID: revision.generation.id,
                    queryKey: KeywordQuery.makeQueryKey(term: term, storefront: storefront, platform: platform),
                    term: term,
                    storefront: storefront,
                    platform: platform,
                    notes: notes,
                    createdAt: now(),
                    updatedAt: now()
                ),
            ], to: revision.generation)
        } else {
            try await addKeywords([
                KeywordResearchKeywordDraft(term: term, storefront: storefront, platform: platform, notes: notes),
            ], to: revision.generation)
        }
        return KeywordResearchKeywordAddition(
            project: addition.project,
            keyword: (addition.added + addition.existing)[0]
        )
    }
}

func makeProject(
    id: UUID = UUID(),
    incarnationID: UUID = UUID(),
    name: String = "Project",
    notes: String = "",
    createdAt: Date = testDate,
    updatedAt: Date = testDate
) -> KeywordResearchProjectSnapshot {
    KeywordResearchProjectSnapshot(
        id: id,
        incarnationID: incarnationID,
        name: name,
        bundleID: nil,
        defaultStorefront: "us",
        defaultPlatform: .iphone,
        notes: notes,
        createdAt: createdAt,
        updatedAt: updatedAt
    )
}

func makeKeyword(
    id: UUID = UUID(),
    incarnationID: UUID = UUID(),
    project: KeywordResearchProjectSnapshot,
    term: String = "keyword",
    storefront: String = "us",
    platform: AppPlatform = .iphone,
    notes: String = "",
    createdAt: Date = testDate,
    updatedAt: Date = testDate
) -> KeywordResearchKeywordSnapshot {
    KeywordResearchKeywordSnapshot(
        id: id,
        incarnationID: incarnationID,
        projectID: project.id,
        queryKey: KeywordQuery.makeQueryKey(
            term: term,
            storefront: storefront,
            platform: platform
        ),
        term: term,
        storefront: storefront,
        platform: platform,
        notes: notes,
        createdAt: createdAt,
        updatedAt: updatedAt
    )
}

func makeMetric(
    keyword: KeywordResearchKeywordSnapshot,
    score: Int?,
    disposition: KeywordResearchMetricsDisposition? = nil,
    issue: KeywordResearchMetricsIssue? = nil
) -> KeywordResearchMetricsOutcome {
    KeywordResearchMetricsOutcome(
        projectGeneration: KeywordResearchProjectGeneration(id: keyword.projectID, incarnationID: UUID()),
        keywordGeneration: keyword.generation,
        queryKey: keyword.queryKey,
        term: keyword.term,
        storefront: keyword.storefront,
        platform: keyword.platform,
        popularityScore: score,
        observedAt: testDate,
        provenance: .sharedCacheContextUnknown,
        disposition: disposition ?? (issue == nil ? .refreshed : .staleCacheFallback),
        issue: issue
    )
}
