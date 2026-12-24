import Foundation
import SwiftData
import Synchronization
import Testing
@testable import OpenASO

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct HeadlessRefreshResearchTests {
    // MARK: Plan

    @Test
    func thePlanHoldsEachKeywordOnceAndOnlyProjectsThatStillExist() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let context = container.mainContext
        let app = TrackedApp(
            appStoreID: 200, bundleID: nil, name: "Granola", sellerName: nil, defaultPlatform: .iphone
        )
        context.insert(app)
        let track = TrackedAppKeyword(
            term: "ai notetaker", storefront: "us", platform: .iphone, trackedApp: app,
            query: try KeywordQuery.fetchOrInsert(term: "ai notetaker", storefront: "us", platform: .iphone, in: context)
        )
        app.keywordTracks.append(track)
        context.insert(track)

        let release = insertProject("Next release", minute: 0, ["ai notetaker", "meeting notes", "notizen/de"], in: context)
        let students = insertProject("Students", minute: 1, ["meeting notes", "lecture notes"], in: context)
        let ideas = insertProject("Loose ideas", minute: 2, ["dictation"], in: context)
        try context.save()
        let terms = try Dictionary(uniqueKeysWithValues: context.fetch(FetchDescriptor<KeywordResearchKeyword>()).map { ($0.id, $0.term) })

        let loader = DailyRefreshPlanLoader(backgroundModelStore: BackgroundModelStore(modelContainer: container))
        let plan = try await loader.load(configuration: configuration(researchProjectIDs: [release.id, students.id, UUID()]))

        #expect(plan.apps.map(\.appStoreID) == [200])
        #expect(plan.research.map(\.project) == [release.generation, students.generation])
        #expect(plan.research.map { $0.keywords.map { terms[$0.id] } } == [["notizen", "meeting notes"], ["lecture notes"]])
        #expect(plan.researchKeywordCount == 3)

        let withoutProjects = try await loader.load(configuration: configuration(researchProjectIDs: []))
        #expect(withoutProjects.research.isEmpty)
        #expect(ideas.keywords.count == 1)
    }

    @Test
    func aLargeProjectIsSplitIntoBatches() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let project = insertProject("Many ideas", minute: 0, (0..<120).map { "idea \($0)" }, in: container.mainContext)
        try container.mainContext.save()
        let loader = DailyRefreshPlanLoader(backgroundModelStore: BackgroundModelStore(modelContainer: container))

        let plan = try await loader.load(configuration: configuration(researchProjectIDs: [project.id]))

        #expect(plan.research.map(\.keywords.count) == [50, 50, 20])
        #expect(Set(plan.research.flatMap(\.keywords)).count == 120)
    }

    // MARK: Run

    @Test
    func projectsAreRefreshedAndCountedWithoutAnyApp() async {
        let progress = Recorder<HeadlessRefreshResearchCounts>()
        let service = HeadlessRefreshService(dependencies: HeadlessRefreshDependencies(
            loadPlan: { _ in HeadlessRefreshPlan(apps: [], research: [batch(3), batch(2)]) },
            refreshApp: { _ in .succeeded() },
            refreshResearch: { batch in
                HeadlessRefreshResearchResult(completed: batch.keywords.count, failed: batch.keywords.count == 3 ? 1 : 0)
            },
            recordObservation: { observation in
                if case .researchProgressed(_, let counts) = observation.event {
                    #expect(observation.snapshot.activeRun?.research == counts)
                    await progress.record(counts)
                }
            }
        ))

        let summary = await service.run(request())

        #expect(summary.plannedAppCount == 0)
        #expect(summary.research == HeadlessRefreshResearchCounts(planned: 5, completed: 5, failed: 1))
        #expect(summary.disposition == .partialFailure)
        #expect(summary.issue?.kind == .researchRefreshFailed)
        #expect(await progress.values == [
            HeadlessRefreshResearchCounts(planned: 5, completed: 3, failed: 1),
            HeadlessRefreshResearchCounts(planned: 5, completed: 5, failed: 1),
        ])
        #expect(summary.redactedLogMessage.contains(" researchPlanned=5 researchCompleted=5 researchFailure=1 "))
        #expect(summary.redactedLogMessage.utf8.count < 512)
    }

    @Test
    func theResultDependsOnAppsAndProjectsTogether() async {
        func disposition(apps: [HeadlessRefreshAppDisposition], completed: Int, failed: Int) async -> HeadlessRefreshRunDisposition {
            let service = HeadlessRefreshService(dependencies: HeadlessRefreshDependencies(
                loadPlan: { _ in
                    HeadlessRefreshPlan(apps: apps.indices.map { appPlan(Int64($0)) }, research: [batch(2)])
                },
                refreshApp: { plan in HeadlessRefreshAppExecutionResult(disposition: apps[Int(plan.appStoreID)]) },
                refreshResearch: { _ in HeadlessRefreshResearchResult(completed: completed, failed: failed) }
            ))
            return await service.run(request()).disposition
        }

        #expect(await disposition(apps: [.success], completed: 2, failed: 0) == .success)
        #expect(await disposition(apps: [.success], completed: 2, failed: 2) == .partialFailure)
        #expect(await disposition(apps: [.failure], completed: 2, failed: 0) == .partialFailure)
        #expect(await disposition(apps: [.failure], completed: 2, failed: 2) == .failure)
        #expect(await disposition(apps: [], completed: 2, failed: 2) == .failure)
        // Both keywords were deleted after the plan was made.
        #expect(await disposition(apps: [], completed: 0, failed: 0) == .success)
    }

    @Test
    func projectsComeAfterTheAppsAndABrokenBatchDoesNotStopTheNextOne() async {
        let calls = Recorder<String>()
        let service = HeadlessRefreshService(dependencies: HeadlessRefreshDependencies(
            loadPlan: { _ in HeadlessRefreshPlan(apps: [appPlan(1)], research: [batch(3), batch(2)]) },
            refreshApp: { _ in
                await calls.record("app")
                return .succeeded()
            },
            refreshResearch: { batch in
                await calls.record("\(batch.keywords.count) keywords")
                if batch.keywords.count == 3 { throw SecretTestError(message: "disk error") }
                return HeadlessRefreshResearchResult(completed: 2, failed: 0)
            }
        ))

        let summary = await service.run(request())

        #expect(await calls.values == ["app", "3 keywords", "2 keywords"])
        #expect(summary.research == HeadlessRefreshResearchCounts(planned: 5, completed: 5, failed: 3))
        #expect(summary.successfulAppCount == 1)
    }

    @Test
    func aCancelledRunKeepsTheCountsSoFar() async {
        let calls = Recorder<Int>()
        let service = HeadlessRefreshService(dependencies: HeadlessRefreshDependencies(
            loadPlan: { _ in HeadlessRefreshPlan(apps: [], research: [batch(1), batch(2), batch(3)]) },
            refreshApp: { _ in .succeeded() },
            refreshResearch: { batch in
                await calls.record(batch.keywords.count)
                if batch.keywords.count == 2 { throw CancellationError() }
                return HeadlessRefreshResearchResult(completed: 1, failed: 0)
            }
        ))

        let summary = await service.run(request())

        #expect(await calls.values == [1, 2])
        #expect(summary.disposition == .cancelled)
        #expect(summary.issue == nil)
        #expect(summary.research == HeadlessRefreshResearchCounts(planned: 6, completed: 1, failed: 0))
    }

    // MARK: One batch

    @Test
    func ranksAreCheckedFourAtATimeAndThenThePopularityOfAllAtOnce() async throws {
        let batch = batch(9)
        let checks = ConcurrentChecks()
        let adapter = HeadlessRefreshResearchAdapter(
            refreshRank: { project, _ in
                #expect(project == batch.project)
                await checks.run()
            },
            refreshPopularity: { _, keywords in
                #expect(await checks.finishedCount == 9)
                #expect(Set(keywords) == Set(batch.keywords))
                return []
            }
        )

        let result = try await adapter.refresh(batch)

        #expect(result == HeadlessRefreshResearchResult(completed: 9, failed: 0))
        #expect(await checks.highestCount == 4)
    }

    @Test
    func deletedKeywordsAreLeftOutAndEachFailureCountsOnce() async throws {
        let batch = batch(7)
        let deleted = batch.keywords[0]
        let withoutRank = batch.keywords[1]
        let issues: [KeywordResearchKeywordGeneration: KeywordResearchMetricsIssueCode] = [
            batch.keywords[1]: .rateLimited,
            batch.keywords[2]: .providerFailure,
            batch.keywords[3]: .missingSession,
            batch.keywords[4]: .unsupportedStorefront,
            batch.keywords[5]: .reconnectRequired,
        ]
        let adapter = HeadlessRefreshResearchAdapter(
            refreshRank: { _, keyword in
                if keyword == deleted { throw KeywordResearchProjectStoreError.keywordNotFound(keyword.id) }
                if keyword == withoutRank { throw OpenASOError.networkUnavailable }
            },
            refreshPopularity: { project, keywords in
                keywords.map { popularity(of: $0, in: project, issue: issues[$0]) }
            }
        )

        let result = try await adapter.refresh(batch)

        #expect(result == HeadlessRefreshResearchResult(completed: 6, failed: 2))
    }

    @Test
    func aFailedPopularityCheckIsNoCancellation() async throws {
        let batch = batch(2)
        for (error, failed) in [
            (URLError(.notConnectedToInternet), 2),
            (KeywordResearchProjectStoreError.keywordNotFound(batch.keywords[0].id), 0),
        ] as [(any Error, Int)] {
            let adapter = HeadlessRefreshResearchAdapter(
                refreshRank: { _, _ in },
                refreshPopularity: { _, _ in throw error }
            )
            #expect(try await adapter.refresh(batch) == HeadlessRefreshResearchResult(completed: 2, failed: failed))
        }

        let cancelled = HeadlessRefreshResearchAdapter(
            refreshRank: { _, _ in throw CancellationError() },
            refreshPopularity: { _, _ in [] }
        )
        await #expect(throws: CancellationError.self) { _ = try await cancelled.refresh(batch) }
    }

    // MARK: The app

    @Test
    func theAppRefreshesProjectsWithTheSwitchUntilTheyAreDeleted() async throws {
        let requestCount = Mutex(0)
        let client = MockHTTPClient { _ in
            requestCount.withLock { $0 += 1 }
            throw URLError(.notConnectedToInternet)
        }
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let services = AppServices.mocked(httpClient: client, modelContainer: container)
        let store = try #require(services.keywordResearchProjectStore)
        var project = try await store.createProject(name: "Next release")
        project = try await store.addKeyword(to: project.revision, term: "meeting notes", storefront: "us", platform: .iphone).project

        let withoutSwitch = await services.runAutomaticHeadlessRefresh(request())
        #expect(withoutSwitch.disposition == .noWork)
        #expect(requestCount.withLock { $0 } == 0)

        services.keywordResearchProjectSettings.setRefreshesDaily(true, for: project.id)
        let revision = services.backgroundModelStoreRevision
        let withSwitch = await services.runAutomaticHeadlessRefresh(request())
        #expect(withSwitch.research == HeadlessRefreshResearchCounts(planned: 1, completed: 1, failed: 1))
        #expect(withSwitch.disposition == .failure)
        #expect(requestCount.withLock { $0 } > 0)
        services.recordHeadlessRefreshCompletion(withSwitch)
        #expect(services.backgroundModelStoreRevision > revision)
        #expect(services.settingsStore.lastBackgroundRefreshRun?.research == withSwitch.research)

        try await store.deleteProject(revision: project.revision)
        let afterDeletion = await services.runAutomaticHeadlessRefresh(request())
        #expect(afterDeletion.disposition == .noWork)
    }

    @Test
    func aRunRecordOfAnOlderVersionCanStillBeRead() throws {
        let json = """
        {"scheduledFor":0,"finishedAt":60,"disposition":"success","plannedAppCount":2,"completedAppCount":2,\
        "successfulAppCount":2,"partialFailureAppCount":0,"failedAppCount":0}
        """

        let record = try JSONDecoder().decode(BackgroundRefreshRunRecord.self, from: Data(json.utf8))

        #expect(record.completedAppCount == 2)
        #expect(record.research == nil)
    }
}

/// Counts how many checks run at the same time.
private actor ConcurrentChecks {
    private var runningCount = 0
    private(set) var highestCount = 0
    private(set) var finishedCount = 0

    func run() async {
        runningCount += 1
        highestCount = max(highestCount, runningCount)
        try? await Task.sleep(for: .milliseconds(20))
        runningCount -= 1
        finishedCount += 1
    }
}

/// - Parameter terms: Keywords for the United States, or for another country as in "notizen/de".
@MainActor
private func insertProject(
    _ name: String, minute: Int, _ terms: [String], in context: ModelContext
) -> KeywordResearchProject {
    let createdAt = testDate.addingTimeInterval(Double(minute) * 60)
    let project = KeywordResearchProject(name: name, createdAt: createdAt)
    context.insert(project)
    for (index, term) in terms.enumerated() {
        let parts = term.split(separator: "/").map(String.init)
        let keyword = KeywordResearchKeyword(
            term: parts[0], storefront: parts.count > 1 ? parts[1] : "us", platform: .iphone, project: project,
            createdAt: createdAt.addingTimeInterval(Double(index))
        )
        context.insert(keyword)
        project.attachKeyword(keyword)
    }
    return project
}

private func configuration(researchProjectIDs: Set<UUID>) -> DailyRefreshPlanConfiguration {
    DailyRefreshPlanConfiguration(
        fallbackStorefrontCodes: ["us"],
        refreshRatingsAndReviews: false,
        popularityContextAppStoreID: nil,
        appleAdsWebSession: nil,
        appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: ""),
        researchProjectIDs: researchProjectIDs
    )
}

private func request() -> HeadlessRefreshRunRequest {
    HeadlessRefreshRunRequest(scheduledFor: testDate, refreshRatingsAndReviews: false)
}

private func batch(_ keywordCount: Int) -> HeadlessRefreshResearchBatch {
    HeadlessRefreshResearchBatch(
        project: KeywordResearchProjectGeneration(id: UUID(), incarnationID: UUID()),
        keywords: (0..<keywordCount).map { _ in KeywordResearchKeywordGeneration(id: UUID(), incarnationID: UUID()) }
    )
}

private func appPlan(_ appStoreID: Int64) -> HeadlessRefreshAppPlan {
    HeadlessRefreshAppPlan(
        appStoreID: appStoreID,
        metadataRequest: AppMetadataRefreshRequest(appStoreID: appStoreID, requestedStorefronts: ["us"]),
        appDetailRequest: AppDetailRefreshRequest(
            app: AppDetailRefreshAppSnapshot(
                appStoreID: appStoreID, bundleID: nil, name: "Granola", subtitle: nil, sellerName: nil, defaultPlatform: .iphone
            ),
            workspace: .keywords,
            storefrontSelection: .all(codes: ["us"]),
            trackIdentityKeys: [],
            trigger: "daily_refresh",
            refreshRatings: false,
            refreshReviews: false,
            recordsRatingsReviewsRefresh: false,
            popularityContextAppStoreID: nil,
            appleAdsWebSession: nil,
            appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: "")
        )
    )
}

private func popularity(
    of keyword: KeywordResearchKeywordGeneration, in project: KeywordResearchProjectGeneration,
    issue: KeywordResearchMetricsIssueCode?
) -> KeywordResearchMetricsOutcome {
    KeywordResearchMetricsOutcome(
        projectGeneration: project,
        keywordGeneration: keyword,
        queryKey: "",
        term: "",
        storefront: "us",
        platform: .iphone,
        popularityScore: nil,
        observedAt: nil,
        provenance: nil,
        disposition: issue == nil ? .refreshed : .unavailable,
        issue: issue.map { KeywordResearchMetricsIssue(code: $0, message: "") }
    )
}
