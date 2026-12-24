import Foundation
import SwiftData
import Synchronization
import Testing
@testable import OpenASO

@MainActor
struct OpenASOMCPServiceTests {
    @Test
    func removeKeywordsIsScopedIdempotentAndPreservesSharedResearch() async throws {
        let context = try MCPTestContext()
        try context.insertTrackedApp(appStoreID: 123, name: "Target")
        try context.insertTrackedApp(appStoreID: 999, name: "Other")
        _ = try await context.service.addKeywords(appStoreID: 123, keywords: ["Voice Notes"], storefronts: ["us", "gb"])
        _ = try await context.service.addKeywords(appStoreID: 123, keywords: ["Voice Notes"], storefronts: ["us"], platform: "ipad")
        _ = try await context.service.addKeywords(appStoreID: 999, keywords: ["Voice Notes"], storefronts: ["us"])
        let removedIdentity = TrackedAppKeyword.makeIdentityKey(appStoreID: 123, term: "Voice Notes", storefront: "us", platform: .iphone)
        try await context.backgroundModelStore.write { db in
            let track = try #require(db.fetch(FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.identityKey == removedIdentity })).first)
            let snapshot = TrackedKeywordDailyRanking(rank: 3, searchedAt: isoDate("2026-05-07T12:00:00Z"), source: .appStoreWeb, resultCount: 10, keywordTrack: track)
            db.insert(snapshot)
            track.snapshots.append(snapshot)
            db.insert(TrackedKeywordRankedResult(position: 1, appStoreID: 999, bundleID: nil, name: "Other", sellerName: nil, snapshot: snapshot))
            let crawl = RankingCrawlRecord(keyword: track.term, storefront: "us", platform: .iphone, observedAt: snapshot.searchedAt, source: .appStoreWeb, resultCount: 10, query: track.query)
            db.insert(crawl)
            db.insert(TrackedRankingCrawlLink(snapshotKey: snapshot.snapshotKey, crawl: crawl))
            db.insert(TrackedAppKeywordRefreshAttempt(trackIdentityKey: removedIdentity, appStoreID: 123, lastRankingRefreshAttemptAt: snapshot.searchedAt))
            db.insert(TrackedKeywordRefreshStatus(trackIdentityKey: removedIdentity, trackCreatedAt: track.createdAt, appStoreID: 123, domain: .ranking, message: "old error", updatedAt: snapshot.searchedAt))
        }
        let result = try await context.service.removeKeywords(appStoreID: 123, keywords: ["voice notes", "VOICE NOTES", "unknown"], storefronts: ["US"], platform: "iphone")
        #expect(result.summary.removed == 1)
        #expect(result.summary.skipped == 1)
        #expect(result.removed == [.init(keyword: "Voice Notes", storefront: "us", platform: "iphone")])
        let db = ModelContext(context.container)
        #expect(try db.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 3)
        #expect(try db.fetchCount(FetchDescriptor<RankingCrawlRecord>()) == 1)
        #expect(try db.fetchCount(FetchDescriptor<KeywordQuery>()) == 3)
        #expect(try db.fetchCount(FetchDescriptor<TrackedKeywordDailyRanking>()) == 0)
        #expect(try db.fetchCount(FetchDescriptor<TrackedKeywordRankedResult>()) == 0)
        #expect(try db.fetchCount(FetchDescriptor<TrackedRankingCrawlLink>()) == 0)
        #expect(try db.fetchCount(FetchDescriptor<TrackedKeywordRefreshStatus>()) == 0)
        #expect(try db.fetchCount(FetchDescriptor<TrackedAppKeywordRefreshAttempt>()) == 0)
        let repeated = try await context.service.removeKeywords(appStoreID: 123, keywords: ["voice notes"], storefronts: ["us"])
        #expect(repeated.summary.removed == 0)
        #expect(repeated.summary.skipped == 1)
        _ = try await context.service.addKeywords(appStoreID: 123, keywords: ["Voice Notes"], storefronts: ["us"])
        try await context.backgroundModelStore.write { db in
            let track = try #require(db.fetch(FetchDescriptor<TrackedAppKeyword>(predicate: #Predicate { $0.identityKey == removedIdentity })).first)
            db.insert(TrackedKeywordDailyRanking(rank: 1, searchedAt: isoDate("2026-05-07T13:00:00Z"), source: .appStoreWeb, resultCount: 10, keywordTrack: track))
        }
        let readded = ModelContext(context.container)
        #expect(try readded.fetch(FetchDescriptor<TrackedKeywordDailyRanking>()).first?.rank == 1)
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.removeKeywords(appStoreID: 123, keywords: [], storefronts: ["us"])
        }
        #expect(try readded.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 4)
    }

    /// The database can hold a keyword twice, with other bytes for the same accents.
    @Test
    func keywordsWithTheSameAccentsInOtherBytesHaveTheirOwnResultsUntilTheyAreRemoved() async throws {
        let context = try MCPTestContext(rankingProvider: StubMCPRankingProvider(pages: [
            "caf\u{E9}::us::iphone": SearchRankingPage(items: [], source: .iTunesFallback)
        ]))
        let app = try context.insertTrackedApp(appStoreID: 123, name: "Target")
        let date = isoDate("2026-05-05T10:00:00Z")
        for (index, spelling) in ["Caf\u{E9}", "Cafe\u{301}"].enumerated() {
            let query = KeywordQuery(term: spelling, storefront: "us", platform: .iphone)
            let track = TrackedAppKeyword(term: spelling, storefront: "us", platform: .iphone, trackedApp: app, query: query)
            let rows = [RankingRow(position: 1, appStoreID: Int64(index + 7), name: "App")]
            track.notes = "note \(index)"
            context.modelContext.insert(query)
            context.modelContext.insert(track)
            app.keywordTracks.append(track)
            try context.insertDailyRanking(track: track, rank: index + 1, resultCount: 1, searchedAt: date, rows: rows)
            try context.insertRankingCrawl(keyword: spelling, query: query, storefront: "us", observedAt: date, rows: rows)
        }
        let service = context.service

        let history = try await service.listKeywordRankingHistory(appStoreID: 123, resultLimit: 1)
        #expect(history.items.compactMap(\.rank).sorted() == [1, 2])
        #expect(Set(history.items.map { $0.rankedApps.map(\.appStoreID) }) == [["7"], ["8"]])
        #expect(try await service.listKeywordRankingResults(appStoreID: 123).total == 2)
        #expect(Set(try await service.listCompetitors(appStoreID: 123).map(\.appStoreID)) == ["7", "8"])

        let metrics = try await service.refreshKeywordMetrics(appStoreID: 123)
        #expect(metrics.outcomes.map(\.track.notes).sorted() == ["note 0", "note 1"])
        let rankings = try await service.refreshKeywordRankings(appStoreID: 123, limit: 2)
        #expect(rankings.outcomes.map(\.track.notes).sorted() == ["note 0", "note 1"])
        let plan = try await DailyRefreshPlanLoader(backgroundModelStore: context.backgroundModelStore).load(
            configuration: DailyRefreshPlanConfiguration(
                fallbackStorefrontCodes: ["us"], refreshRatingsAndReviews: false, popularityContextAppStoreID: nil,
                appleAdsWebSession: nil,
                appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: "")
            )
        )
        #expect(Set(plan.apps.flatMap(\.appDetailRequest.trackIdentityKeys).map(ExactText.init)).count == 2)

        let added = try await service.addKeywords(appStoreID: 123, keywords: ["caf\u{E9}"], storefronts: ["us"])
        #expect(added.inserted.isEmpty)
        let noted = try await service.updateKeywordNotes(
            appStoreID: 123, keyword: "cafe\u{301}", storefront: "us", platform: nil, notes: "new"
        )
        #expect(ExactText(noted.track.keyword) == ExactText("Cafe\u{301}"))

        let removed = try await service.removeKeywords(appStoreID: 123, keywords: ["CAF\u{C9}"], storefronts: ["us"])
        #expect(removed.summary.removed == 2)
        let stored = ModelContext(context.container)
        #expect(try stored.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 0)
        #expect(try stored.fetchCount(FetchDescriptor<TrackedKeywordDailyRanking>()) == 0)
    }

    /// Earlier versions imported any number from a file.
    @Test
    func ranksThatCannotBeRightAreLeftOut() async throws {
        let context = try MCPTestContext()
        let app = try context.insertTrackedApp(appStoreID: 123, name: "Target")
        let track = try insertKeyword("budget", of: app, in: context.modelContext)
        try context.insertDailyRanking(track: track, rank: .min, resultCount: 10, searchedAt: isoDate("2026-05-05T10:00:00Z"))
        try context.insertDailyRanking(track: track, rank: 1, resultCount: 10, searchedAt: isoDate("2026-05-06T10:00:00Z"))

        let keyword = try #require(try await context.service.listKeywords(appStoreID: 123).items.first)
        #expect(keyword.latestRank == 1)
        #expect(keyword.previousRank == nil)
        #expect(keyword.rankDelta == nil)
        #expect(try await context.service.listKeywordRankingHistory(appStoreID: 123).items.map(\.rank) == [1, nil])
    }

    @Test
    func legacyMutationSummariesDecodeWithoutRemovedCount() throws {
        let data = Data(#"{"inserted":1,"updated":0,"skipped":0,"refreshed":0,"failed":0}"#.utf8)
        let summary = try JSONDecoder().decode(OpenASOMCPMutationSummary.self, from: data)
        #expect(summary.removed == 0)
        #expect(try JSONDecoder().decode(OpenASOMCPMutationSummary.self, from: JSONEncoder().encode(summary)) == summary)
    }

    @Test
    func listAppsHandlesEmptyWorkspace() async throws {
        let service = try makeService()

        let page = try await service.listApps()

        #expect(page.items.isEmpty)
        #expect(page.total == 0)
        #expect(page.nextCursor == nil)
    }

    @Test
    func listAppsPagesThroughTrackedThenCatalogAppsWithTheirOwnCounts() async throws {
        let context = try MCPTestContext(resolver: StubMCPAppResolver(
            resolvedApps: [1234: makeResolvedApp(appStoreID: 1234, name: "Middle", subtitle: nil)]
        ))
        let service = context.service
        let focus = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer")
        let notes = try context.insertTrackedApp(appStoreID: 200, name: "Another")
        let folder = AppFolder(name: "Productivity", sortOrder: 0)
        context.modelContext.insert(folder)
        focus.folder = folder
        focus.sidebarSortOrder = 0
        notes.sidebarSortOrder = 1
        // Untracked apps sort by name, and by identifier where names match.
        // 1234 also starts with the digits of a tracked app.
        for (appStoreID, name) in [(31, "Zebra"), (32, "Alpha"), (30, "Alpha"), (1234, "Middle")] as [(Int64, String)] {
            try context.insertStoreApp(appStoreID: appStoreID, name: name)
        }
        try context.insertKeyword("focus timer", trackedApp: focus.storeApp, storefront: "us")
        try context.insertScreenshots(for: focus.storeApp)
        let reviewed = isoDate("2026-01-01T10:00:00Z")
        try context.insertReviews(for: focus.storeApp, ["a", "b"].map {
            ReviewSeed(id: $0, storefront: "us", rating: 5, version: "1.0", reviewedAt: reviewed)
        })
        let similar = try #require(try context.modelContext.fetch(
            FetchDescriptor<StoreApp>(predicate: #Predicate { $0.appStoreID == 1234 })
        ).first)
        try context.insertReviews(for: similar, [
            ReviewSeed(id: "c", storefront: "us", rating: 1, version: "1.0", reviewedAt: reviewed)
        ])
        for (storefront, count, hour) in [("us", 10, 1), ("gb", 20, 3), ("fr", 30, 2)] {
            context.modelContext.insert(LatestAppRating(
                appStoreID: 123, storefront: storefront, ratingCount: count, averageRating: 4.5,
                observedAt: reviewed.addingTimeInterval(Double(hour) * 3_600), storeApp: focus.storeApp
            ))
        }
        try context.modelContext.save()

        let all = try await service.listApps(includeUntrackedCatalogApps: true)
        let expectedIDs = ["123", "200", "30", "32", "1234", "31"]
        #expect(all.items.map(\.id) == expectedIDs)
        #expect(all.total == 6)
        #expect(all.nextCursor == nil)
        let first = try #require(all.items.first)
        #expect(first.isTracked && first.folder == "Productivity")
        #expect((first.keywordCount, first.reviewCount, first.screenshotCount) == (1, 2, 3))
        #expect(first.latestRating?.storefront == "gb")
        #expect(all.items.map(\.reviewCount) == [2, 0, 0, 0, 1, 0])

        for limit in 1...5 {
            var ids: [String] = []
            var cursor: String?
            repeat {
                let page = try await service.listApps(
                    includeUntrackedCatalogApps: true, page: OpenASOMCPPageRequest(limit: limit, cursor: cursor)
                )
                #expect(page.total == 6)
                ids += page.items.map(\.id)
                cursor = page.nextCursor
            } while cursor != nil && ids.count < 20
            #expect(ids == expectedIDs)
        }

        let inFolder = try await service.listApps(includeUntrackedCatalogApps: true, folder: "productivity")
        #expect(inFolder.items.map(\.id) == ["123", "30", "32", "1234", "31"])
        #expect(try await service.listApps(folder: "Games").items.isEmpty)

        // Reads the counts inside the transaction that tracks the app.
        let added = try await service.addTrackedApp(appStoreID: 1234, storefront: "us")
        #expect(added.app.isTracked && added.app.reviewCount == 1)
        #expect(added.app.keywordCount == 0)
    }

    @Test
    func listKeywordsComparesTheTwoNewestRankingDays() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let track = try context.insertKeyword("focus", trackedApp: target, storefront: "us")
        // Its key continues with the same characters.
        let longer = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        for (day, rank) in [(3, 9), (1, 30), (2, 14)] {
            _ = try context.insertDailyRanking(
                track: track, rank: rank, resultCount: 50 + day, searchedAt: isoDate("2026-05-0\(day)T10:00:00Z")
            )
        }
        _ = try context.insertDailyRanking(track: longer, rank: 1, resultCount: 9, searchedAt: isoDate("2026-05-04T10:00:00Z"))

        let page = try await context.service.listKeywords(appStoreID: 123)
        let summary = try #require(page.items.first { $0.keyword == "focus" })
        #expect((summary.latestRank, summary.previousRank, summary.rankDelta) == (9, 14, 5))
        #expect(summary.resultCount == 53)
        #expect(summary.latestRankingObservedAt == isoDate("2026-05-03T10:00:00Z"))
        let other = try #require(page.items.first { $0.keyword == "focus timer" })
        #expect((other.latestRank, other.previousRank, other.rankDelta) == (1, nil, nil))
    }

    @Test
    func searchAndAddTrackedAppUseResolverAndReturnMutationSummaries() async throws {
        let resolved = makeResolvedApp(appStoreID: 123, name: "Focus Timer", subtitle: "Deep work")
        let resolver = StubMCPAppResolver(resolvedApps: [123: resolved], searchResults: [resolved])
        let service = try makeService(resolver: resolver)

        let searchResults = try await service.searchAppStoreApps(query: " focus ", storefront: " GB ", limit: 10)
        #expect(searchResults.map(\.name) == ["Focus Timer"])
        #expect(searchResults.first?.appStoreID == "123")

        let inserted = try await service.addTrackedApp(appStoreID: 123, storefront: " GB ")
        #expect(inserted.summary.inserted == 1)
        #expect(inserted.summary.updated == 0)
        #expect(inserted.app.defaultStorefront == "gb")
        #expect(inserted.app.name == "Focus Timer")

        let updated = try await service.addTrackedApp(appStoreID: 123, storefront: "us")
        #expect(updated.summary.inserted == 0)
        #expect(updated.summary.updated == 1)
        #expect(updated.app.appStoreID == "123")
        #expect(updated.app.defaultStorefront == "us")
    }

    @Test
    func addKeywordsSkipsDuplicatesAndUpdatesOnlyMatchingNotes() async throws {
        let context = try MCPTestContext()
        let service = context.service
        try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer")

        let first = try await service.addKeywords(
            appStoreID: 123,
            keywords: ["focus timer", "Focus Timer", "pomodoro"],
            storefronts: ["US", "us", "gb"],
            platform: "iphone"
        )
        #expect(first.summary.inserted == 4)
        #expect(first.summary.skipped == 0)
        #expect(Set(first.inserted.map(\.storefront)) == ["gb", "us"])
        #expect(Set(first.inserted.map(\.keyword)) == ["focus timer", "pomodoro"])

        let second = try await service.addKeywords(
            appStoreID: 123,
            keywords: ["pomodoro", "habit tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )
        #expect(second.summary.inserted == 1)
        #expect(second.summary.skipped == 1)
        #expect(second.skipped == [
            OpenASOMCPSkippedKeyword(keyword: "pomodoro", storefront: "us", platform: "iphone", reason: "already_tracked")
        ])

        let notes = try await service.updateKeywordNotes(
            appStoreID: 123,
            keyword: "pomodoro",
            storefront: "US",
            platform: "iphone",
            notes: "Prioritize after review refresh."
        )
        #expect(notes.summary.updated == 1)
        #expect(notes.track.notes == "Prioritize after review refresh.")
        #expect(notes.track.keyword == "pomodoro")
        #expect(notes.track.storefront == "us")
    }

    @Test
    func listReviewsFiltersAndPaginatesNewestFirst() async throws {
        let context = try MCPTestContext()
        let service = context.service
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertReviews(
            for: storeApp,
            [
                ReviewSeed(id: "old-us", storefront: "us", rating: 2, version: "1.0", reviewedAt: isoDate("2026-01-01T10:00:00Z")),
                ReviewSeed(id: "new-us", storefront: "us", rating: 5, version: "2.0", reviewedAt: isoDate("2026-03-01T10:00:00Z")),
                ReviewSeed(id: "gb-mid", storefront: "gb", rating: 4, version: "2.0", reviewedAt: isoDate("2026-02-01T10:00:00Z"))
            ]
        )

        let firstPage = try await service.listReviews(
            appStoreID: 123,
            storefronts: ["us", "gb"],
            ratingMin: 4,
            version: "2.0",
            page: OpenASOMCPPageRequest(limit: 1, cursor: nil)
        )
        #expect(firstPage.items.map(\.reviewID) == ["new-us"])
        #expect(firstPage.nextCursor == "1")
        #expect(firstPage.total == 2)

        let secondPage = try await service.listReviews(
            appStoreID: 123,
            storefronts: ["us", "gb"],
            ratingMin: 4,
            version: "2.0",
            page: OpenASOMCPPageRequest(limit: 1, cursor: firstPage.nextCursor)
        )
        #expect(secondPage.items.map(\.reviewID) == ["gb-mid"])
        #expect(secondPage.nextCursor == nil)
    }

    @Test
    func listReviewsCombinesFiltersAndKeepsAStableOrderForEqualDates() async throws {
        let context = try MCPTestContext()
        let service = context.service
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let similar = try context.insertTrackedApp(appStoreID: 1234, name: "Similar").storeApp
        let date = isoDate("2026-02-01T10:00:00Z")
        try context.insertReviews(for: storeApp, (0..<9).map { index in
            ReviewSeed(
                id: "review-\(index)", storefront: index < 6 ? "us" : "gb", rating: 1 + index % 5,
                version: index.isMultiple(of: 2) ? "1.0" : "2.0", reviewedAt: date
            )
        })
        try context.insertReviews(for: similar, [
            ReviewSeed(id: "other", storefront: "us", rating: 5, version: "1.0", reviewedAt: date)
        ])

        var ids: [String] = []
        var cursor: String?
        repeat {
            let page = try await service.listReviews(
                appStoreID: 123, page: OpenASOMCPPageRequest(limit: 4, cursor: cursor)
            )
            #expect(page.total == 9)
            ids += page.items.map(\.reviewID)
            cursor = page.nextCursor
        } while cursor != nil && ids.count < 20
        #expect(ids.count == 9 && Set(ids).count == 9)
        #expect(!ids.contains("other"))

        let filtered = try await service.listReviews(
            appStoreID: 123, storefronts: ["us"], ratingMin: 2, ratingMax: 4, version: "2.0"
        )
        #expect(Set(filtered.items.map(\.reviewID)) == ["review-1", "review-3"])
        #expect(filtered.total == 2)
    }

    @Test
    func refreshReviewsCapsTargetAppReviewsPerStorefront() async throws {
        let context = try MCPTestContext(includeReviewService: true, httpHandler: { request in
            let url = request.url!
            if url.absoluteString.contains("/rss/customerreviews/") {
                return (makeReviewsFeed(reviewCount: 650), makeHTTPURLResponse(url: url, statusCode: 200))
            }
            return (Data(), makeHTTPURLResponse(url: url, statusCode: 200))
        })
        try context.insertStoreApp(appStoreID: 123, name: "Cal AI")

        let refresh = try await context.service.refreshReviews(
            appStoreID: 123,
            storefronts: ["us"],
            limitPerStorefront: 5
        )

        #expect(refresh.summary.inserted == 5)
        #expect(refresh.summary.refreshed == 5)
        #expect(refresh.reviewLimitPerStorefront == 5)
        #expect(refresh.outcomes.first?.fetchedReviews == 5)
        #expect(refresh.outcomes.first?.storedReviews == 5)
        #expect(refresh.outcomes.first?.reachedLimit == true)
        #expect(refresh.notes.contains { $0.contains("per-storefront cap") })

        let repeatedRefresh = try await context.service.refreshReviews(
            appStoreID: 123,
            storefronts: ["us"],
            limitPerStorefront: 5
        )
        #expect(repeatedRefresh.summary.inserted == 0)
        #expect(repeatedRefresh.summary.refreshed == 5)

        let reviews = try await context.service.listReviews(
            appStoreID: 123,
            storefronts: ["us"],
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(reviews.total == 5)
    }

    @Test
    func refreshReviewsDefaultsToUSStorefront() async throws {
        let context = try MCPTestContext(includeReviewService: true, httpHandler: { request in
            let url = request.url!
            if url.absoluteString.contains("/rss/customerreviews/") {
                #expect(url.absoluteString.contains("cc=us"))
                return (makeReviewsFeed(reviewCount: 1), makeHTTPURLResponse(url: url, statusCode: 200))
            }
            return (Data(), makeHTTPURLResponse(url: url, statusCode: 200))
        })
        try context.insertStoreApp(appStoreID: 123, name: "Cal AI")

        let refresh = try await context.service.refreshReviews(appStoreID: 123, limitPerStorefront: 5)

        #expect(refresh.reviewLimitPerStorefront == 5)
        #expect(refresh.outcomes.map(\.storefront) == ["us"])
        #expect(refresh.summary.inserted == 1)
    }

    @Test
    func downloadAllReviewsPersistsEveryBatchUntilPagesAreExhausted() async throws {
        let context = try MCPTestContext(includeReviewService: true, httpHandler: { request in
            let url = request.url!
            if url.absoluteString.contains("/rss/customerreviews/") {
                if url.absoluteString.contains("page=1") {
                    return (makeReviewsFeed(reviewCount: 2, startIndex: 1), makeHTTPURLResponse(url: url, statusCode: 200))
                }
                if url.absoluteString.contains("page=2") {
                    return (makeReviewsFeed(reviewCount: 2, startIndex: 3), makeHTTPURLResponse(url: url, statusCode: 200))
                }
                return (makeReviewsFeed(reviewCount: 0), makeHTTPURLResponse(url: url, statusCode: 200))
            }
            return (Data(), makeHTTPURLResponse(url: url, statusCode: 200))
        })
        try context.insertStoreApp(appStoreID: 123, name: "Cal AI")

        let download = try await context.service.downloadAllReviews(
            appStoreID: 123,
            storefronts: ["us"],
            batchPageCount: 1
        )

        #expect(download.batchPageCount == 1)
        #expect(download.summary.inserted == 4)
        #expect(download.summary.refreshed == 4)
        #expect(download.outcomes.first?.batchCount == 2)
        #expect(download.outcomes.first?.exhausted == true)

        let reviews = try await context.service.listReviews(
            appStoreID: 123,
            storefronts: ["us"],
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(reviews.total == 4)
    }

    @Test
    func downloadAllReviewsPersistsPartialBatchWhenLaterPageFails() async throws {
        let context = try MCPTestContext(includeReviewService: true, httpHandler: { request in
            let url = request.url!
            if url.absoluteString.contains("/rss/customerreviews/") {
                if url.absoluteString.contains("page=1") {
                    return (makeReviewsFeed(reviewCount: 2, startIndex: 1), makeHTTPURLResponse(url: url, statusCode: 200))
                }
                return (Data(), makeHTTPURLResponse(url: url, statusCode: 500))
            }
            return (Data(), makeHTTPURLResponse(url: url, statusCode: 200))
        })
        try context.insertStoreApp(appStoreID: 123, name: "Cal AI")

        let download = try await context.service.downloadAllReviews(
            appStoreID: 123,
            storefronts: ["us"],
            batchPageCount: 5
        )

        #expect(download.summary.inserted == 2)
        #expect(download.summary.refreshed == 2)
        #expect(download.summary.failed == 1)
        #expect(download.outcomes.first?.fetchedReviews == 2)
        #expect(download.outcomes.first?.storedReviews == 2)
        #expect(download.outcomes.first?.batchCount == 1)
        #expect(download.outcomes.first?.exhausted == false)
        #expect(download.outcomes.first?.error != nil)

        let reviews = try await context.service.listReviews(
            appStoreID: 123,
            storefronts: ["us"],
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(reviews.total == 2)
    }

    @Test
    func listScreenshotsFiltersByStorefrontAndPlatform() async throws {
        let context = try MCPTestContext()
        let service = context.service
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertScreenshots(for: storeApp)

        let screenshots = try await service.listScreenshots(
            appStoreID: 123,
            storefronts: ["US"],
            platform: "iphone"
        )

        #expect(screenshots.total == 2)
        #expect(screenshots.items.map(\.urlString) == [
            "https://example.com/us-iphone-1.png",
            "https://example.com/us-iphone-2.png"
        ])
        #expect(screenshots.items.allSatisfy { $0.storefront == "us" && $0.platform == "iphone" })

        let complete = try await service.listScreenshots(appStoreID: 123).items.map(\.urlString)
        var paged: [String] = []
        var cursor: String?
        repeat {
            let page = try await service.listScreenshots(
                appStoreID: 123, page: OpenASOMCPPageRequest(limit: 2, cursor: cursor)
            )
            #expect(page.total == 3)
            paged += page.items.map(\.urlString)
            cursor = page.nextCursor
        } while cursor != nil && paged.count < 9
        #expect(paged == complete && paged.count == 3)
    }

    @Test
    func exportScreenshotsCreatesDestinationDirectoryWhenMissing() async throws {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("openaso-mcp-missing-screenshot-test-\(UUID().uuidString)", isDirectory: true)
        let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let context = try MCPTestContext(screenshotDataProvider: { url in
            (imageBytes, makeHTTPURLResponse(
                url: url,
                statusCode: 200,
                headerFields: ["Content-Type": "image/png"]
            ))
        })
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertScreenshots(for: storeApp)

        let export = try await context.service.exportScreenshots(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            destinationDirectoryPath: destination.path
        )

        #expect(FileManager.default.fileExists(atPath: destination.path))
        #expect(export.summary.refreshed == 2)
        #expect(export.failed.isEmpty)
        #expect(export.completed.allSatisfy { FileManager.default.fileExists(atPath: $0.filePath) })
    }

    @Test(arguments: [
        (RankingSource.appStoreWeb, "defend"), (.appStoreWebFirst(12), "defend"), (.iTunesFallback, "long_tail")
    ])
    func scoreKeywordsClassifiesTrackedKeywordsForTriage(source: RankingSource, priority: String) async throws {
        let context = try MCPTestContext()
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "ScreenZen").storeApp
        try context.insertMetadata(for: storeApp, storefront: "us", description: "Screen time control and focus tools")
        storeApp.storefrontMetadata.first?.servedLanguageCode = "en-US"
        let screenTime = try context.insertKeyword("screen time control", trackedApp: storeApp, storefront: "us")
        _ = try context.insertKeyword("the to", trackedApp: storeApp, storefront: "us")
        let brand = try context.insertKeyword("screenzen screen time", trackedApp: storeApp, storefront: "us")
        try context.insertRankingCrawl(
            keyword: screenTime.term,
            query: screenTime.query,
            storefront: "us",
            observedAt: isoDate("2026-05-01T10:00:00Z"),
            source: source,
            rows: [
                RankingRow(position: 1, appStoreID: 123, name: "ScreenZen"),
                RankingRow(position: 2, appStoreID: 456, name: "Competitor")
            ]
        )
        try context.insertDailyRanking(track: screenTime, rank: 1, resultCount: 2, source: source)
        try context.insertRankingCrawl(
            keyword: brand.term,
            query: brand.query,
            storefront: "us",
            observedAt: isoDate("2026-05-01T10:00:00Z"),
            rows: [
                RankingRow(position: 1, appStoreID: 123, name: "ScreenZen")
            ]
        )
        try context.insertDailyRanking(track: brand, rank: 1, resultCount: 1)

        let result = try await context.service.scoreKeywords(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(result.summary.totalCount == 3)
        #expect(result.items.first { $0.keyword == "screen time control" }?.priority == priority)
        #expect(result.items.first { $0.keyword == "screenzen screen time" }?.priority == "brand")
        #expect(result.items.first { $0.keyword == "the to" }?.priority == "noisy")
    }

    @Test
    func localizationResearchContextReturnsMetadataAndScreenshotComparisons() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 100, name: "Focus Timer").storeApp
        target.supportedLanguageCodes = ["EN", "FR"]
        target.supportedLanguageCodesSource = .iTunesLookup
        target.supportedLanguageCodesFetchedAt = isoDate("2026-05-01T00:00:00Z")
        let competitor = try context.insertStoreApp(appStoreID: 200, name: "Structured")
        competitor.supportedLanguageCodes = ["EN", "FR", "DE"]
        try context.insertLocalizationMetadata(
            for: target,
            storefront: "us",
            name: "Focus Timer",
            subtitle: "Block distractions",
            description: "Focus timer and app blocker.",
            screenshotURLs: ["https://example.com/target-us-1.png", "https://example.com/shared.png"]
        )
        try context.insertLocalizationMetadata(
            for: target,
            storefront: "fr",
            name: "Minuteur Focus",
            subtitle: "Bloquer les distractions",
            description: "Minuteur et blocage d'apps.",
            screenshotURLs: ["https://example.com/target-fr-1.png", "https://example.com/shared.png"]
        )
        try context.insertLocalizationMetadata(
            for: competitor,
            storefront: "us",
            name: "Structured",
            subtitle: "Daily planner",
            description: "Plan your day.",
            screenshotURLs: ["https://example.com/competitor-us-1.png"]
        )
        try context.insertLocalizationMetadata(
            for: competitor,
            storefront: "fr",
            name: "Structured",
            subtitle: "Planificateur quotidien",
            description: "Planifiez votre jour.",
            screenshotURLs: ["https://example.com/competitor-fr-1.png"]
        )
        let track = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-01T10:00:00Z"),
            rows: [
                RankingRow(position: 1, appStoreID: competitor.appStoreID, name: competitor.name),
                RankingRow(position: 2, appStoreID: target.appStoreID, name: target.name)
            ]
        )

        let result = try await context.service.getLocalizationResearchContext(
            appStoreID: 100,
            storefronts: ["us", "fr"],
            platform: "iphone",
            competitorLimit: 1,
            refreshMissingMetadata: false
        )

        #expect(result.baselineStorefront == "us")
        #expect(result.apps.map(\.role) == ["target", "competitor"])
        let targetContext = try #require(result.apps.first { $0.role == "target" })
        #expect(targetContext.supportedLanguageCodes == ["EN", "FR"])
        let french = try #require(targetContext.storefronts.first { $0.storefront == "fr" })
        #expect(french.languageCode == "fr-FR")
        #expect(french.comparison.nameDiffersFromUS)
        #expect(french.comparison.subtitleDiffersFromUS)
        #expect(french.comparison.descriptionDiffersFromUS)
        let screenshotComparison = try #require(french.screenshotComparisons.first { $0.displayType == "phone" })
        #expect(screenshotComparison.screenshotURLsDifferFromUS)
        #expect(screenshotComparison.screenshotURLAddedCount == 1)
        #expect(screenshotComparison.screenshotURLRemovedCount == 1)
        #expect(screenshotComparison.screenshotURLSharedCount == 1)
        #expect(screenshotComparison.hasStorefrontScreenshots)
        #expect(screenshotComparison.hasBaselineScreenshots)
    }

    @Test
    func localizationResearchContextRefreshesMissingMetadataWhenEnabled() async throws {
        let localized = ResolvedApp(
            appStoreID: 123,
            bundleID: "com.example.123",
            name: "Fokus Timer",
            subtitle: "Ablenkungen blockieren",
            sellerName: "Example Seller",
            supportedLanguageCodes: ["EN", "DE"],
            screenshotURLs: ["https://example.com/de-1.png"],
            defaultPlatform: .iphone
        )
        let resolver = StubMCPAppResolver(
            resolvedApps: [123: makeResolvedApp(appStoreID: 123, name: "Focus Timer")],
            storefrontResolvedApps: ["123::de": localized]
        )
        let context = try MCPTestContext(resolver: resolver)
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertLocalizationMetadata(
            for: target,
            storefront: "us",
            name: "Focus Timer",
            subtitle: "Block distractions",
            description: "Focus timer and app blocker.",
            screenshotURLs: ["https://example.com/us-1.png"]
        )

        let result = try await context.service.getLocalizationResearchContext(
            appStoreID: 123,
            storefronts: ["de"],
            platform: "iphone",
            competitorLimit: 1,
            refreshMissingMetadata: true
        )

        #expect(result.errors.isEmpty)
        let targetContext = try #require(result.apps.first { $0.role == "target" })
        let german = try #require(targetContext.storefronts.first { $0.storefront == "de" })
        #expect(german.metadata?.name == "Fokus Timer")
        #expect(german.comparison.nameDiffersFromUS)
        #expect(german.screenshotComparisons.first?.screenshotURLsDifferFromUS == true)
    }

    @Test
    func localizationResearchContextReportsMissingMetadataWhenRefreshDisabled() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertLocalizationMetadata(
            for: target,
            storefront: "us",
            name: "Focus Timer",
            subtitle: "Block distractions",
            description: "Focus timer and app blocker.",
            screenshotURLs: ["https://example.com/us-1.png"]
        )

        let result = try await context.service.getLocalizationResearchContext(
            appStoreID: 123,
            storefronts: ["de"],
            platform: "iphone",
            refreshMissingMetadata: false
        )

        let targetContext = try #require(result.apps.first { $0.role == "target" })
        let german = try #require(targetContext.storefronts.first { $0.storefront == "de" })
        #expect(german.metadata == nil)
        #expect(german.notes.contains("No storefront metadata is stored for de."))
        #expect(result.notes.contains("Missing storefront metadata was not refreshed because refresh_missing_metadata was false."))
    }

    @Test
    func fetchWebsiteMarkdownUsesMarkdownNewAndDoesNotPersistResult() async throws {
        let context = try MCPTestContext(httpHandler: { request in
            #expect(request.url?.absoluteString == "https://markdown.new/https://example.com/privacy")
            #expect(request.value(forHTTPHeaderField: "Accept") == "text/markdown,text/plain,*/*")
            let data = Data("# Privacy\n\nNo tracking.".utf8)
            return (data, makeHTTPURLResponse(url: request.url!, statusCode: 200))
        })

        let result = try await context.service.fetchWebsiteMarkdown(urlString: " https://example.com/privacy ")

        #expect(result.sourceURLString == "https://example.com/privacy")
        #expect(result.markdownURLString == "https://markdown.new/https://example.com/privacy")
        #expect(result.markdown.contains("No tracking."))
        #expect(result.byteCount > 0)
    }

    @Test
    func detectAppAndFetchAppWebsiteMarkdownSupportInteractiveOnboarding() async throws {
        let resolved = makeResolvedApp(
            appStoreID: 123,
            name: "Cal AI",
            subtitle: "AI calorie tracker",
            sellerURLString: "https://calai.app",
            trackViewURLString: "https://apps.apple.com/us/app/cal-ai/id123"
        )
        let resolver = StubMCPAppResolver(resolvedApps: [123: resolved], searchResults: [resolved])
        let context = try MCPTestContext(resolver: resolver, httpHandler: { request in
            #expect(request.url?.absoluteString == "https://markdown.new/https://calai.app")
            let data = Data("# Cal AI\n\nPhoto calorie tracking, macros, fasting, and weight loss plans.".utf8)
            return (data, makeHTTPURLResponse(url: request.url!, statusCode: 200))
        })

        let detection = try await context.service.detectApp(query: "Cal AI", storefront: "US", limit: 5)

        #expect(detection.recommendedAppStoreID == "123")
        #expect(detection.requiresConfirmation == true)
        #expect(detection.confirmationPrompt.contains("Cal AI"))

        let website = try await context.service.fetchAppWebsiteMarkdown(appStoreID: 123, storefront: "US")

        #expect(website.selectedURLString == "https://calai.app")
        #expect(website.markdownResult?.markdown.contains("Photo calorie tracking") == true)
        #expect(website.discoveredURLs == ["https://calai.app"])
    }

    @Test
    func fetchAppWebsiteMarkdownFallsBackToAppStoreSupportAndPrivacyLinks() async throws {
        let resolved = makeResolvedApp(
            appStoreID: 123,
            name: "Cal AI",
            trackViewURLString: "https://apps.apple.com/us/app/cal-ai/id123"
        )
        let resolver = StubMCPAppResolver(resolvedApps: [123: resolved])
        let context = try MCPTestContext(resolver: resolver, httpHandler: { request in
            if request.url?.absoluteString == "https://apps.apple.com/us/app/cal-ai/id123" {
                let html = """
                <html>
                  <body>
                    <a href="https://example.com/support">App Support</a>
                    <a href="https://example.com/privacy">Privacy Policy</a>
                    <a href="https://apps.apple.com/us/app/cal-ai/id123">App Store</a>
                    <img src="https://is1-ssl.mzstatic.com/image/thumb/test.png">
                  </body>
                </html>
                """
                return (Data(html.utf8), makeHTTPURLResponse(url: request.url!, statusCode: 200))
            }
            #expect(request.url?.absoluteString == "https://markdown.new/https://example.com/support")
            let markdown = "# Support\n\nContact Cal AI support."
            return (Data(markdown.utf8), makeHTTPURLResponse(url: request.url!, statusCode: 200))
        })

        let website = try await context.service.fetchAppWebsiteMarkdown(appStoreID: 123, storefront: "US")

        #expect(website.selectedURLString == "https://example.com/support")
        #expect(website.markdownResult?.markdown.contains("Cal AI support") == true)
        #expect(website.discoveredURLs == ["https://example.com/support", "https://example.com/privacy"])
    }

    @Test
    func fetchAppWebsiteMarkdownReturnsStatusWhenNoPublicWebsiteExists() async throws {
        let resolved = makeResolvedApp(
            appStoreID: 123,
            name: "Cal AI",
            trackViewURLString: "https://apps.apple.com/us/app/cal-ai/id123"
        )
        let resolver = StubMCPAppResolver(resolvedApps: [123: resolved])
        let context = try MCPTestContext(resolver: resolver, httpHandler: { request in
            #expect(request.url?.absoluteString == "https://apps.apple.com/us/app/cal-ai/id123")
            let html = """
            <html>
              <body>
                <a href="https://apps.apple.com/us/app/cal-ai/id123">App Store</a>
                <img src="https://is1-ssl.mzstatic.com/image/thumb/test.png">
              </body>
            </html>
            """
            return (Data(html.utf8), makeHTTPURLResponse(url: request.url!, statusCode: 200))
        })

        let website = try await context.service.fetchAppWebsiteMarkdown(appStoreID: 123, storefront: "US")

        #expect(website.selectedURLString == nil)
        #expect(website.markdownResult == nil)
        #expect(website.discoveredURLs.isEmpty)
        #expect(website.statusMessage?.contains("No public seller") == true)
    }

    @Test
    func listCompetitorsDerivesRankEvidenceFromSharedKeywordCrawls() async throws {
        let context = try MCPTestContext()
        let service = context.service
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        _ = try context.insertStoreApp(appStoreID: 456, name: "Structured", sellerName: "Structured GmbH")
        _ = try context.insertStoreApp(appStoreID: 789, name: "TickTick", sellerName: "Appest")

        let focusTrack = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        let pomodoroTrack = try context.insertKeyword("pomodoro", trackedApp: target, storefront: "us")
        try context.insertRankingCrawl(
            keyword: "focus timer",
            query: focusTrack.query,
            storefront: "us",
            observedAt: isoDate("2026-05-01T10:00:00Z"),
            rows: [
                RankingRow(position: 1, appStoreID: 456, name: "Structured"),
                RankingRow(position: 2, appStoreID: 123, name: "Focus Timer"),
                RankingRow(position: 3, appStoreID: 789, name: "TickTick")
            ]
        )
        try context.insertRankingCrawl(
            keyword: "pomodoro",
            query: pomodoroTrack.query,
            storefront: "us",
            observedAt: isoDate("2026-05-02T10:00:00Z"),
            rows: [
                RankingRow(position: 1, appStoreID: 789, name: "TickTick"),
                RankingRow(position: 2, appStoreID: 456, name: "Structured"),
                RankingRow(position: 8, appStoreID: 123, name: "Focus Timer")
            ]
        )

        let competitors = try await service.listCompetitors(appStoreID: 123, storefronts: ["US"], platform: "iphone", limit: 10)

        #expect(competitors.map(\.appStoreID) == ["456", "789"])
        #expect(competitors.first?.name == "Structured")
        #expect(competitors.first?.sharedKeywordCount == 2)
        #expect(competitors.first?.occurrenceCount == 2)
        #expect(competitors.first?.bestRank == 1)
        #expect(competitors.first?.evidence.map(\.keyword) == ["focus timer", "pomodoro"])
        #expect(competitors.first?.evidence.allSatisfy { $0.source == RankingSource.iTunesFallback.rawValue } == true)
        #expect(competitors.allSatisfy { $0.appStoreID != "123" })

        let capped = try await service.listCompetitors(
            appStoreID: 123,
            storefronts: ["US"],
            platform: "iphone",
            limit: 10,
            evidenceLimit: 1
        )
        #expect(capped.first?.sharedKeywordCount == 2)
        #expect(capped.first?.evidence.count == 1)
    }

    @Test
    func listCompetitorsCountsEveryAppOnASharedTenthPlace() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let track = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        try context.insertRankingCrawl(
            keyword: "focus timer",
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-01T10:00:00Z"),
            rows: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 10, 11].enumerated().map { index, position in
                RankingRow(position: position, appStoreID: Int64(1_001 + index), name: "App \(index + 1)")
            }
        )

        let competitors = try await context.service.listCompetitors(
            appStoreID: 123, storefronts: ["US"], platform: "iphone", limit: 20
        )

        #expect(Set(competitors.map(\.appStoreID)) == Set((1_001...1_011).map(String.init)))
    }

    @Test
    func suggestKeywordsUsesMetadataAndLiveRankingEvidenceForUntrackedApp() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback, fallbackContext: SearchRankingFailureContext(
                provider: .appStoreWeb,
                category: .httpStatus(503)
            )),
            "ai calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 123, name: "Cal AI", ratingCount: 50_000),
                makeRankingItem(position: 2, appStoreID: 789, name: "Macro AI", ratingCount: 25_000)
            ], source: .iTunesFallback, fallbackContext: SearchRankingFailureContext(
                provider: .appStoreWeb,
                category: .httpStatus(503)
            ))
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider, useRankingRefreshCoordinator: true)
        let service = context.service
        let storeApp = try context.insertStoreApp(appStoreID: 123, name: "Cal AI", sellerName: "Viral Development")
        try context.insertMetadata(
            for: storeApp,
            storefront: "us",
            description: "AI calorie tracker with photo meal scanning, macro tracking, nutrition breakdown, and weight loss plans."
        )

        let result = try await service.suggestKeywords(appStoreID: 123, storefronts: ["us"], limit: 10)

        #expect(result.app.isTracked == false)
        #expect(result.errors.isEmpty)
        #expect(result.candidates.contains { $0.keyword == "calorie tracker" && $0.targetRank == 2 })
        #expect(result.candidates.first { $0.keyword == "calorie tracker" }?.rankingProvenance?.source == RankingSource.iTunesFallback.rawValue)
        #expect(result.candidates.first { $0.keyword == "calorie tracker" }?.rankingProvenance?.fallbackContext?.httpStatus == 503)
        #expect(result.candidates.contains { $0.keyword == "ai calorie tracker" && $0.targetRank == 1 })
        #expect(result.candidates.first?.topRatedAppCount ?? 0 > 0)
    }

    @Test
    func discoveryPopularityLookupSupportsUntrackedTermsAndKeepsMarketsSeparate() async throws {
        let rows = [("voice notes", "US", 42), ("voice notes", "GB", 73)].map { term, country, score in
            AppleAdsSearchTermPopularity(
                searchTerm: term, countryOrRegion: country, genre: "Productivity", week: "2026-05-02",
                month: nil, rankInGenre: nil, popularityInGenre: nil, popularity1to100: score, popularity1to5: nil
            )
        }
        let context = try MCPTestContext(
            includeKeywordMetricsService: true,
            appleAdsPlatformAPI: StaticAppleAdsPlatformAPI(apps: [], popularityRows: rows),
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        )
        let result = try await context.service.getKeywordPopularity(
            keywords: ["voice notes", "unknown", "VOICE NOTES"], storefronts: ["us", "gb"]
        )
        #expect(result.items.count == 4)
        #expect(result.items.first { $0.keyword == "voice notes" && $0.storefront == "us" }?.popularityScore == 42)
        #expect(result.items.first { $0.keyword == "voice notes" && $0.storefront == "gb" }?.popularityScore == 73)
        #expect(result.items.filter { $0.keyword == "unknown" }.allSatisfy {
            $0.popularityScore == nil && $0.source == nil && $0.unavailableReason != nil
        })
        #expect(result.items.filter { $0.keyword == "voice notes" }.allSatisfy { $0.source == "apple_ads_platform" })
        #expect(try context.modelContext.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 0)
        #expect(try context.modelContext.fetchCount(FetchDescriptor<KeywordDailyMetric>()) == 0)
    }

    @Test
    func suggestionsPrioritizeFreshMarketPopularityBeforeContextScoreAndRankBudget() async throws {
        let rows = [("useful phrase", 65), ("floor phrase", 5)].map { term, score in
            AppleAdsSearchTermPopularity(
                searchTerm: term, countryOrRegion: "US", genre: "Productivity", week: "2026-05-02",
                month: nil, rankInGenre: nil, popularityInGenre: nil, popularity1to100: score, popularity1to5: nil
            )
        }
        let context = try MCPTestContext(
            rankingProvider: StubMCPRankingProvider(pages: [:]),
            includeKeywordMetricsService: true,
            appleAdsPlatformAPI: StaticAppleAdsPlatformAPI(apps: [], popularityRows: rows, keywordSuggestionRows: [
                "us": [.init(keyword: "floor phrase", suggestionScore: 99),
                       .init(keyword: "unknown phrase", suggestionScore: 80),
                       .init(keyword: "useful phrase", suggestionScore: 6)]
            ]),
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        )
        try context.insertTrackedApp(appStoreID: 123, name: "Utter")
        _ = try await context.service.addKeywords(appStoreID: 123, keywords: ["floor phrase"], storefronts: ["us"])
        let result = try await context.service.suggestKeywords(
            appStoreID: 123, storefronts: ["us"], limit: 3, rankingLimit: 1
        )
        #expect(result.appleAdsSuggestions.map(\.keyword) == ["useful phrase", "floor phrase", "unknown phrase"])
        #expect(result.appleAdsSuggestions.first?.suggestionScore == 6)
        #expect(result.appleAdsSuggestions.first?.popularity?.popularityScore == 65)
        #expect(result.appleAdsSuggestions.first { $0.keyword == "floor phrase" }?.isTracked == true)
        #expect(result.candidates.map(\.keyword) == ["useful phrase"])
        #expect(result.candidates.first?.popularityScore == 65)
        #expect(try context.modelContext.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 1)
        #expect(try context.modelContext.fetchCount(FetchDescriptor<KeywordDailyMetric>()) == 0)
    }

    @Test
    func discoveryPagesKeepOffsetsAndCanSkipRankingEntirely() async throws {
        let context = try MCPTestContext(
            appleAdsPlatformAPI: StaticAppleAdsPlatformAPI(apps: [], keywordSuggestionRows: [
                "us": (0..<5).map { .init(keyword: "phrase \($0)", suggestionScore: 10) }
            ]),
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        )
        try context.insertStoreApp(appStoreID: 123, name: "Utter")
        let page = try await context.service.suggestKeywords(
            appStoreID: 123, storefronts: ["us"], limit: 2, seedKeyword: "voice", offset: 2, rankingLimit: 0
        )
        #expect(page.appleAdsSuggestions.map(\.keyword) == ["phrase 2", "phrase 3"])
        #expect(page.suggestionPages.first?.offset == 2)
        #expect(page.suggestionPages.first?.nextOffset == 4)
        #expect(page.candidates.isEmpty)
        #expect(page.errors.isEmpty)
        let lastPage = try await context.service.suggestKeywords(
            appStoreID: 123, storefronts: ["us"], limit: 2, offset: 4, rankingLimit: 0
        )
        #expect(lastPage.appleAdsSuggestions.map(\.keyword) == ["phrase 4"])
        #expect(lastPage.suggestionPages.first?.nextOffset == nil)
    }

    @Test
    func compactDiscoveryPreservesMetadataFallbackWithoutCredentials() async throws {
        let context = try MCPTestContext()
        try context.insertStoreApp(appStoreID: 123, name: "Focus Timer")
        let result = try await context.service.suggestKeywords(appStoreID: 123, rankingLimit: 0)
        #expect(result.appleAdsSuggestions.isEmpty)
        #expect(result.metadataSeeds.contains("focus timer"))
        #expect(result.candidates.isEmpty)
        #expect(result.notes.contains { $0.contains("credentials are unavailable") })
    }

    @Test
    func discoveryPopularityProviderFailurePreservesUnknownCandidates() async throws {
        let context = try MCPTestContext(
            includeKeywordMetricsService: true,
            appleAdsPlatformAPI: FailingSearchPopularityAPI(error: .rateLimited),
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        )
        let result = try await context.service.getKeywordPopularity(keywords: ["voice notes"])
        #expect(result.items.first?.popularityScore == nil)
        #expect(result.items.first?.unavailableReason != nil)
        #expect(result.providerErrors.first?.error.code == "rate_limited")
    }

    @Test
    func suggestKeywordsAutomaticallyUsesSavedAppleAdsCredentialsAndKeepsScoresSeparate() async throws {
        let api = StaticAppleAdsPlatformAPI(apps: [], keywordSuggestionRows: [
            "us": [.init(keyword: "voice notes", suggestionScore: 0), .init(keyword: "dictation", suggestionScore: nil)]
        ])
        let context = try MCPTestContext(
            rankingProvider: StubMCPRankingProvider(pages: [:]),
            appleAdsPlatformAPI: api,
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private", adAccountID: "123")
        )
        try context.insertStoreApp(appStoreID: 123, name: "Utter")

        let result = try await context.service.suggestKeywords(
            appStoreID: 123, storefronts: ["us"], limit: 10, seedKeyword: "voice"
        )

        #expect(result.appleAdsSuggestions.map(\.keyword) == ["voice notes", "dictation"])
        #expect(result.appleAdsSuggestions.first?.suggestionScore == 0)
        #expect(result.appleAdsSuggestions.last?.suggestionScore == nil)
        #expect(result.appleAdsSuggestions.allSatisfy { $0.seedKeyword == "voice" && $0.requestedStorefront == "us" })
        #expect(result.candidates.contains { $0.keyword == "voice notes" && $0.sources.contains("apple_ads_keyword_suggestions") })
        #expect(result.candidates.allSatisfy { $0.popularityScore == nil })
        #expect(result.providerErrors.isEmpty)
        #expect(try context.modelContext.fetchCount(FetchDescriptor<TrackedAppKeyword>()) == 0)
    }

    @Test
    func suggestKeywordsKeepsMetadataWhenAppleAdsFailsAndReportsProviderError() async throws {
        let context = try MCPTestContext(
            rankingProvider: StubMCPRankingProvider(pages: [:]),
            appleAdsPlatformAPI: StaticAppleAdsPlatformAPI(apps: [], keywordSuggestionErrors: ["us": .rateLimited]),
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        )
        try context.insertStoreApp(appStoreID: 123, name: "Focus Timer")

        let result = try await context.service.suggestKeywords(appStoreID: 123, storefronts: ["us"])

        #expect(!result.candidates.isEmpty)
        #expect(result.appleAdsSuggestions.isEmpty)
        #expect(result.providerErrors.first?.storefront == "us")
        #expect(result.providerErrors.first?.error.code == "rate_limited")
    }

    @Test
    func suggestKeywordsDoesNotUseAPIWithoutCredentials() async throws {
        let context = try MCPTestContext(
            rankingProvider: StubMCPRankingProvider(pages: [:]),
            appleAdsPlatformAPI: StaticAppleAdsPlatformAPI(apps: [], keywordSuggestionErrors: ["us": .rateLimited])
        )
        try context.insertStoreApp(appStoreID: 123, name: "Focus Timer")

        let result = try await context.service.suggestKeywords(appStoreID: 123, storefronts: ["us"])

        #expect(!result.candidates.isEmpty)
        #expect(result.providerErrors.isEmpty)
        #expect(result.appleAdsSuggestions.isEmpty)
        #expect(result.notes.contains { $0.contains("credentials are unavailable") })
    }

    @Test
    func appleAdsOnlySeedsAreVerifiedInTheirRequestedStorefront() async throws {
        let context = try MCPTestContext(
            rankingProvider: StubMCPRankingProvider(pages: [:]),
            appleAdsPlatformAPI: StaticAppleAdsPlatformAPI(apps: [], keywordSuggestionRows: [
                "us": [.init(keyword: "voice notes", suggestionScore: 10)],
                "gb": [.init(keyword: "dictation", suggestionScore: 20)]
            ]),
            appleAdsCredentials: .init(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        )
        try context.insertStoreApp(appStoreID: 123, name: "Utter")

        let result = try await context.service.suggestKeywords(appStoreID: 123, storefronts: ["us", "gb"])

        #expect(result.candidates.contains { $0.keyword == "voice notes" && $0.storefront == "us" })
        #expect(!result.candidates.contains { $0.keyword == "voice notes" && $0.storefront == "gb" })
        #expect(result.candidates.contains { $0.keyword == "dictation" && $0.storefront == "gb" })
        #expect(!result.candidates.contains { $0.keyword == "dictation" && $0.storefront == "us" })
    }

    @Test
    func suggestKeywordsKeepsPartialResultsWhenOneSeedFails() async throws {
        let rankingProvider = StubMCPRankingProvider(
            pages: [
                "calorie tracker::us::iphone": SearchRankingPage(items: [
                    makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
                ], source: .iTunesFallback)
            ],
            failures: [
                "ai calorie tracker::us::iphone": OpenASOError.networkUnavailable
            ]
        )
        let context = try MCPTestContext(rankingProvider: rankingProvider, useRankingRefreshCoordinator: true)
        let storeApp = try context.insertStoreApp(appStoreID: 123, name: "Cal AI", sellerName: "Viral Development")
        try context.insertMetadata(
            for: storeApp,
            storefront: "us",
            description: "AI calorie tracker with photo meal scanning and calorie tracking."
        )

        let result = try await context.service.suggestKeywords(appStoreID: 123, storefronts: ["us"], limit: 10)

        #expect(result.candidates.contains { $0.keyword == "calorie tracker" })
        #expect(result.errors.contains { $0.keyword == "ai calorie tracker" && $0.error.code == "network_unavailable" })
    }

    @Test
    func suggestKeywordsUsesEphemeralWebsiteMarkdownSeeds() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "fasting tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "Zero", ratingCount: 700_000),
                makeRankingItem(position: 3, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback)
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        let storeApp = try context.insertStoreApp(appStoreID: 123, name: "Cal AI", sellerName: "Viral Development")
        try context.insertMetadata(
            for: storeApp,
            storefront: "us",
            description: "AI calorie tracker with photo meal scanning."
        )

        let result = try await context.service.suggestKeywords(
            appStoreID: 123,
            storefronts: ["us"],
            limit: 10,
            websiteMarkdown: "Cal AI supports fasting tracker workflows, intermittent fasting plans, and weight loss coaching."
        )

        #expect(result.candidates.contains {
            $0.keyword == "fasting tracker"
                && $0.sources.contains("website_markdown")
                && $0.targetRank == 3
        })
    }

    @Test
    func getRankedAppsForKeywordReturnsTargetRankAndBigAppSignal() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback, fallbackContext: SearchRankingFailureContext(
                provider: .appStoreWeb,
                category: .response(.pageShapeChanged)
            ))
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)

        let result = try await context.service.getRankedAppsForKeyword(
            keyword: "calorie tracker",
            storefront: "US",
            targetAppStoreID: 123,
            limit: 10
        )

        #expect(result.targetRank == 2)
        #expect(result.topRatedAppCount == 2)
        #expect(result.maximumRatingCount == 3_000_000)
        #expect(result.topApps.map(\.name) == ["MyFitnessPal", "Cal AI"])
        #expect(result.source == RankingSource.iTunesFallback.rawValue)
        #expect(result.fallbackContext == OpenASOMCPRankingFallbackContext(
            provider: SearchRankingFailureContext.Provider.appStoreWeb.rawValue,
            category: "response",
            transportCode: nil,
            httpStatus: nil,
            responseFailure: SearchRankingResponseFailure.pageShapeChanged.rawValue
        ))
    }

    @Test
    func discoverKeywordLandscapeAggregatesCompetitorsFromVerifiedKeywords() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback),
            "ai calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 123, name: "Cal AI", ratingCount: 50_000),
                makeRankingItem(position: 2, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000)
            ], source: .iTunesFallback)
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Cal AI").storeApp
        try context.insertMetadata(
            for: storeApp,
            storefront: "us",
            description: "AI calorie tracker with photo meal scanning, calorie tracking, and nutrition plans."
        )

        let result = try await context.service.discoverKeywordLandscape(
            appStoreID: 123,
            storefronts: ["us"],
            keywordLimit: 10,
            competitorLimit: 3,
            includeReviews: false
        )

        #expect(result.verifiedKeywords.contains { $0.keyword == "calorie tracker" })
        #expect(result.verifiedKeywords.contains { $0.keyword == "calorie tracker" && $0.isTracked })
        #expect(result.errors.isEmpty)
        #expect(result.competitors.first?.app.appStoreID == "456")
        #expect(result.competitors.first?.evidenceKeywords.contains("calorie tracker") == true)
        #expect(result.competitors.first?.recentReviews.isEmpty == true)

        let keywords = try await context.service.listKeywords(appStoreID: 123, storefronts: ["us"], platform: "iphone")
        #expect(keywords.items.contains { $0.keyword == "calorie tracker" && $0.latestRank == 2 })

        let competitors = try await context.service.listCompetitors(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 10
        )
        #expect(competitors.first?.appStoreID == "456")

        #expect(result.notes.contains { $0.hasPrefix("Added \(DisplayText.count(keywords.items.count, "keyword")) to the app") })
    }

    @Test(arguments: [false, true])
    func discoverKeywordLandscapeAddsToTheHistoryOfTheTrackedSpelling(usesCoordinator: Bool) async throws {
        let context = try MCPTestContext(
            rankingProvider: StubMCPRankingProvider(pages: [
                "caf\u{E9} finder::us::iphone": SearchRankingPage(items: [
                    makeRankingItem(position: 1, appStoreID: 123, name: "Caf\u{E9} Finder", ratingCount: 100)
                ], source: .iTunesFallback)
            ]),
            useRankingRefreshCoordinator: usesCoordinator
        )
        try context.insertTrackedApp(appStoreID: 123, name: "Caf\u{E9} Finder")
        try await context.backgroundModelStore.write { modelContext in
            let app = try #require(try modelContext.fetch(FetchDescriptor<TrackedApp>()).first)
            try insertKeyword("Cafe\u{301} Finder", of: app, in: modelContext)
        }

        let result = try await context.service.discoverKeywordLandscape(
            appStoreID: 123, storefronts: ["us"], platform: "iphone", keywordLimit: 1, competitorLimit: 1, includeReviews: false
        )
        #expect(!result.notes.contains { $0.hasPrefix("Added") })
        #expect(result.verifiedKeywords.map(\.targetRank) == [1])
        let stored = ModelContext(context.container)
        let tracks = try stored.fetch(FetchDescriptor<TrackedAppKeyword>())
        let crawls = try stored.fetch(FetchDescriptor<RankingCrawlRecord>())
        #expect(tracks.count == 1)
        #expect(crawls.map { ExactText($0.queryKey) } == tracks.map { ExactText($0.queryKey) })
        #expect(try KeywordWorkspaceLoader.load(appStoreID: 123, in: stored).rows.map(\.currentRank) == [1])
    }

    @Test
    func discoverKeywordLandscapeCoordinatorPathPersistsFullRankingBeforeEnrichment() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 1_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Calorie Tracker", ratingCount: 100)
            ], source: .iTunesFallback)
        ])
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let enrichmentRecorder = MCPMetadataEnrichmentRecorder(modelContainer: container)
        let context = try MCPTestContext(
            modelContainer: container,
            rankingProvider: rankingProvider,
            useRankingRefreshCoordinator: true,
            metadataEnrichmentScheduler: enrichmentRecorder.record
        )
        try context.insertTrackedApp(appStoreID: 123, name: "Calorie Tracker")

        let result = try await context.service.discoverKeywordLandscape(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            keywordLimit: 1,
            competitorLimit: 1,
            includeReviews: false
        )

        #expect(result.errors.isEmpty)
        #expect(result.verifiedKeywords.count == 1)
        #expect(result.verifiedKeywords.first?.keyword == "calorie tracker")
        #expect(result.verifiedKeywords.first?.isTracked == true)
        #expect(result.verifiedKeywords.first?.targetRank == 2)
        #expect(await rankingProvider.searchedLimitsSnapshot() == [200])
        #expect(enrichmentRecorder.snapshot() == [MCPMetadataEnrichmentRecord(
            requests: [
                RankingMetadataEnrichmentRequest(
                    appStoreID: 456,
                    storefront: "us",
                    platform: .iphone
                ),
                RankingMetadataEnrichmentRequest(
                    appStoreID: 123,
                    storefront: "us",
                    platform: .iphone
                )
            ],
            committedCrawlCount: 1,
            committedSnapshotCount: 1
        )])
    }

    @Test
    func suggestKeywordsStopsVerificationBeforeToolTimeoutBudget() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [:])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Focus Blocker").storeApp
        try context.insertMetadata(
            for: storeApp,
            storefront: "us",
            description: """
            screen time blocker screen time blocker website blocker website blocker social media blocker social media blocker
            app limit app limit focus timer focus timer digital detox digital detox strict mode strict mode schedule blocker schedule blocker
            """
        )

        let result = try await context.service.suggestKeywords(
            appStoreID: 123,
            storefronts: ["us", "de", "gb", "ca", "au"],
            platform: "iphone",
            limit: 50
        )

        #expect(await rankingProvider.searchedKeysSnapshot().count == 16)
        #expect(result.errors.contains { $0.error.code == "verification_budget_exceeded" })
    }

    @Test(arguments: [(2, RankingSource.appStoreWeb), (1, .iTunesFallback)])
    func keywordSummaryTellsWhereItsOwnRankComesFrom(firstApps: Int, origin: RankingSource) async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .appStoreWebFirst(firstApps))
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123, keywords: ["calorie tracker"], storefronts: ["us"], platform: "iphone"
        )

        let refresh = try await context.service.refreshKeywordRankings(
            appStoreID: 123, storefronts: ["us"], platform: "iphone"
        )
        let outcome = try #require(refresh.outcomes.first)
        #expect(outcome.track.latestRank == 2)
        #expect(outcome.track.latestRankingSource == origin.rawValue)
        #expect(outcome.rankingProvenance?.source == "appStoreWebFirst\(firstApps)")
    }

    @Test
    func keywordSummaryCountsNoChangeBetweenDifferentSources() async throws {
        let context = try MCPTestContext()
        let app = try context.insertTrackedApp(appStoreID: 123, name: "Cal AI").storeApp
        let track = try context.insertKeyword("calorie tracker", trackedApp: app, storefront: "us")
        let checks: [(day: String, rank: Int, source: RankingSource)] = [
            ("01", 9, .appStoreWebFirst(11)), ("02", 4, .appStoreWebFirst(12)), ("03", 7, .iTunesFallback)
        ]

        var changes: [Int?] = []
        for check in checks {
            try context.insertDailyRanking(
                track: track, rank: check.rank, resultCount: 100,
                searchedAt: isoDate("2026-05-\(check.day)T10:00:00Z"), source: check.source
            )
            let keywords = try await context.service.listKeywords(appStoreID: 123, storefronts: ["us"], platform: "iphone")
            changes.append(try #require(keywords.items.first).rankDelta)
        }
        #expect(changes == [nil, 5, nil])
    }

    @Test
    func refreshKeywordRankingsPersistsRanksAndMetricsFailGracefullyWithoutCredentials() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback, fallbackContext: SearchRankingFailureContext(
                provider: .appStoreWeb,
                category: .httpStatus(503)
            ))
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let rankingRefresh = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(rankingRefresh.summary.refreshed == 1)
        #expect(rankingRefresh.outcomes.first?.track.latestRank == 2)
        #expect(rankingRefresh.outcomes.first?.rankingProvenance?.source == RankingSource.iTunesFallback.rawValue)
        #expect(rankingRefresh.outcomes.first?.rankingProvenance?.storefront == "us")
        #expect(rankingRefresh.outcomes.first?.rankingProvenance?.platform == AppPlatform.iphone.rawValue)
        #expect(rankingRefresh.outcomes.first?.rankingProvenance?.fallbackContext?.httpStatus == 503)
        #expect(rankingRefresh.outcomes.first?.track.latestRankingSource == RankingSource.iTunesFallback.rawValue)
        #expect(rankingRefresh.outcomes.first?.track.latestRankingObservedAt == rankingRefresh.outcomes.first?.rankingProvenance?.fetchedAt)

        let listedKeywords = try await context.service.listKeywords(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )
        #expect(listedKeywords.items.first?.latestRankingSource == RankingSource.iTunesFallback.rawValue)
        #expect(listedKeywords.items.first?.latestRankingObservedAt == rankingRefresh.outcomes.first?.rankingProvenance?.fetchedAt)

        let competitors = try await context.service.listCompetitors(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 10
        )
        #expect(competitors.first?.appStoreID == "456")

        let metricsRefresh = try await context.service.refreshKeywordMetrics(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        // Everything works without Apple Ads, so this is no failure.
        #expect(metricsRefresh.summary.failed == 0)
        #expect(metricsRefresh.summary.skipped == 1)
        #expect(metricsRefresh.outcomes.first?.rankingProvenance == nil)
        #expect(metricsRefresh.outcomes.first?.error == nil)
        #expect(metricsRefresh.outcomes.first?.track.statusMessage == nil)
        #expect(metricsRefresh.notes.first?.contains("Apple Ads is not connected") == true)
    }

    @Test
    func refreshKeywordRankingsCoordinatorPathRequestsFullPageAndEnrichesAfterCommit() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 1_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 100)
            ], source: .iTunesFallback)
        ])
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let enrichmentRecorder = MCPMetadataEnrichmentRecorder(modelContainer: container)
        let context = try MCPTestContext(
            modelContainer: container,
            rankingProvider: rankingProvider,
            useRankingRefreshCoordinator: true,
            metadataEnrichmentScheduler: enrichmentRecorder.record
        )
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let refresh = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(refresh.summary.refreshed == 1)
        #expect(refresh.outcomes.first?.track.latestRank == 2)
        #expect(await rankingProvider.searchedLimitsSnapshot() == [200])
        #expect(enrichmentRecorder.snapshot() == [MCPMetadataEnrichmentRecord(
            requests: [
                RankingMetadataEnrichmentRequest(
                    appStoreID: 456,
                    storefront: "us",
                    platform: .iphone
                ),
                RankingMetadataEnrichmentRequest(
                    appStoreID: 123,
                    storefront: "us",
                    platform: .iphone
                )
            ],
            committedCrawlCount: 1,
            committedSnapshotCount: 1
        )])
    }

    @Test
    func refreshKeywordRankingsLimitCapsKeywordTracksRefreshed() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback),
            "macro tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 3, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback)
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker", "macro tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let refresh = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 1
        )

        #expect(refresh.summary.refreshed == 1)
        #expect(refresh.summary.skipped == 1)
        #expect(await rankingProvider.searchedKeysSnapshot().count == 1)
    }

    @Test
    func refreshKeywordRankingsOrdersMissingThenOldestWithStableTies() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [:])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["gamma", "zeta", "beta", "alpha"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let tracks = try context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        let tracksByTerm = Dictionary(uniqueKeysWithValues: tracks.map { ($0.term, $0) })
        tracksByTerm["alpha"]?.lastRefreshAt = isoDate("2026-01-01T00:00:00Z")
        tracksByTerm["beta"]?.lastRefreshAt = isoDate("2026-01-01T00:00:00Z")
        tracksByTerm["gamma"]?.lastRefreshAt = isoDate("2026-04-01T00:00:00Z")
        try context.modelContext.save()

        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 4
        )

        #expect(await rankingProvider.searchedKeysSnapshot() == [
            rankingQueryKey("zeta"),
            rankingQueryKey("alpha"),
            rankingQueryKey("beta"),
            rankingQueryKey("gamma"),
        ])
    }

    @Test
    func refreshKeywordRankingsRotatesFailedAttemptsWithoutChangingSuccessfulFreshness() async throws {
        let terms = ["alpha", "beta", "gamma"]
        let failures: [String: OpenASOError] = Dictionary(
            uniqueKeysWithValues: terms.map { (rankingQueryKey($0), OpenASOError.networkUnavailable) }
        )
        let rankingProvider = StubMCPRankingProvider(pages: [:], failures: failures)
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: terms,
            storefronts: ["us"],
            platform: "iphone"
        )

        for _ in terms {
            let result = try await context.service.refreshKeywordRankings(
                appStoreID: 123,
                storefronts: ["us"],
                platform: "iphone",
                limit: 1
            )
            #expect(result.summary.failed == 1)
        }

        #expect(await rankingProvider.searchedKeysSnapshot() == terms.map(rankingQueryKey))
        let tracks = try context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        let statuses = try TrackedKeywordRefreshStatusStore.snapshots(
            for: tracks.map(\.identityKey),
            in: context.modelContext
        )
        #expect(tracks.allSatisfy { $0.lastRefreshAt == nil })
        #expect(tracks.allSatisfy {
            statuses[$0.identityKey]?.rankingMessage?.contains("Ranking failed") == true
        })
    }

    @Test
    func durableRankingAttemptsPreserveFairnessAcrossServiceRelaunch() async throws {
        let terms = ["alpha", "beta", "gamma"]
        let failures: [String: OpenASOError] = Dictionary(
            uniqueKeysWithValues: terms.map {
                (rankingQueryKey($0), OpenASOError.networkUnavailable)
            }
        )
        let rankingProvider = StubMCPRankingProvider(pages: [:], failures: failures)
        let storeDirectoryURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "OpenASO-RankingAttemptRelaunch-\(UUID().uuidString)",
            isDirectory: true
        )
        try FileManager.default.createDirectory(
            at: storeDirectoryURL,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: storeDirectoryURL)
        }
        let storeURL = storeDirectoryURL.appendingPathComponent("default.store")

        do {
            let firstContainer = try ModelContainerFactory.makePersistentModelContainer(
                at: storeURL
            )
            let firstContext = try MCPTestContext(
                modelContainer: firstContainer,
                rankingProvider: rankingProvider,
                now: { isoDate("2026-05-07T12:00:00Z") }
            )
            try firstContext.insertTrackedApp(appStoreID: 123, name: "Cal AI")
            _ = try await firstContext.service.addKeywords(
                appStoreID: 123,
                keywords: terms,
                storefronts: ["us"],
                platform: "iphone"
            )

            let first = try await firstContext.service.refreshKeywordRankings(
                appStoreID: 123,
                storefronts: ["us"],
                platform: "iphone",
                limit: 1
            )
            #expect(first.summary.failed == 1)
        }

        // Reopen the file-backed store with a new service and scheduler. Only
        // the durable attempt record can move the failed alpha request behind beta.
        let relaunchedContainer = try ModelContainerFactory.makePersistentModelContainer(
            at: storeURL
        )
        let relaunchedContext = try MCPTestContext(
            modelContainer: relaunchedContainer,
            rankingProvider: rankingProvider,
            now: { isoDate("2026-05-07T12:01:00Z") }
        )
        let second = try await relaunchedContext.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 1
        )
        #expect(second.summary.failed == 1)
        #expect(await rankingProvider.searchedKeysSnapshot() == [
            rankingQueryKey("alpha"),
            rankingQueryKey("beta"),
        ])

        let attemptContext = ModelContext(relaunchedContainer)
        let attempts = try attemptContext.fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        #expect(Set(attempts.map(\.trackIdentityKey)) == Set([
            "123::alpha::us::iphone",
            "123::beta::us::iphone",
        ]))
        let attemptDates = Dictionary(uniqueKeysWithValues: attempts.map {
            ($0.trackIdentityKey, $0.lastRankingRefreshAttemptAt)
        })
        #expect(
            attemptDates["123::alpha::us::iphone"]
                == isoDate("2026-05-07T12:00:00Z")
        )
        #expect(
            attemptDates["123::beta::us::iphone"]
                == isoDate("2026-05-07T12:01:00Z")
        )

        let tracks = try attemptContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        #expect(tracks.allSatisfy { $0.lastRefreshAt == nil })
    }

    @Test
    func rankingAttemptBatchPersistenceFailureMakesNoProviderCall() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [:])
        let persistenceProbe = FailingRankingAttemptPersistenceProbe()
        let context = try MCPTestContext(
            rankingProvider: rankingProvider,
            persistRankingRefreshAttempts: { requests, appStoreID, attemptedAt in
                try await persistenceProbe.persist(
                    requests,
                    appStoreID: appStoreID,
                    attemptedAt: attemptedAt
                )
            }
        )
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["alpha", "beta"],
            storefronts: ["us"],
            platform: "iphone"
        )

        await #expect(throws: InjectedRankingAttemptPersistenceError.self) {
            _ = try await context.service.refreshKeywordRankings(
                appStoreID: 123,
                storefronts: ["us"],
                platform: "iphone",
                limit: 2
            )
        }

        #expect(await rankingProvider.searchedKeysSnapshot().isEmpty)
        #expect(await persistenceProbe.identityKeyBatches() == [[
            "123::alpha::us::iphone",
            "123::beta::us::iphone",
        ]])
        let attempts = try ModelContext(context.container).fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        #expect(attempts.isEmpty)
    }

    @Test
    func backgroundStoreRollsBackFailedAttemptMutation() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let backgroundStore = BackgroundModelStore(modelContainer: container)

        await #expect(throws: InjectedRankingAttemptPersistenceError.self) {
            try await backgroundStore.write { modelContext -> Void in
                modelContext.insert(TrackedAppKeywordRefreshAttempt(
                    trackIdentityKey: "123::alpha::us::iphone",
                    appStoreID: 123,
                    lastRankingRefreshAttemptAt: isoDate("2026-05-07T12:00:00Z")
                ))
                throw InjectedRankingAttemptPersistenceError.expected
            }
        }

        let attemptCount = try await backgroundStore.fetchCount(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        #expect(attemptCount == 0)
    }

    @Test
    func rankingRefreshRemovesDurableAttemptsForDeletedTracks() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [:])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["alpha", "beta"],
            storefronts: ["us"],
            platform: "iphone"
        )

        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 1
        )
        let alphaIdentityKey = "123::alpha::us::iphone"
        try await context.backgroundModelStore.write { modelContext in
            let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
            guard let alpha = tracks.first(where: { $0.identityKey == alphaIdentityKey }) else {
                throw OpenASOError.appNotFound
            }
            modelContext.delete(alpha)
        }

        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 1
        )

        let attempts = try ModelContext(context.container).fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        #expect(attempts.map(\.trackIdentityKey) == ["123::beta::us::iphone"])
    }

    @Test
    func firstRankingRefreshGloballyRemovesDurableAttemptsForOtherApps() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [:])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        try context.insertTrackedApp(appStoreID: 456, name: "Focus AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["alpha"],
            storefronts: ["us"],
            platform: "iphone"
        )
        _ = try await context.service.addKeywords(
            appStoreID: 456,
            keywords: ["beta"],
            storefronts: ["us"],
            platform: "iphone"
        )

        try await context.backgroundModelStore.write { modelContext in
            let tracks = try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
            guard let alpha = tracks.first(where: { $0.identityKey == "123::alpha::us::iphone" })
            else {
                throw OpenASOError.appNotFound
            }
            modelContext.insert(TrackedAppKeywordRefreshAttempt(
                trackIdentityKey: alpha.identityKey,
                appStoreID: 123,
                lastRankingRefreshAttemptAt: isoDate("2026-05-07T11:00:00Z")
            ))
            modelContext.delete(alpha)
        }

        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 456,
            storefronts: ["us"],
            platform: "iphone",
            limit: 1
        )

        let attempts = try ModelContext(context.container).fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        #expect(attempts.map(\.trackIdentityKey) == ["456::beta::us::iphone"])
    }

    @Test
    func failedRankingRefreshPreservesPriorSuccessfulRefreshDate() async throws {
        let rankingProvider = StubMCPRankingProvider(
            pages: [:],
            failures: [rankingQueryKey("alpha"): .networkUnavailable]
        )
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["alpha"],
            storefronts: ["us"],
            platform: "iphone"
        )
        let track = try #require(context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>()).first)
        let successfulRefreshAt = isoDate("2026-01-01T00:00:00Z")
        track.lastRefreshAt = successfulRefreshAt
        try context.modelContext.save()

        let result = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(result.summary.failed == 1)
        let failedContext = ModelContext(context.container)
        let failedTrack = try #require(failedContext.fetch(
            FetchDescriptor<TrackedAppKeyword>()
        ).first)
        #expect(failedTrack.lastRefreshAt == successfulRefreshAt)
        #expect(try TrackedKeywordRefreshStatusStore.snapshot(
            for: failedTrack,
            in: failedContext
        ).rankingMessage?.contains("Ranking failed") == true)

        await rankingProvider.clearFailure(for: rankingQueryKey("alpha"))
        let retry = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )
        #expect(retry.summary.refreshed == 1)
        let recoveredContext = ModelContext(context.container)
        let recoveredTrack = try #require(recoveredContext.fetch(
            FetchDescriptor<TrackedAppKeyword>()
        ).first)
        #expect(recoveredTrack.lastRefreshAt == isoDate("2026-05-07T12:00:00Z"))
        #expect(try TrackedKeywordRefreshStatusStore.snapshot(
            for: recoveredTrack,
            in: recoveredContext
        ).rankingMessage == nil)
    }

    @Test
    func refreshKeywordRankingsClampsLimitsAndCoversMoreThanTwentyFiveFailedTracks() async throws {
        let terms = (0..<30).map { String(format: "keyword-%02d", $0) }
        let failures: [String: OpenASOError] = Dictionary(
            uniqueKeysWithValues: terms.map { (rankingQueryKey($0), OpenASOError.networkUnavailable) }
        )
        let rankingProvider = StubMCPRankingProvider(pages: [:], failures: failures)
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: terms,
            storefronts: ["us"],
            platform: "iphone"
        )

        let capped = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 999
        )
        #expect(capped.outcomes.count == 25)
        #expect(capped.summary.skipped == 5)
        #expect(capped.notes.contains { $0.contains("clamped to 25") })

        let defaulted = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )
        #expect(defaulted.outcomes.count == 20)
        #expect(defaulted.summary.skipped == 10)
        #expect(defaulted.notes.contains { $0.contains("default track limit of 20") })

        let searchedAfterTwoCalls = await rankingProvider.searchedKeysSnapshot()
        #expect(searchedAfterTwoCalls.count == 45)
        #expect(Set(searchedAfterTwoCalls) == Set(terms.map(rankingQueryKey)))

        let minimum = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 0
        )
        #expect(minimum.outcomes.count == 1)
        #expect(minimum.notes.contains { $0.contains("clamped to 1") })
    }

    @Test
    func sharedRankingRefreshSchedulerReservesDistinctConcurrentCandidates() async throws {
        let scheduler = OpenASOMCPRankingRefreshScheduler()
        let rankingProvider = GatedMCPRankingProvider()
        let firstContext = try MCPTestContext(
            rankingProvider: rankingProvider,
            rankingRefreshScheduler: scheduler
        )
        try firstContext.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await firstContext.service.addKeywords(
            appStoreID: 123,
            keywords: ["alpha", "beta"],
            storefronts: ["us"],
            platform: "iphone"
        )
        let secondContext = try MCPTestContext(
            modelContainer: firstContext.container,
            rankingProvider: rankingProvider,
            rankingRefreshScheduler: scheduler
        )

        let firstRefresh = Task {
            try await firstContext.service.refreshKeywordRankings(
                appStoreID: 123,
                storefronts: ["us"],
                platform: "iphone",
                limit: 1
            )
        }
        await rankingProvider.waitForSearchCount(1)
        let secondRefresh = Task {
            try await secondContext.service.refreshKeywordRankings(
                appStoreID: 123,
                storefronts: ["us"],
                platform: "iphone",
                limit: 1
            )
        }
        await rankingProvider.waitForSearchCount(2)

        let searchedKeys = await rankingProvider.searchedKeysSnapshot()
        #expect(searchedKeys.count == 2)
        #expect(Set(searchedKeys).count == 2)
        await rankingProvider.releaseAll()
        _ = try await firstRefresh.value
        _ = try await secondRefresh.value

        let attempts = try ModelContext(firstContext.container).fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        #expect(attempts.count == 2)
        #expect(Set(attempts.map(\.trackIdentityKey)).count == 2)
    }

    @Test
    func rankingRefreshSchedulerKeepsCandidateExclusiveUntilReservationRelease() async throws {
        let scheduler = OpenASOMCPRankingRefreshScheduler()
        let request = RankingRefreshRequest(
            identityKey: "123::alpha::us::iphone",
            queryKey: rankingQueryKey("alpha"),
            term: "alpha",
            storefront: "us",
            platform: .iphone
        )
        let candidates = [
            OpenASOMCPRankingRefreshScheduler.Candidate(
                request: request,
                lastSuccessfulRefreshAt: nil
            )
        ]

        let first = await scheduler.reserve(appStoreID: 123, candidates: candidates, limit: 1)
        let blocked = await scheduler.reserve(appStoreID: 123, candidates: candidates, limit: 1)
        #expect(first.requests.map(\.identityKey) == [request.identityKey])
        #expect(blocked.requests.isEmpty)

        await scheduler.release(first)
        let afterRelease = await scheduler.reserve(
            appStoreID: 123,
            candidates: candidates,
            limit: 1
        )
        #expect(afterRelease.requests.map(\.identityKey) == [request.identityKey])
        await scheduler.release(afterRelease)
    }

    @Test
    func rankingRefreshSchedulerUsesLatestSuccessDurableAndProcessRecency() async throws {
        let scheduler = OpenASOMCPRankingRefreshScheduler()
        let requests = ["alpha", "beta", "gamma"].map { term in
            RankingRefreshRequest(
                identityKey: "123::\(term)::us::iphone",
                queryKey: rankingQueryKey(term),
                term: term,
                storefront: "us",
                platform: .iphone
            )
        }
        let candidates = [
            OpenASOMCPRankingRefreshScheduler.Candidate(
                request: requests[0],
                lastSuccessfulRefreshAt: isoDate("2026-01-01T00:00:00Z"),
                lastDurableAttemptAt: isoDate("2026-03-01T00:00:00Z")
            ),
            OpenASOMCPRankingRefreshScheduler.Candidate(
                request: requests[1],
                lastSuccessfulRefreshAt: isoDate("2026-02-20T00:00:00Z")
            ),
            OpenASOMCPRankingRefreshScheduler.Candidate(
                request: requests[2],
                lastSuccessfulRefreshAt: nil,
                lastDurableAttemptAt: isoDate("2026-01-15T00:00:00Z")
            ),
        ]

        let first = await scheduler.reserve(
            appStoreID: 123,
            candidates: candidates,
            limit: 3
        )
        #expect(first.requests.map(\.term) == ["gamma", "beta", "alpha"])
        try await scheduler.markAttemptStarted(
            requests[0],
            in: first,
            attemptedAt: isoDate("2026-02-10T00:00:00Z")
        )
        try await scheduler.markAttemptStarted(
            requests[2],
            in: first,
            attemptedAt: isoDate("2026-04-01T00:00:00Z")
        )
        await scheduler.release(first)

        let second = await scheduler.reserve(
            appStoreID: 123,
            candidates: candidates,
            limit: 3
        )
        #expect(second.requests.map(\.term) == ["beta", "alpha", "gamma"])
        await scheduler.release(second)
    }

    @Test
    func rankingRefreshSchedulerReclaimsAttemptsForDeletedTracks() async throws {
        let scheduler = OpenASOMCPRankingRefreshScheduler()
        let requests = ["alpha", "beta"].map { term in
            RankingRefreshRequest(
                identityKey: "123::\(term)::us::iphone",
                queryKey: rankingQueryKey(term),
                term: term,
                storefront: "us",
                platform: .iphone
            )
        }
        let candidates = requests.map {
            OpenASOMCPRankingRefreshScheduler.Candidate(
                request: $0,
                lastSuccessfulRefreshAt: nil
            )
        }
        let reservation = await scheduler.reserve(
            appStoreID: 123,
            candidates: candidates,
            limit: 2
        )
        for request in reservation.requests {
            try await scheduler.markAttemptStarted(
                request,
                in: reservation,
                attemptedAt: isoDate("2026-01-01T00:00:00Z")
            )
        }
        await scheduler.release(reservation)
        #expect(await scheduler.attemptCount() == 2)

        let plan = await scheduler.makeReconciliationPlan()
        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [ExactText(requests[1].identityKey)],
            activeGlobalIdentityKeys: nil,
            globalSweepToken: plan.globalSweepToken,
            attemptsBefore: plan.attemptsBefore
        )
        #expect(await scheduler.attemptCount() == 1)
    }

    @Test
    func rankingRefreshReconciliationKeepsAttemptsNewerThanSnapshot() async throws {
        let scheduler = OpenASOMCPRankingRefreshScheduler()
        let request = RankingRefreshRequest(
            identityKey: "123::alpha::us::iphone",
            queryKey: rankingQueryKey("alpha"),
            term: "alpha",
            storefront: "us",
            platform: .iphone
        )
        let candidate = OpenASOMCPRankingRefreshScheduler.Candidate(
            request: request,
            lastSuccessfulRefreshAt: nil
        )
        let stalePlan = await scheduler.makeReconciliationPlan()
        let reservation = await scheduler.reserve(
            appStoreID: 123,
            candidates: [candidate],
            limit: 1
        )
        try await scheduler.markAttemptStarted(
            request,
            in: reservation,
            attemptedAt: isoDate("2026-01-01T00:00:00Z")
        )
        await scheduler.release(reservation)

        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [],
            activeGlobalIdentityKeys: nil,
            globalSweepToken: stalePlan.globalSweepToken,
            attemptsBefore: stalePlan.attemptsBefore
        )
        #expect(await scheduler.attemptCount() == 1)

        let freshPlan = await scheduler.makeReconciliationPlan()
        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [],
            activeGlobalIdentityKeys: nil,
            globalSweepToken: freshPlan.globalSweepToken,
            attemptsBefore: freshPlan.attemptsBefore
        )
        #expect(await scheduler.attemptCount() == 0)
    }

    @Test
    func rankingRefreshReconciliationKeepsActiveReservationsUntilRelease() async throws {
        let scheduler = OpenASOMCPRankingRefreshScheduler()
        let request = RankingRefreshRequest(
            identityKey: "123::alpha::us::iphone",
            queryKey: rankingQueryKey("alpha"),
            term: "alpha",
            storefront: "us",
            platform: .iphone
        )
        let reservation = await scheduler.reserve(
            appStoreID: 123,
            candidates: [
                OpenASOMCPRankingRefreshScheduler.Candidate(
                    request: request,
                    lastSuccessfulRefreshAt: nil
                )
            ],
            limit: 1
        )
        try await scheduler.markAttemptStarted(
            request,
            in: reservation,
            attemptedAt: isoDate("2026-01-01T00:00:00Z")
        )
        let plan = await scheduler.makeReconciliationPlan()

        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [],
            activeGlobalIdentityKeys: nil,
            globalSweepToken: plan.globalSweepToken,
            attemptsBefore: plan.attemptsBefore
        )
        #expect(await scheduler.attemptCount() == 1)

        await scheduler.release(reservation)
        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [],
            activeGlobalIdentityKeys: nil,
            globalSweepToken: plan.globalSweepToken,
            attemptsBefore: plan.attemptsBefore
        )
        #expect(await scheduler.attemptCount() == 0)
    }

    @Test
    func rankingRefreshGlobalSweepRemainsDueUntilReconciliationCompletes() async {
        let scheduler = OpenASOMCPRankingRefreshScheduler(globalSweepInterval: 2)

        let abandonedDuePlan = await scheduler.makeReconciliationPlan()
        #expect(abandonedDuePlan.includesGlobalSweep)
        let concurrentPlan = await scheduler.makeReconciliationPlan()
        #expect(!concurrentPlan.includesGlobalSweep)

        await scheduler.abandonGlobalSweep(abandonedDuePlan.globalSweepToken)
        let retriedDuePlan = await scheduler.makeReconciliationPlan()
        #expect(retriedDuePlan.includesGlobalSweep)
        #expect(retriedDuePlan.globalSweepToken == abandonedDuePlan.globalSweepToken)

        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [],
            activeGlobalIdentityKeys: [],
            globalSweepToken: retriedDuePlan.globalSweepToken,
            attemptsBefore: retriedDuePlan.attemptsBefore
        )
        let afterCompletion = await scheduler.makeReconciliationPlan()
        #expect(!afterCompletion.includesGlobalSweep)

        let secondGeneration = await scheduler.makeReconciliationPlan()
        #expect(secondGeneration.includesGlobalSweep)
        #expect(secondGeneration.globalSweepToken != retriedDuePlan.globalSweepToken)
        await scheduler.reconcile(
            appStoreID: 123,
            activeAppIdentityKeys: [],
            activeGlobalIdentityKeys: [],
            globalSweepToken: retriedDuePlan.globalSweepToken,
            attemptsBefore: retriedDuePlan.attemptsBefore
        )
        await scheduler.abandonGlobalSweep(secondGeneration.globalSweepToken)
        let secondGenerationRetry = await scheduler.makeReconciliationPlan()
        #expect(secondGenerationRetry.globalSweepToken == secondGeneration.globalSweepToken)
    }

    @Test
    func cancelledRankingRefreshKeepsReservedAttemptRotationAndDoesNotPersistFailure() async throws {
        let rankingProvider = CancellationAwareMCPRankingProvider()
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["alpha", "beta", "gamma"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let cancelledRefresh = Task {
            try await context.service.refreshKeywordRankings(
                appStoreID: 123,
                storefronts: ["us"],
                platform: "iphone",
                limit: 2
            )
        }
        await rankingProvider.waitUntilFirstSearchStarts()
        cancelledRefresh.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await cancelledRefresh.value
        }

        let tracksAfterCancellation = try context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        #expect(tracksAfterCancellation.allSatisfy { $0.lastRefreshAt == nil })
        let statusesAfterCancellation = try TrackedKeywordRefreshStatusStore.snapshots(
            for: tracksAfterCancellation.map(\.identityKey),
            in: context.modelContext
        )
        #expect(statusesAfterCancellation.isEmpty)
        let attemptsAfterCancellation = try ModelContext(context.container).fetch(
            FetchDescriptor<TrackedAppKeywordRefreshAttempt>()
        )
        // The reservation is persisted atomically before provider I/O, so beta
        // rotates even though cancellation prevents its individual search.
        #expect(Set(attemptsAfterCancellation.map(\.trackIdentityKey)) == Set([
            "123::alpha::us::iphone",
            "123::beta::us::iphone",
        ]))

        let retry = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            limit: 1
        )
        #expect(retry.summary.refreshed == 1)
        #expect(await rankingProvider.searchedKeysSnapshot() == [
            rankingQueryKey("alpha"),
            rankingQueryKey("gamma"),
        ])
    }

    @Test
    func keywordRefreshResultDecodesLegacyPayloadAndOmitsEmptyNotes() throws {
        let legacyPayload = Data("""
        {
          "summary": {"inserted":0,"updated":0,"skipped":0,"refreshed":0,"failed":0},
          "outcomes": []
        }
        """.utf8)

        let decoded = try JSONDecoder().decode(OpenASOMCPKeywordRefreshResult.self, from: legacyPayload)
        #expect(decoded.notes.isEmpty)

        let reencoded = try JSONEncoder().encode(decoded)
        let object = try #require(JSONSerialization.jsonObject(with: reencoded) as? [String: Any])
        #expect(object["notes"] == nil)
    }

    @Test
    func refreshKeywordRankingsIsIdempotentAndPrunesStaleTopResults() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback)
        ])
        let context = try MCPTestContext(rankingProvider: rankingProvider)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )

        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )
        await rankingProvider.setPage(SearchRankingPage(items: [
            makeRankingItem(position: 1, appStoreID: 789, name: "Macro AI", ratingCount: 100_000),
            makeRankingItem(position: 3, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
        ], source: .iTunesFallback), for: "calorie tracker::us::iphone")
        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        let snapshots = try context.modelContext.fetch(FetchDescriptor<TrackedKeywordDailyRanking>())
        let snapshot = try #require(snapshots.first)
        #expect(snapshot.rank == 3)
        #expect(snapshot.topResults.isEmpty)
        #expect(try context.modelContext.fetchCount(
            FetchDescriptor<TrackedKeywordRankedResult>()
        ) == 0)
        #expect(try context.modelContext.fetchCount(
            FetchDescriptor<TrackedRankingCrawlLink>()
        ) == 1)

        let crawls = try context.modelContext.fetch(FetchDescriptor<RankingCrawlRecord>())
        let crawl = try #require(crawls.first)
        #expect(try storedRankedApps(of: [crawl], in: context.modelContext).map(\.appStoreID).sorted() == [123, 789])
    }

    @Test
    func refreshKeywordMetricsReportsOfficialAuthorizationFailurePerTrack() async throws {
        let resolver = StubMCPAppResolver(resolvedApps: [
            123: makeResolvedApp(appStoreID: 123, name: "Cal AI")
        ])
        let credentials = AppleAdsCredentials(
            clientID: "SEARCHADS.mcp-service-fixture",
            teamID: "fixture-team",
            keyID: "fixture-key",
            privateKey: "fixture-private-key",
            orgID: "fixture-org",
            adAccountID: "123"
        )
        let context = try MCPTestContext(
            resolver: resolver,
            includeKeywordMetricsService: true,
            appleAdsPlatformAPI: FailingSearchPopularityAPI(
                error: .providerUnavailable("Apple Ads Platform API authorization failed.")
            ),
            appleAdsCredentials: credentials
        )
        _ = try await context.service.addTrackedApp(appStoreID: 123, storefront: "us")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker", "macro tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let metricsRefresh = try await context.service.refreshKeywordMetrics(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(metricsRefresh.summary.updated == 2)
        #expect(metricsRefresh.summary.skipped == 0)
        #expect(metricsRefresh.summary.refreshed == 0)
        #expect(metricsRefresh.summary.failed == 2)
        #expect(metricsRefresh.outcomes.count == 2)
        #expect(metricsRefresh.outcomes.allSatisfy {
            $0.error?.message
                == "Popularity failed to fetch. Apple Ads Platform API authorization failed."
        })
        #expect(metricsRefresh.batchSummary == nil)
    }

    @Test
    func refreshKeywordMetricsUsesFreshCachedPopularityWithoutPlatformCredentials() async throws {
        let resolver = StubMCPAppResolver(resolvedApps: [
            123: makeResolvedApp(appStoreID: 123, name: "Cal AI")
        ])
        let requestCount = Mutex(0)
        let context = try MCPTestContext(
            resolver: resolver,
            includeKeywordMetricsService: true,
            httpHandler: { request in
                requestCount.withLock { $0 += 1 }
                Issue.record("Unexpected Apple Ads request to \(request.url?.absoluteString ?? "unknown URL")")
                throw OpenASOError.providerUnavailable("Unexpected request")
            }
        )
        _ = try await context.service.addTrackedApp(appStoreID: 123, storefront: "us")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )
        let track = try #require(
            try context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>()).first
        )
        context.modelContext.insert(
            KeywordDailyMetric(
                queryKey: track.queryKey,
                keyword: track.term,
                storefront: track.storefront,
                platform: track.platform,
                popularityScore: 42,
                difficultyScore: nil,
                source: .appleAdsPopularity,
                updatedAt: .now,
                notes: "Fresh cached popularity"
            )
        )
        try context.modelContext.save()
        let metricsRefresh = try await context.service.refreshKeywordMetrics(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(requestCount.withLock { $0 } == 0)
        #expect(metricsRefresh.summary.updated == 1)
        #expect(metricsRefresh.summary.skipped == 0)
        #expect(metricsRefresh.summary.refreshed == 1)
        #expect(metricsRefresh.summary.failed == 0)
        #expect(metricsRefresh.outcomes.first?.track.popularityScore == 42)
        #expect(metricsRefresh.outcomes.first?.error == nil)
        #expect(metricsRefresh.batchSummary == nil)
    }

    @Test
    func refreshKeywordMetricsSkipsPopularityWithoutAppleAds() async throws {
        let resolver = StubMCPAppResolver(resolvedApps: [
            123: makeResolvedApp(appStoreID: 123, name: "Cal AI")
        ])
        let context = try MCPTestContext(
            resolver: resolver,
            includeKeywordMetricsService: true,
            httpHandler: { request in
                Issue.record("Unexpected Apple Ads request to \(request.url?.absoluteString ?? "unknown URL")")
                throw OpenASOError.providerUnavailable("Unexpected request")
            }
        )
        _ = try await context.service.addTrackedApp(appStoreID: 123, storefront: "us")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )

        let metricsRefresh = try await context.service.refreshKeywordMetrics(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(metricsRefresh.summary.failed == 0)
        #expect(metricsRefresh.summary.refreshed == 0)
        #expect(metricsRefresh.summary.skipped == 1)
        #expect(metricsRefresh.outcomes.first?.track.popularityScore == nil)
        #expect(metricsRefresh.outcomes.first?.error == nil)
        #expect(metricsRefresh.notes.first?.contains("Apple Ads is not connected") == true)
    }

    @Test
    func refreshKeywordMetricsDoesNotReportStaleRankingStatusAsPopularityFailure() async throws {
        let context = try MCPTestContext(includeKeywordMetricsService: true)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )
        let tracks = try context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        let track = try #require(tracks.first)
        try TrackedKeywordRefreshStatusStore.set(
            "Ranking failed to refresh. Network request failed.",
            domain: .ranking,
            for: track,
            in: context.modelContext
        )
        context.modelContext.insert(KeywordDailyMetric(
            queryKey: track.queryKey,
            keyword: track.term,
            storefront: track.storefront,
            platform: track.platform,
            popularityScore: 42,
            difficultyScore: nil,
            source: .appleAdsPopularity,
            updatedAt: Date()
        ))
        try context.modelContext.save()

        let metricsRefresh = try await context.service.refreshKeywordMetrics(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )

        #expect(metricsRefresh.summary.failed == 0)
        #expect(metricsRefresh.outcomes.first?.error == nil)
        #expect(metricsRefresh.outcomes.first?.track.rankingStatusMessage?.contains("Ranking failed") == true)
        #expect(metricsRefresh.outcomes.first?.track.popularityStatusMessage == nil)
        #expect(metricsRefresh.outcomes.first?.track.statusMessage?.contains("Ranking failed") == true)
        #expect(metricsRefresh.outcomes.first?.track.popularityScore == 42)
    }

    @Test
    func refreshKeywordMetricsClearsResolvedPopularityFailureOnFreshnessSkip() async throws {
        let context = try MCPTestContext(includeKeywordMetricsService: true)
        try context.insertTrackedApp(appStoreID: 123, name: "Cal AI")
        _ = try await context.service.addKeywords(
            appStoreID: 123,
            keywords: ["calorie tracker"],
            storefronts: ["us"],
            platform: "iphone"
        )
        let tracks = try context.modelContext.fetch(FetchDescriptor<TrackedAppKeyword>())
        let track = try #require(tracks.first)
        track.statusMessage = "Popularity failed to fetch. Connect an Apple Ads web session in Settings."
        context.modelContext.insert(
            KeywordDailyMetric(
                queryKey: track.queryKey,
                keyword: track.term,
                storefront: track.storefront,
                platform: track.platform,
                popularityScore: 42,
                difficultyScore: nil,
                source: .appleAdsPopularity,
                updatedAt: .now
            )
        )
        try context.modelContext.save()

        let metricsRefresh = try await context.service.refreshKeywordMetrics(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone"
        )
        let persistedStatusMessage = try await context.backgroundModelStore.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedAppKeyword>()).first?.statusMessage
        }

        #expect(metricsRefresh.summary.failed == 0)
        #expect(metricsRefresh.outcomes.first?.error == nil)
        #expect(metricsRefresh.outcomes.first?.track.statusMessage == nil)
        #expect(metricsRefresh.outcomes.first?.track.popularityScore == 42)
        #expect(persistedStatusMessage == nil)
    }

    @Test
    func derivedCompetitorsCanRefreshBoundedReviewsAndExportScreenshots() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "calorie tracker::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 456, name: "MyFitnessPal", ratingCount: 3_000_000),
                makeRankingItem(position: 2, appStoreID: 123, name: "Cal AI", ratingCount: 50_000)
            ], source: .iTunesFallback)
        ])
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("openaso-mcp-screenshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let context = try MCPTestContext(
            rankingProvider: rankingProvider,
            includeReviewService: true,
            screenshotDataProvider: { url in
                (imageBytes, makeHTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    headerFields: ["Content-Type": "image/png"]
                ))
            },
            httpHandler: { request in
                let url = request.url!
                if url.absoluteString.contains("/rss/customerreviews/") {
                    return (makeReviewsFeed(reviewCount: 2), makeHTTPURLResponse(url: url, statusCode: 200))
                }
                return (Data(), makeHTTPURLResponse(url: url, statusCode: 200))
            }
        )
        let storeApp = try context.insertTrackedApp(appStoreID: 123, name: "Cal AI").storeApp
        try context.insertMetadata(
            for: storeApp,
            storefront: "us",
            description: "AI calorie tracker with photo meal scanning, calorie tracking, and nutrition plans."
        )

        _ = try await context.service.discoverKeywordLandscape(
            appStoreID: 123,
            storefronts: ["us"],
            keywordLimit: 5,
            competitorLimit: 3,
            includeReviews: false
        )

        let reviewRefresh = try await context.service.refreshCompetitorReviews(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            competitorLimit: 3,
            reviewsPerStorefront: 1
        )

        #expect(reviewRefresh.reviewLimitPerStorefront == 1)
        #expect(reviewRefresh.summary.refreshed == 1)
        #expect(reviewRefresh.summary.inserted == 1)

        let reviews = try await context.service.listReviews(
            appStoreID: 456,
            storefronts: ["us"],
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(reviews.total == 1)
        #expect(reviews.items.first?.title == "Review 1")

        let screenshotExport = try await context.service.exportCompetitorScreenshots(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            competitorLimit: 3,
            destinationDirectoryPath: destination.path
        )

        #expect(screenshotExport.summary.refreshed == 1)
        #expect(screenshotExport.exports.first?.completed.count == 1)
        let exportedPath = try #require(screenshotExport.exports.first?.completed.first?.filePath)
        #expect(FileManager.default.fileExists(atPath: exportedPath))
        #expect(screenshotExport.notes.contains { $0.contains("agent-side visual analysis") })
    }

    @Test
    func exportCompetitorScreenshotsReturnsPartialFailuresWhenCatalogMetadataIsMissing() async throws {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("openaso-mcp-partial-screenshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let context = try MCPTestContext(screenshotDataProvider: { url in
            (imageBytes, makeHTTPURLResponse(
                url: url,
                statusCode: 200,
                headerFields: ["Content-Type": "image/png"]
            ))
        })
        let target = try context.insertTrackedApp(appStoreID: 100, name: "Target").storeApp
        let exportableCompetitor = try context.insertStoreApp(appStoreID: 456, name: "Exportable")
        try context.insertScreenshots(for: exportableCompetitor)
        let track = try context.insertKeyword("calorie tracker", trackedApp: target, storefront: "us")
        try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-01T10:00:00Z"),
            rows: [
                RankingRow(position: 1, appStoreID: 789, name: "Missing Metadata"),
                RankingRow(position: 2, appStoreID: 456, name: "Exportable"),
                RankingRow(position: 3, appStoreID: 100, name: "Target")
            ]
        )

        let result = try await context.service.exportCompetitorScreenshots(
            appStoreID: 100,
            storefronts: ["us"],
            platform: "iphone",
            competitorLimit: 2,
            destinationDirectoryPath: destination.path
        )

        #expect(result.competitors.map(\.appStoreID) == ["789", "456"])
        #expect(result.summary.refreshed == 2)
        #expect(result.summary.failed == 1)
        #expect(result.exports.count == 1)
        #expect(result.exports.first?.completed.count == 2)
        #expect(result.failures.first?.competitor.appStoreID == "789")
        #expect(result.failures.first?.error.code == "app_not_found")
    }

    @Test
    func competitorLandscapeExportsScreenshotsAndRefreshesReviewsForMultipleAppsWithLimit500() async throws {
        let rankingProvider = StubMCPRankingProvider(pages: [
            "task manager::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 200, name: "Todoist", ratingCount: 850_000),
                makeRankingItem(position: 2, appStoreID: 100, name: "Notion", ratingCount: 320_000),
                makeRankingItem(position: 3, appStoreID: 300, name: "Trello", ratingCount: 420_000),
                makeRankingItem(position: 4, appStoreID: 400, name: "Asana", ratingCount: 1_200_000)
            ], source: .iTunesFallback),
            "project management::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 300, name: "Trello", ratingCount: 420_000),
                makeRankingItem(position: 2, appStoreID: 200, name: "Todoist", ratingCount: 850_000),
                makeRankingItem(position: 3, appStoreID: 100, name: "Notion", ratingCount: 320_000)
            ], source: .iTunesFallback),
            "kanban board::us::iphone": SearchRankingPage(items: [
                makeRankingItem(position: 1, appStoreID: 200, name: "Todoist", ratingCount: 850_000),
                makeRankingItem(position: 2, appStoreID: 300, name: "Trello", ratingCount: 420_000),
                makeRankingItem(position: 5, appStoreID: 100, name: "Notion", ratingCount: 320_000)
            ], source: .iTunesFallback)
        ])
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("openaso-mcp-multi-competitor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let imageBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let context = try MCPTestContext(
            rankingProvider: rankingProvider,
            includeReviewService: true,
            screenshotDataProvider: { url in
                (imageBytes, makeHTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    headerFields: ["Content-Type": "image/png"]
                ))
            },
            httpHandler: { request in
                let url = request.url!
                if url.absoluteString.contains("/rss/customerreviews/") {
                    return (makeReviewsFeed(reviewCount: 650), makeHTTPURLResponse(url: url, statusCode: 200))
                }
                return (Data(), makeHTTPURLResponse(url: url, statusCode: 200))
            }
        )
        try context.insertTrackedApp(appStoreID: 100, name: "Notion")
        _ = try await context.service.addKeywords(
            appStoreID: 100,
            keywords: ["task manager", "project management", "kanban board"],
            storefronts: ["us"],
            platform: "iphone"
        )
        _ = try await context.service.refreshKeywordRankings(
            appStoreID: 100,
            storefronts: ["us"],
            platform: "iphone"
        )

        let competitors = try await context.service.listCompetitors(
            appStoreID: 100,
            storefronts: ["us"],
            platform: "iphone",
            limit: 3
        )

        #expect(Array(competitors.map(\.appStoreID).prefix(2)) == ["200", "300"])
        #expect(competitors[0].sharedKeywordCount == 3)
        #expect(competitors[1].sharedKeywordCount == 3)
        #expect(competitors[0].evidence.map(\.keyword).contains("kanban board"))

        let screenshotExport = try await context.service.exportCompetitorScreenshots(
            appStoreID: 100,
            storefronts: ["us"],
            platform: "iphone",
            competitorLimit: 2,
            destinationDirectoryPath: destination.path
        )

        #expect(screenshotExport.competitors.map(\.appStoreID) == ["200", "300"])
        #expect(screenshotExport.summary.refreshed == 2)
        #expect(screenshotExport.exports.count == 2)
        #expect(screenshotExport.exports.allSatisfy { $0.completed.count == 1 })
        for export in screenshotExport.exports {
            let filePath = try #require(export.completed.first?.filePath)
            #expect(FileManager.default.fileExists(atPath: filePath))
        }

        let reviewRefresh = try await context.service.refreshCompetitorReviews(
            appStoreID: 100,
            storefronts: ["us"],
            platform: "iphone",
            competitorLimit: 2,
            reviewsPerStorefront: 999
        )

        #expect(reviewRefresh.competitors.map(\.appStoreID) == ["200", "300"])
        #expect(reviewRefresh.reviewLimitPerStorefront == 500)
        #expect(reviewRefresh.summary.refreshed == 1_000)
        #expect(reviewRefresh.summary.inserted == 1_000)
        #expect(reviewRefresh.outcomes.allSatisfy { $0.fetchedReviews == 500 && $0.storedReviews == 500 })
        #expect(reviewRefresh.notes.contains { $0.contains("praise, complaints, feature requests") })

        let todoistReviews = try await context.service.listReviews(
            appStoreID: 200,
            storefronts: ["us"],
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        let trelloReviews = try await context.service.listReviews(
            appStoreID: 300,
            storefronts: ["us"],
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )

        #expect(todoistReviews.total == 500)
        #expect(trelloReviews.total == 500)
        #expect(todoistReviews.items.first?.content.contains("Feature request") == true)
    }

    @Test
    func overviewCapsVerboseStorefrontRatingsAndCompetitorEvidence() async throws {
        let context = try MCPTestContext()
        let service = context.service
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertVerboseMetadataAndRatings(for: target)
        let competitor = try context.insertStoreApp(appStoreID: 456, name: "Structured", sellerName: "Structured GmbH")

        for index in 0..<12 {
            let track = try context.insertKeyword("focus \(index)", trackedApp: target, storefront: "us")
            try context.insertRankingCrawl(
                keyword: track.term,
                query: track.query,
                storefront: "us",
                observedAt: isoDate("2026-05-01T10:00:00Z"),
                rows: [
                    RankingRow(position: 1, appStoreID: competitor.appStoreID, name: competitor.name),
                    RankingRow(position: 2, appStoreID: target.appStoreID, name: target.name)
                ]
            )
        }

        let overview = try await service.getAppOverview(appStoreID: 123)

        #expect(overview.storefrontMetadata.count == 8)
        #expect(overview.ratings.count == 25)
        #expect(overview.storefrontMetadata.allSatisfy { ($0.descriptionText?.count ?? 0) <= 1_200 })
        #expect(overview.storefrontMetadata.allSatisfy { ($0.releaseNotes?.count ?? 0) <= 800 })
        #expect(overview.topCompetitors.first?.sharedKeywordCount == 12)
        #expect(overview.topCompetitors.first?.evidence.count == 8)
    }

    @Test
    func keywordRankingHistoryIsAppScopedFilteredAndPreservesStoredFailureEvidence() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let other = try context.insertTrackedApp(appStoreID: 999, name: "Other Timer").storeApp
        let targetUS = try context.insertKeyword(
            "Focus Timer",
            trackedApp: target,
            storefront: "us"
        )
        let targetGB = try context.insertKeyword(
            "Focus Timer",
            trackedApp: target,
            storefront: "gb"
        )
        let targetIPad = try context.insertKeyword(
            "Focus Timer",
            trackedApp: target,
            storefront: "us",
            platform: .ipad
        )
        let otherUS = try context.insertKeyword(
            "Focus Timer",
            trackedApp: other,
            storefront: "us"
        )

        let successful = try context.insertDailyRanking(
            track: targetUS,
            rank: 4,
            resultCount: 50,
            searchedAt: isoDate("2026-05-05T10:00:00Z"),
            source: .iTunesFallback,
            rows: [
                RankingRow(position: 3, appStoreID: 300, name: "Third"),
                RankingRow(position: 1, appStoreID: 100, name: "First"),
                RankingRow(position: 2, appStoreID: 200, name: "Second")
            ]
        )
        try context.insertRankingCrawl(
            keyword: targetUS.term,
            query: targetUS.query,
            storefront: targetUS.storefront,
            observedAt: successful.searchedAt,
            source: successful.source,
            resultCount: successful.resultCount,
            rows: [
                RankingRow(position: 4, appStoreID: 400, name: "Fourth"),
                RankingRow(position: 3, appStoreID: 300, name: "Third"),
                RankingRow(position: 1, appStoreID: 100, name: "First"),
                RankingRow(position: 2, appStoreID: 200, name: "Second")
            ]
        )
        let failed = try context.insertDailyRanking(
            track: targetUS,
            rank: nil,
            resultCount: 0,
            searchedAt: isoDate("2026-05-06T10:00:00Z"),
            source: .appStoreWeb,
            errorMessage: "Stored provider timeout"
        )
        try context.insertDailyRanking(
            track: targetGB,
            rank: 8,
            resultCount: 25,
            searchedAt: isoDate("2026-05-06T11:00:00Z")
        )
        try context.insertDailyRanking(
            track: targetIPad,
            rank: 2,
            resultCount: 25,
            searchedAt: isoDate("2026-05-06T12:00:00Z")
        )
        try context.insertDailyRanking(
            track: otherUS,
            rank: 1,
            resultCount: 25,
            searchedAt: isoDate("2026-05-06T13:00:00Z")
        )

        let page = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            storefronts: [" US "],
            platform: "IPHONE",
            keyword: " focus timer ",
            trackIdentityKey: " \(targetUS.identityKey.uppercased()) ",
            queryKey: " \(targetUS.queryKey.uppercased()) ",
            dateFrom: isoDate("2026-05-05T00:00:00Z"),
            dateTo: isoDate("2026-05-06T23:59:59Z"),
            resultLimit: 2,
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )

        #expect(page.total == 2)
        #expect(page.nextCursor == nil)
        #expect(page.items.map(\.snapshotKey) == [failed.snapshotKey, successful.snapshotKey])
        #expect(page.items.allSatisfy { $0.appStoreID == "123" })
        #expect(page.items.allSatisfy { $0.trackIdentityKey == targetUS.identityKey })

        let failedDTO = try #require(page.items.first)
        #expect(failedDTO.rank == nil)
        #expect(failedDTO.resultCount == 0)
        #expect(failedDTO.errorMessage == "Stored provider timeout")
        #expect(failedDTO.source == RankingSource.appStoreWeb.rawValue)
        #expect(failedDTO.rankedAppsAvailableCount == 0)
        #expect(!failedDTO.rankedAppsTruncated)

        let successfulDTO = try #require(page.items.last)
        #expect(successfulDTO.rank == 4)
        #expect(successfulDTO.source == RankingSource.iTunesFallback.rawValue)
        #expect(successfulDTO.rankedApps.map(\.position) == [1, 2])
        #expect(successfulDTO.rankedApps.map(\.appStoreID) == ["100", "200"])
        #expect(successfulDTO.rankedAppsAvailableCount == 3)
        #expect(successfulDTO.rankedAppsTruncated)
    }

    @Test
    func keywordRankingHistoryKeysetPaginationRemainsStableWhenNewerDataIsInserted() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let track = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        let tiedAppStoreWeb = try context.insertDailyRanking(
            track: track,
            rank: 1,
            resultCount: 10,
            searchedAt: isoDate("2026-05-05T10:00:00Z"),
            source: .appStoreWeb
        )
        let tiedITunes = try context.insertDailyRanking(
            track: track,
            rank: 2,
            resultCount: 10,
            searchedAt: isoDate("2026-05-05T10:00:00Z"),
            source: .iTunesFallback
        )
        let old = try context.insertDailyRanking(
            track: track,
            rank: 3,
            resultCount: 10,
            searchedAt: isoDate("2026-05-04T10:00:00Z"),
            source: .iTunesFallback
        )
        let tiedKeys = [tiedAppStoreWeb.snapshotKey, tiedITunes.snapshotKey].sorted()

        let first = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            resultLimit: 1,
            page: OpenASOMCPPageRequest(limit: 1, cursor: nil)
        )
        #expect(first.items.map(\.snapshotKey) == [tiedKeys[0]])
        #expect(first.total == 3)
        let firstCursor = try #require(first.nextCursor)

        let insertedAfterFirstPage = try context.insertDailyRanking(
            track: track,
            rank: 4,
            resultCount: 10,
            searchedAt: isoDate("2026-05-06T10:00:00Z"),
            source: .iTunesFallback
        )

        let second = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            resultLimit: 1,
            page: OpenASOMCPPageRequest(limit: 1, cursor: firstCursor)
        )
        #expect(second.items.map(\.snapshotKey) == [tiedKeys[1]])
        #expect(second.total == 4)
        let secondCursor = try #require(second.nextCursor)

        let third = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            resultLimit: 1,
            page: OpenASOMCPPageRequest(limit: 1, cursor: secondCursor)
        )
        #expect(third.items.map(\.snapshotKey) == [old.snapshotKey])
        #expect(third.nextCursor == nil)

        let traversedKeys = first.items.map(\.snapshotKey)
            + second.items.map(\.snapshotKey)
            + third.items.map(\.snapshotKey)
        #expect(Set(traversedKeys).count == 3)
        #expect(!traversedKeys.contains(insertedAfterFirstPage.snapshotKey))
    }

    @Test
    func keywordRankingHistoryBoundsParentAndNestedRowsAcrossReducedPages() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        try context.insertRankingHistoryBudgetFixtures(
            trackedApp: target,
            parentCount: 51,
            rankedAppCount: 10
        )

        let first = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            resultLimit: 10,
            page: OpenASOMCPPageRequest(limit: 200, cursor: nil)
        )

        #expect(first.total == 51)
        #expect(first.items.count == 50)
        #expect(first.items.allSatisfy { $0.rankedApps.count == 10 })
        #expect(first.items.reduce(0) { $0 + $1.rankedApps.count } == 500)
        let cursor = try #require(first.nextCursor)

        let second = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            resultLimit: 10,
            page: OpenASOMCPPageRequest(limit: 200, cursor: cursor)
        )
        #expect(second.total == 51)
        #expect(second.items.count == 1)
        #expect(second.items.first?.rankedApps.count == 10)
        #expect(second.nextCursor == nil)
    }

    @Test
    func keywordRankingResultsOnlyExposeQueriesTrackedByRequestedApp() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let other = try context.insertTrackedApp(appStoreID: 999, name: "Private App").storeApp
        let targetTrack = try context.insertKeyword(
            "focus timer",
            trackedApp: target,
            storefront: "us"
        )
        let privateTrack = try context.insertKeyword(
            "private keyword",
            trackedApp: other,
            storefront: "us"
        )
        let targetRows = (1...102).reversed().map { position in
            RankingRow(
                position: position,
                appStoreID: Int64(position),
                name: "Ranked App \(position)"
            )
        }
        let targetCrawl = try context.insertRankingCrawl(
            keyword: targetTrack.term,
            query: targetTrack.query,
            storefront: "us",
            observedAt: isoDate("2026-05-05T10:15:00Z"),
            source: .appStoreWeb,
            resultCount: 88,
            submissionCount: 3,
            winningCount: 2,
            confidence: "high",
            rows: targetRows
        )
        try context.insertRankingCrawl(
            keyword: privateTrack.term,
            query: privateTrack.query,
            storefront: "us",
            observedAt: isoDate("2026-05-06T10:15:00Z"),
            rows: [RankingRow(position: 1, appStoreID: 999, name: "Private App")]
        )

        let page = try await context.service.listKeywordRankingResults(
            appStoreID: 123,
            storefronts: ["us"],
            platform: "iphone",
            keyword: "FOCUS TIMER",
            trackIdentityKey: targetTrack.identityKey,
            queryKey: targetTrack.queryKey,
            dateFrom: isoDate("2026-05-05T00:00:00Z"),
            dateTo: isoDate("2026-05-05T23:59:59Z"),
            resultLimit: 2,
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )

        #expect(page.total == 1)
        let result = try #require(page.items.first)
        #expect(result.observationKey == targetCrawl.observationKey)
        #expect(result.queryKey == targetTrack.queryKey)
        #expect(result.keyword == "focus timer")
        #expect(result.source == RankingSource.appStoreWeb.rawValue)
        #expect(result.resultCount == 88)
        #expect(result.submissionCount == 3)
        #expect(result.winningCount == 2)
        #expect(result.confidence == "high")
        #expect(result.observedHour == RankingCrawlRecord.utcHourBucket(for: result.observedAt))
        #expect(result.rankedApps.map(\.position) == [1, 2])
        #expect(result.rankedApps.map(\.appStoreID) == ["1", "2"])
        #expect(result.rankedAppsAvailableCount == 102)
        #expect(result.rankedAppsTruncated)
        #expect(!page.items.contains { $0.queryKey == privateTrack.queryKey })

        let maximumCappedPage = try await context.service.listKeywordRankingResults(
            appStoreID: 123,
            trackIdentityKey: targetTrack.identityKey,
            resultLimit: 10_000,
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(maximumCappedPage.items.first?.rankedApps.count == 100)
        #expect(maximumCappedPage.items.first?.rankedAppsAvailableCount == 102)
        #expect(maximumCappedPage.items.first?.rankedAppsTruncated == true)

        let otherPage = try await context.service.listKeywordRankingResults(
            appStoreID: 999,
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(otherPage.items.map(\.queryKey) == [privateTrack.queryKey])
    }

    @Test
    func rankingResultKeysetPaginationRemainsStableWhenNewerDataIsInserted() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let track = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        let tiedAppStoreWeb = try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-05T10:00:00Z"),
            source: .appStoreWeb,
            rows: [RankingRow(position: 1, appStoreID: 100, name: "First")]
        )
        let tiedITunes = try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-05T10:00:00Z"),
            source: .iTunesFallback,
            rows: [RankingRow(position: 1, appStoreID: 200, name: "Second")]
        )
        let old = try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-04T10:00:00Z"),
            source: .iTunesFallback,
            rows: [RankingRow(position: 1, appStoreID: 300, name: "Old")]
        )
        let tiedKeys = [tiedAppStoreWeb.observationKey, tiedITunes.observationKey].sorted()

        let first = try await context.service.listKeywordRankingResults(
            appStoreID: 123,
            resultLimit: 1,
            page: OpenASOMCPPageRequest(limit: 1, cursor: nil)
        )
        #expect(first.items.map(\.observationKey) == [tiedKeys[0]])
        #expect(first.total == 3)
        let firstCursor = try #require(first.nextCursor)

        let insertedAfterFirstPage = try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-06T10:00:00Z"),
            source: .iTunesFallback,
            rows: [RankingRow(position: 1, appStoreID: 400, name: "New")]
        )

        let second = try await context.service.listKeywordRankingResults(
            appStoreID: 123,
            resultLimit: 1,
            page: OpenASOMCPPageRequest(limit: 1, cursor: firstCursor)
        )
        #expect(second.items.map(\.observationKey) == [tiedKeys[1]])
        #expect(second.total == 4)
        let secondCursor = try #require(second.nextCursor)

        let third = try await context.service.listKeywordRankingResults(
            appStoreID: 123,
            resultLimit: 1,
            page: OpenASOMCPPageRequest(limit: 1, cursor: secondCursor)
        )
        #expect(third.items.map(\.observationKey) == [old.observationKey])
        #expect(third.nextCursor == nil)

        let traversedKeys = first.items.map(\.observationKey)
            + second.items.map(\.observationKey)
            + third.items.map(\.observationKey)
        #expect(Set(traversedKeys).count == 3)
        #expect(!traversedKeys.contains(insertedAfterFirstPage.observationKey))
    }

    @Test
    func ratingHistoryIsAppScopedFilteredAndKeysetPaginated() async throws {
        let context = try MCPTestContext()
        let target = try context.insertStoreApp(appStoreID: 123, name: "Focus Timer")
        let other = try context.insertStoreApp(appStoreID: 999, name: "Other Timer")
        let tiedGB = try context.insertRatingSnapshot(
            for: target,
            storefront: "gb",
            ratingDate: "2026-05-05",
            observedAt: isoDate("2026-05-05T10:00:00Z"),
            ratingCount: 80,
            averageRating: 4.1
        )
        let tiedUS = try context.insertRatingSnapshot(
            for: target,
            storefront: "us",
            ratingDate: "2026-05-05",
            observedAt: isoDate("2026-05-05T10:00:00Z"),
            ratingCount: 100,
            averageRating: 4.6,
            oneStarRatingCount: 1,
            twoStarRatingCount: 2,
            threeStarRatingCount: 3,
            fourStarRatingCount: 14,
            fiveStarRatingCount: 80,
            submissionCount: 4,
            winningCount: 3,
            confidence: "medium",
            source: .iTunesSearch
        )
        let oldUS = try context.insertRatingSnapshot(
            for: target,
            storefront: "us",
            ratingDate: "2026-05-04",
            observedAt: isoDate("2026-05-04T10:00:00Z"),
            ratingCount: 90,
            averageRating: 4.5
        )
        try context.insertRatingSnapshot(
            for: other,
            storefront: "us",
            ratingDate: "2026-05-06",
            observedAt: isoDate("2026-05-06T10:00:00Z"),
            ratingCount: 500,
            averageRating: 5
        )
        let tiedKeys = [tiedGB.identityKey, tiedUS.identityKey].sorted()
        let oldUSKey = oldUS.identityKey

        let first = try await context.service.listRatingHistory(
            appStoreID: 123,
            page: OpenASOMCPPageRequest(limit: 1, cursor: nil)
        )
        #expect(first.items.map(\.identityKey) == [tiedKeys[0]])
        #expect(first.total == 3)
        let firstCursor = try #require(first.nextCursor)

        let insertedAfterFirstPage = try context.insertRatingSnapshot(
            for: target,
            storefront: "us",
            ratingDate: "2026-05-06",
            observedAt: isoDate("2026-05-06T10:00:00Z"),
            ratingCount: 110,
            averageRating: 4.7
        )
        let second = try await context.service.listRatingHistory(
            appStoreID: 123,
            page: OpenASOMCPPageRequest(limit: 1, cursor: firstCursor)
        )
        #expect(second.items.map(\.identityKey) == [tiedKeys[1]])
        let secondCursor = try #require(second.nextCursor)
        let third = try await context.service.listRatingHistory(
            appStoreID: 123,
            page: OpenASOMCPPageRequest(limit: 1, cursor: secondCursor)
        )
        #expect(third.items.map(\.identityKey) == [oldUSKey])
        #expect(third.nextCursor == nil)
        #expect(![first, second, third].flatMap(\.items).contains {
            $0.identityKey == insertedAfterFirstPage.identityKey
        })

        let filtered = try await context.service.listRatingHistory(
            appStoreID: 123,
            storefronts: [" US "],
            dateFrom: isoDate("2026-05-05T00:00:00Z"),
            dateTo: isoDate("2026-05-05T23:59:59Z"),
            page: OpenASOMCPPageRequest(limit: 10, cursor: nil)
        )
        #expect(filtered.total == 1)
        let rating = try #require(filtered.items.first)
        #expect(rating.identityKey == tiedUS.identityKey)
        #expect(rating.appStoreID == "123")
        #expect(rating.storefront == "us")
        #expect(rating.ratingDate == "2026-05-05")
        #expect(rating.ratingCount == 100)
        #expect(rating.averageRating == 4.6)
        #expect(rating.oneStarRatingCount == 1)
        #expect(rating.twoStarRatingCount == 2)
        #expect(rating.threeStarRatingCount == 3)
        #expect(rating.fourStarRatingCount == 14)
        #expect(rating.fiveStarRatingCount == 80)
        #expect(rating.submissionCount == 4)
        #expect(rating.winningCount == 3)
        #expect(rating.confidence == "medium")
        #expect(rating.source == AppStorefrontSource.iTunesSearch.rawValue)
    }

    @Test
    func historyToolsRejectMalformedCrossToolAndScopeMismatchedCursors() async throws {
        let context = try MCPTestContext()
        let target = try context.insertTrackedApp(appStoreID: 123, name: "Focus Timer").storeApp
        let track = try context.insertKeyword("focus timer", trackedApp: target, storefront: "us")
        try context.insertDailyRanking(
            track: track,
            rank: 1,
            resultCount: 10,
            searchedAt: isoDate("2026-05-06T10:00:00Z")
        )
        try context.insertDailyRanking(
            track: track,
            rank: 2,
            resultCount: 10,
            searchedAt: isoDate("2026-05-05T10:00:00Z")
        )
        try context.insertRankingCrawl(
            keyword: track.term,
            query: track.query,
            storefront: "us",
            observedAt: isoDate("2026-05-06T10:00:00Z"),
            rows: [RankingRow(position: 1, appStoreID: 123, name: "Focus Timer")]
        )

        let first = try await context.service.listKeywordRankingHistory(
            appStoreID: 123,
            resultLimit: 2,
            page: OpenASOMCPPageRequest(limit: 1, cursor: nil)
        )
        let historyCursor = try #require(first.nextCursor)

        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                page: OpenASOMCPPageRequest(limit: 1, cursor: "not-a-history-cursor")
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingResults(
                appStoreID: 123,
                resultLimit: 2,
                page: OpenASOMCPPageRequest(limit: 1, cursor: historyCursor)
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                storefronts: ["gb"],
                resultLimit: 2,
                page: OpenASOMCPPageRequest(limit: 1, cursor: historyCursor)
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                resultLimit: 3,
                page: OpenASOMCPPageRequest(limit: 1, cursor: historyCursor)
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                trackIdentityKey: "   "
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingResults(
                appStoreID: 123,
                queryKey: "\n\t"
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                dateFrom: isoDate("2026-05-07T00:00:00Z"),
                dateTo: isoDate("2026-05-06T00:00:00Z")
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingResults(
                appStoreID: 123,
                dateFrom: isoDate("2026-05-07T00:00:00Z"),
                dateTo: isoDate("2026-05-06T00:00:00Z")
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listRatingHistory(
                appStoreID: 123,
                dateFrom: isoDate("2026-05-07T00:00:00Z"),
                dateTo: isoDate("2026-05-06T00:00:00Z")
            )
        }
    }

    @Test
    func historyToolsRejectOversizedCursorAndFilterInputs() async throws {
        let context = try MCPTestContext()
        let oversizedCursor = String(repeating: "a", count: 4_097)
        let tooManyStorefronts = Array(
            repeating: "us",
            count: OpenASOMCPValidation.maximumStorefrontCount + 1
        )
        let oversizedStorefront = String(
            repeating: "s",
            count: OpenASOMCPValidation.maximumStorefrontLength + 1
        )
        let oversizedKeyword = String(
            repeating: "k",
            count: OpenASOMCPValidation.maximumHistoryKeywordLength + 1
        )
        let oversizedKey = String(
            repeating: "q",
            count: OpenASOMCPValidation.maximumHistoryKeyLength + 1
        )

        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listRatingHistory(
                appStoreID: 123,
                page: OpenASOMCPPageRequest(limit: 1, cursor: oversizedCursor)
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listRatingHistory(
                appStoreID: 123,
                storefronts: tooManyStorefronts
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listRatingHistory(
                appStoreID: 123,
                storefronts: [oversizedStorefront]
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                keyword: oversizedKeyword
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingHistory(
                appStoreID: 123,
                trackIdentityKey: oversizedKey
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.listKeywordRankingResults(
                appStoreID: 123,
                queryKey: oversizedKey
            )
        }
    }

    @Test
    func compareAppPricingReturnsNativePricesAndBoundedVisibleProductsWithPartialFailures()
        async throws
    {
        let observedAt = isoDate("2026-05-07T12:00:00Z")
        let visibleHTML = Self.pricingAppStoreHTML(
            appStoreID: 10,
            productName: "Pro Monthly",
            displayPrice: "$4.99"
        )
        let context = try MCPTestContext(
            now: { observedAt },
            httpHandler: { request in
                let url = try #require(request.url)
                if url.host == "itunes.apple.com" {
                    let country = try #require(
                        URLComponents(url: url, resolvingAgainstBaseURL: false)?
                            .queryItems?
                            .first(where: { $0.name == "country" })?
                            .value
                    )
                    let response: String
                    switch country {
                    case "us":
                        response = """
                        {
                          "results": [
                            {
                              "trackId": 20,
                              "price": 4.99,
                              "formattedPrice": "$4.99",
                              "currency": "USD"
                            },
                            {
                              "trackId": 10,
                              "price": 0,
                              "formattedPrice": "Free",
                              "currency": "USD"
                            }
                          ]
                        }
                        """
                    case "gb":
                        response = """
                        {
                          "results": [
                            {
                              "trackId": 20,
                              "price": 3.99,
                              "formattedPrice": "£3.99",
                              "currency": "GBP"
                            }
                          ]
                        }
                        """
                    default:
                        Issue.record("Unexpected storefront: \(country)")
                        response = #"{"results":[]}"#
                    }
                    return (
                        Data(response.utf8),
                        makeHTTPURLResponse(url: url, statusCode: 200)
                    )
                }
                if url.absoluteString == "https://apps.apple.com/us/app/id10?l=en" {
                    return (
                        Data(visibleHTML.utf8),
                        makeHTTPURLResponse(url: url, statusCode: 200)
                    )
                }
                if url.absoluteString == "https://apps.apple.com/gb/app/id10?l=en" {
                    return (
                        Data(),
                        makeHTTPURLResponse(url: url, statusCode: 503)
                    )
                }
                Issue.record("Unexpected request: \(url.absoluteString)")
                return (
                    Data(),
                    makeHTTPURLResponse(url: url, statusCode: 404)
                )
            }
        )

        let result = try await context.service.compareAppPricing(
            appStoreIDs: [20, 10, 20],
            storefronts: ["US", "GBR"],
            platform: "ipad",
            visibleProductAppStoreID: 10
        )

        #expect(result.generatedAt == observedAt)
        #expect(result.appStoreIDs == ["20", "10"])
        #expect(result.storefronts == ["us", "gb"])
        #expect(result.platform == "ipad")
        #expect(result.basePrices.map(\.appStoreID) == ["20", "10", "20", "10"])
        #expect(result.basePrices.map(\.storefront) == ["us", "us", "gb", "gb"])
        #expect(result.basePrices.map(\.kind) == ["paid", "free", "paid", "unavailable"])
        #expect(result.basePrices.map(\.displayPrice) == ["$4.99", "Free", "£3.99", nil])
        #expect(result.basePrices[0].amount == Decimal(string: "4.99"))
        #expect(result.basePrices[0].currencyCode == "USD")
        #expect(result.basePrices.allSatisfy { $0.observedAt == observedAt })
        #expect(result.visibleProducts == [
            OpenASOMCPVisibleProductPricing(
                appStoreID: "10",
                storefront: "us",
                products: [
                    OpenASOMCPVisibleProductPrice(
                        name: "Pro Monthly",
                        displayPrice: "$4.99"
                    )
                ],
                observedAt: observedAt,
                isPotentiallyIncomplete: true,
                isTruncated: false,
                source: "app_store_page"
            )
        ])
        #expect(result.failures.count == 1)
        #expect(result.failures[0].scope == "visible_products")
        #expect(result.failures[0].appStoreID == "10")
        #expect(result.failures[0].storefront == "gb")
        #expect(!result.failures[0].error.message.isEmpty)
        #expect(result.notes.contains {
            $0.contains("no currency conversion")
                && $0.contains("tax estimate")
        })
    }

    @Test
    func compareAppPricingRejectsUnboundedOrMismatchedRequestsBeforeNetworking()
        async throws
    {
        let context = try MCPTestContext(httpHandler: { request in
            Issue.record("Invalid pricing requests must not reach the network: \(String(describing: request.url))")
            throw OpenASOError.unexpectedResponse
        })

        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.compareAppPricing(appStoreIDs: [])
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.compareAppPricing(
                appStoreIDs: Array(1 ... 11).map(Int64.init)
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.compareAppPricing(
                appStoreIDs: [10],
                storefronts: ["us", "gb", "de", "fr", "ca", "au"]
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.compareAppPricing(
                appStoreIDs: [10],
                storefronts: ["not-a-storefront"]
            )
        }
        await #expect(throws: OpenASOError.self) {
            _ = try await context.service.compareAppPricing(
                appStoreIDs: [10],
                visibleProductAppStoreID: 20
            )
        }
    }

    @Test
    func validationRejectsUnsafeWebsiteURLsAndCapsPagination() throws {
        #expect(throws: OpenASOError.self) {
            _ = try OpenASOMCPValidation.webURL("file:///tmp/secret")
        }
        #expect(throws: OpenASOError.self) {
            _ = try OpenASOMCPValidation.webURL("http://")
        }
        #expect(throws: OpenASOError.self) {
            _ = try OpenASOMCPValidation.webURL("http://localhost:8080")
        }
        #expect(throws: OpenASOError.self) {
            _ = try OpenASOMCPValidation.webURL("http://127.0.0.1:8080")
        }
        #expect(throws: OpenASOError.self) {
            _ = try OpenASOMCPValidation.webURL("http://192.168.1.10")
        }
        #expect(throws: OpenASOError.self) {
            _ = try OpenASOMCPValidation.webURL("https://user:password@example.com")
        }

        let request = OpenASOMCPPageRequest(limit: 10_000, cursor: "12")
        #expect(request.limit == 200)
        #expect(request.offset == 12)
    }

    private static func pricingAppStoreHTML(
        appStoreID: Int64,
        productName: String,
        displayPrice: String
    ) -> String {
        """
        <!doctype html>
        <script type="application/json" id="serialized-server-data">
        {
          "data": [
            {
              "data": {
                "$kind": "ShelfBasedProductPage",
                "lockup": {"$kind": "Lockup", "adamId": "\(appStoreID)"},
                "shelfMapping": {
                  "information": {
                    "items": [
                      {
                        "$kind": "Annotation",
                        "items": [
                          {
                            "textPairs": [
                              ["\(productName)", "\(displayPrice)"]
                            ]
                          }
                        ]
                      }
                    ]
                  }
                }
              }
            }
          ]
        }
        </script>
        """
    }
}

private struct MCPTestContext {
    let container: ModelContainer
    let modelContext: ModelContext
    let backgroundModelStore: BackgroundModelStore
    let resolver: StubMCPAppResolver
    let appleAdsWebSessionStore: AppleAdsWebSessionStore
    let service: OpenASOMCPService

    @MainActor
    init(
        modelContainer: ModelContainer? = nil,
        resolver: StubMCPAppResolver = StubMCPAppResolver(),
        rankingProvider: (any SearchRankingProvider)? = nil,
        useRankingRefreshCoordinator: Bool = false,
        metadataEnrichmentScheduler: (@Sendable ([RankingMetadataEnrichmentRequest]) -> Void)? = nil,
        rankingRefreshScheduler: OpenASOMCPRankingRefreshScheduler = OpenASOMCPRankingRefreshScheduler(),
        persistRankingRefreshAttempts: OpenASOMCPService.RankingRefreshAttemptsPersistence? = nil,
        includeReviewService: Bool = false,
        includeKeywordMetricsService: Bool = false,
        appleAdsPlatformAPI: (any AppleAdsPlatformAPI)? = nil,
        appleAdsCredentials: AppleAdsCredentials? = nil,
        screenshotDataProvider: ScreenshotDownloadService.DataProvider? = nil,
        now: @escaping @Sendable () -> Date = { isoDate("2026-05-07T12:00:00Z") },
        httpHandler: @escaping (URLRequest) throws -> (Data, URLResponse) = { request in
            (Data(), makeHTTPURLResponse(url: request.url!, statusCode: 200))
        }
    ) throws {
        self.container = try modelContainer
            ?? ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        self.modelContext = ModelContext(container)
        self.backgroundModelStore = BackgroundModelStore(modelContainer: container)
        self.resolver = resolver
        let httpClient = MockHTTPClient(handler: httpHandler)
        let appCatalogService = AppCatalogService(appResolver: resolver)
        let testDefaults = try #require(
            UserDefaults(suiteName: "com.thirdtech.openaso.mcp.tests.\(UUID().uuidString)")
        )
        self.appleAdsWebSessionStore = AppleAdsWebSessionStore(
            defaults: testDefaults,
            keychain: InMemoryKeychainService()
        )
        let appleAdsCredentialStore = AppleAdsCredentialStore(
            defaults: testDefaults,
            keychain: InMemoryKeychainService(),
            loadsEnvironmentCredentials: false
        )
        if let appleAdsCredentials {
            try appleAdsCredentialStore.saveAPICredentials(appleAdsCredentials)
        }
        let rankingRefreshCoordinator = rankingProvider.flatMap { provider in
            useRankingRefreshCoordinator
                ? RankingRefreshCoordinator(
                    rankingProvider: provider,
                    appCatalogService: appCatalogService,
                    metadataEnrichmentScheduler: metadataEnrichmentScheduler
                )
                : nil
        }
        self.service = OpenASOMCPService(
            backgroundModelStore: backgroundModelStore,
            appResolver: resolver,
            appCatalogService: appCatalogService,
            httpClient: httpClient,
            screenshotDownloadService: screenshotDataProvider.map(ScreenshotDownloadService.init(dataProvider:)) ?? ScreenshotDownloadService(),
            rankingProvider: rankingProvider,
            rankingRefreshCoordinator: rankingRefreshCoordinator,
            rankingRefreshScheduler: rankingRefreshScheduler,
            persistRankingRefreshAttempts: persistRankingRefreshAttempts,
            reviewService: includeReviewService ? AppStorefrontReviewService(httpClient: httpClient) : nil,
            keywordMetricsService: includeKeywordMetricsService
                ? KeywordMetricsService(
                    httpClient: httpClient,
                    credentialStore: appleAdsCredentialStore,
                    settingsStore: AppSettingsStore(defaults: testDefaults),
                    webSessionStore: appleAdsWebSessionStore,
                    apiClient: appleAdsPlatformAPI ?? StaticAppleAdsPlatformAPI(apps: [])
                )
                : nil,
            appleAdsPlatformAPI: appleAdsPlatformAPI,
            appleAdsCredentialsProvider: { appleAdsCredentialStore.apiCredentials },
            now: now
        )
    }

    @discardableResult
    func insertTrackedApp(appStoreID: Int64, name: String) throws -> TrackedApp {
        let storeApp = try insertStoreApp(appStoreID: appStoreID, name: name)
        let trackedApp = TrackedApp(appStoreID: appStoreID, storeApp: storeApp)
        modelContext.insert(trackedApp)
        try modelContext.save()
        return trackedApp
    }

    @discardableResult
    func insertStoreApp(
        appStoreID: Int64,
        name: String,
        sellerName: String? = "Test Seller"
    ) throws -> StoreApp {
        let storeApp = StoreApp(
            appStoreID: appStoreID,
            bundleID: "com.example.\(appStoreID)",
            name: name,
            sellerName: sellerName,
            iconURLString: "https://example.com/\(appStoreID).png",
            defaultPlatform: .iphone,
            lastMetadataRefreshAt: isoDate("2026-05-01T00:00:00Z")
        )
        modelContext.insert(storeApp)
        try modelContext.save()
        return storeApp
    }

    func insertReviews(for storeApp: StoreApp, _ seeds: [ReviewSeed]) throws {
        for seed in seeds {
            let review = AppStorefrontReview(
                appStoreID: storeApp.appStoreID,
                storefront: seed.storefront,
                reviewID: seed.id,
                reviewerName: "Reviewer \(seed.id)",
                title: "Title \(seed.id)",
                content: "Content \(seed.id)",
                rating: seed.rating,
                reviewedAt: seed.reviewedAt,
                version: seed.version,
                observedAt: seed.reviewedAt,
                storeApp: storeApp
            )
            storeApp.reviews.append(review)
            modelContext.insert(review)
        }
        try modelContext.save()
    }

    func insertScreenshots(for storeApp: StoreApp) throws {
        let us = AppStorefrontMetadata(
            appStoreID: storeApp.appStoreID,
            storefront: "us",
            defaultPlatform: .iphone,
            name: storeApp.name,
            source: .appStoreWeb,
            lastFetchedAt: isoDate("2026-05-01T00:00:00Z"),
            storeApp: storeApp
        )
        let gb = AppStorefrontMetadata(
            appStoreID: storeApp.appStoreID,
            storefront: "gb",
            defaultPlatform: .ipad,
            name: storeApp.name,
            source: .appStoreWeb,
            lastFetchedAt: isoDate("2026-05-02T00:00:00Z"),
            storeApp: storeApp
        )
        storeApp.storefrontMetadata.append(contentsOf: [us, gb])
        modelContext.insert(us)
        modelContext.insert(gb)

        try StorefrontListingStore.save(StorefrontListing(screenshots: [
            makeListingScreenshot(displayType: "phone", sortOrder: 1, url: "https://example.com/us-iphone-1.png", width: 1290, height: 2796),
            makeListingScreenshot(displayType: "phone", sortOrder: 2, url: "https://example.com/us-iphone-2.png", width: 1290, height: 2796)
        ]), for: us, to: nil, in: modelContext)
        try StorefrontListingStore.save(StorefrontListing(screenshots: [
            makeListingScreenshot(platform: "ipad", displayType: "tablet", sortOrder: 1, url: "https://example.com/gb-ipad-1.png", width: 2048, height: 2732)
        ]), for: gb, to: nil, in: modelContext)
        try modelContext.save()
    }

    func insertVerboseMetadataAndRatings(for storeApp: StoreApp) throws {
        let description = String(repeating: "Description ", count: 200)
        let releaseNotes = String(repeating: "Release notes ", count: 120)
        for index in 0..<30 {
            let storefront = String(format: "s%02d", index)
            let metadata = AppStorefrontMetadata(
                appStoreID: storeApp.appStoreID,
                storefront: storefront,
                defaultPlatform: .iphone,
                name: storeApp.name,
                source: .appStoreWeb,
                lastFetchedAt: isoDate("2026-05-01T00:00:00Z"),
                storeApp: storeApp
            )
            let rating = LatestAppRating(
                appStoreID: storeApp.appStoreID,
                storefront: storefront,
                ratingCount: 100 + index,
                averageRating: 4.0,
                observedAt: isoDate("2026-05-01T00:00:00Z"),
                storeApp: storeApp
            )
            storeApp.storefrontMetadata.append(metadata)
            storeApp.storefrontLatest.append(rating)
            modelContext.insert(metadata)
            modelContext.insert(rating)
            try StorefrontListingStore.save(
                StorefrontListing(descriptionText: description, releaseNotes: releaseNotes),
                for: metadata, to: nil, in: modelContext
            )
        }
        try modelContext.save()
    }

    func insertMetadata(
        for storeApp: StoreApp,
        storefront: String,
        description: String,
        subtitle: String? = nil
    ) throws {
        let metadata = AppStorefrontMetadata(
            appStoreID: storeApp.appStoreID,
            storefront: storefront,
            defaultPlatform: .iphone,
            name: storeApp.name,
            subtitle: subtitle,
            source: .iTunesSearch,
            lastFetchedAt: isoDate("2026-05-01T00:00:00Z"),
            storeApp: storeApp
        )
        storeApp.storefrontMetadata.append(metadata)
        modelContext.insert(metadata)
        try StorefrontListingStore.save(
            StorefrontListing(descriptionText: description), for: metadata, to: nil, in: modelContext
        )
        try modelContext.save()
    }

    func insertLocalizationMetadata(
        for storeApp: StoreApp,
        storefront: String,
        name: String,
        subtitle: String?,
        description: String,
        screenshotURLs: [String]
    ) throws {
        let metadata = AppStorefrontMetadata(
            appStoreID: storeApp.appStoreID,
            storefront: storefront,
            defaultPlatform: .iphone,
            name: name,
            subtitle: subtitle,
            source: .appStoreWeb,
            lastFetchedAt: isoDate("2026-05-01T00:00:00Z"),
            storeApp: storeApp
        )
        storeApp.storefrontMetadata.append(metadata)
        modelContext.insert(metadata)
        let screenshots = screenshotURLs.enumerated().map { index, url in
            makeListingScreenshot(displayType: "phone", sortOrder: index, url: url, width: 1290, height: 2796)
        }
        try StorefrontListingStore.save(
            StorefrontListing(
                screenshots: screenshots,
                descriptionText: description,
                releaseNotes: "Release notes for \(storefront)"
            ),
            for: metadata, to: nil, in: modelContext
        )
        try modelContext.save()
    }

    @discardableResult
    func insertKeyword(
        _ term: String,
        trackedApp: StoreApp,
        storefront: String,
        platform: AppPlatform = .iphone
    ) throws -> TrackedAppKeyword {
        let query = try KeywordQuery.fetchOrInsert(
            term: term,
            storefront: storefront,
            platform: platform,
            in: modelContext
        )
        let appStoreID = trackedApp.appStoreID
        let trackedAppModel = try modelContext.fetch(FetchDescriptor<TrackedApp>(
            predicate: #Predicate { app in
                app.appStoreID == appStoreID
            }
        )).first!
        let track = TrackedAppKeyword(
            term: term,
            storefront: storefront,
            platform: platform,
            trackedApp: trackedAppModel,
            query: query
        )
        trackedAppModel.keywordTracks.append(track)
        modelContext.insert(track)
        try modelContext.save()
        return track
    }

    func insertRankingHistoryBudgetFixtures(
        trackedApp: StoreApp,
        parentCount: Int,
        rankedAppCount: Int
    ) throws {
        let appStoreID = trackedApp.appStoreID
        let trackedAppModel = try modelContext.fetch(FetchDescriptor<TrackedApp>(
            predicate: #Predicate { app in
                app.appStoreID == appStoreID
            }
        )).first!
        let searchedAt = isoDate("2026-05-05T10:00:00Z")

        for parentIndex in 0..<parentCount {
            let term = "budget keyword \(parentIndex)"
            let query = KeywordQuery(term: term, storefront: "us", platform: .iphone)
            let track = TrackedAppKeyword(
                term: term,
                storefront: "us",
                platform: .iphone,
                trackedApp: trackedAppModel,
                query: query
            )
            let snapshot = TrackedKeywordDailyRanking(
                rank: parentIndex + 1,
                searchedAt: searchedAt,
                source: .iTunesFallback,
                resultCount: rankedAppCount,
                keywordTrack: track
            )

            trackedAppModel.keywordTracks.append(track)
            track.snapshots.append(snapshot)
            modelContext.insert(query)
            modelContext.insert(track)
            modelContext.insert(snapshot)

            let crawl = RankingCrawlRecord(
                keyword: term,
                storefront: "us",
                platform: .iphone,
                observedAt: searchedAt,
                source: .iTunesFallback,
                resultCount: rankedAppCount,
                query: query
            )
            crawl.observationKey = RankingCrawlRecord.makeTrackedRecoveryObservationKey(
                snapshotKey: snapshot.snapshotKey
            )
            modelContext.insert(crawl)
            for rankedAppIndex in 0..<rankedAppCount {
                let position = rankedAppIndex + 1
                let rankedAppStoreID = Int64((parentIndex + 1) * 1_000 + position)
                try addRankedApp(
                    position: position,
                    appStoreID: rankedAppStoreID,
                    bundleID: "com.example.\(rankedAppStoreID)",
                    name: "Ranked App \(rankedAppStoreID)",
                    sellerName: "Example Seller",
                    to: crawl,
                    in: modelContext
                )
            }
            modelContext.insert(TrackedRankingCrawlLink(
                snapshotKey: snapshot.snapshotKey,
                crawl: crawl
            ))
        }

        try modelContext.save()
    }

    @discardableResult
    func insertRankingCrawl(
        keyword: String,
        query: KeywordQuery,
        storefront: String,
        observedAt: Date,
        platform: AppPlatform = .iphone,
        source: RankingSource = .iTunesFallback,
        resultCount: Int? = nil,
        submissionCount: Int = 1,
        winningCount: Int = 1,
        confidence: String? = nil,
        rows: [RankingRow]
    ) throws -> RankingCrawlRecord {
        let crawl = RankingCrawlRecord(
            keyword: keyword,
            storefront: storefront,
            platform: platform,
            observedAt: observedAt,
            source: source,
            resultCount: resultCount ?? rows.count,
            query: query,
            submissionCount: submissionCount,
            winningCount: winningCount,
            confidence: confidence
        )
        modelContext.insert(crawl)
        for row in rows {
            try addRankedApp(
                position: row.position,
                appStoreID: row.appStoreID,
                bundleID: row.bundleID ?? "com.example.\(row.appStoreID)",
                name: row.name,
                subtitle: row.subtitle,
                sellerName: row.sellerName,
                to: crawl,
                in: modelContext
            )
        }
        try modelContext.save()
        return crawl
    }

    @discardableResult
    func insertDailyRanking(
        track: TrackedAppKeyword,
        rank: Int?,
        resultCount: Int,
        searchedAt: Date = isoDate("2026-05-01T10:00:00Z"),
        source: RankingSource = .iTunesFallback,
        errorMessage: String? = nil,
        rows: [RankingRow] = []
    ) throws -> TrackedKeywordDailyRanking {
        let snapshot = TrackedKeywordDailyRanking(
            rank: rank,
            searchedAt: searchedAt,
            source: source,
            resultCount: resultCount,
            errorMessage: errorMessage,
            keywordTrack: track
        )
        track.snapshots.append(snapshot)
        modelContext.insert(snapshot)
        if !rows.isEmpty {
            let crawl = RankingCrawlRecord(
                keyword: track.term,
                storefront: track.storefront,
                platform: track.platform,
                observedAt: searchedAt,
                source: source,
                resultCount: resultCount,
                query: track.query
            )
            crawl.observationKey = RankingCrawlRecord.makeTrackedRecoveryObservationKey(
                snapshotKey: snapshot.snapshotKey
            )
            modelContext.insert(crawl)
            for row in rows {
                try addRankedApp(
                    position: row.position,
                    appStoreID: row.appStoreID,
                    bundleID: row.bundleID ?? "com.example.\(row.appStoreID)",
                    name: row.name,
                    subtitle: row.subtitle,
                    sellerName: row.sellerName,
                    to: crawl,
                    in: modelContext
                )
            }
            modelContext.insert(TrackedRankingCrawlLink(
                snapshotKey: snapshot.snapshotKey,
                crawl: crawl
            ))
        }
        try modelContext.save()
        return snapshot
    }

    @discardableResult
    func insertRatingSnapshot(
        for storeApp: StoreApp,
        storefront: String,
        ratingDate: String,
        observedAt: Date,
        ratingCount: Int?,
        averageRating: Double?,
        oneStarRatingCount: Int? = nil,
        twoStarRatingCount: Int? = nil,
        threeStarRatingCount: Int? = nil,
        fourStarRatingCount: Int? = nil,
        fiveStarRatingCount: Int? = nil,
        submissionCount: Int = 1,
        winningCount: Int = 1,
        confidence: String? = nil,
        source: AppStorefrontSource = .appStorePage
    ) throws -> RatingHistoryRecord {
        let rating = RatingHistoryRecord(AppDailyRating(
            appStoreID: storeApp.appStoreID,
            storefront: storefront,
            ratingCount: ratingCount,
            averageRating: averageRating,
            oneStarRatingCount: oneStarRatingCount,
            twoStarRatingCount: twoStarRatingCount,
            threeStarRatingCount: threeStarRatingCount,
            fourStarRatingCount: fourStarRatingCount,
            fiveStarRatingCount: fiveStarRatingCount,
            ratingDate: ratingDate,
            observedAt: observedAt,
            submissionCount: submissionCount,
            winningCount: winningCount,
            confidence: confidence,
            source: source
        ))
        try insertRatings([rating], in: modelContext)
        try modelContext.save()
        return rating
    }
}

private struct StubMCPAppResolver: AppResolver {
    private let resolvedApps: [Int64: ResolvedApp]
    private let storefrontResolvedApps: [String: ResolvedApp]
    private let searchResults: [ResolvedApp]

    init(
        resolvedApps: [Int64: ResolvedApp] = [:],
        storefrontResolvedApps: [String: ResolvedApp] = [:],
        searchResults: [ResolvedApp] = []
    ) {
        self.resolvedApps = resolvedApps
        self.storefrontResolvedApps = storefrontResolvedApps
        self.searchResults = searchResults
    }

    func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp {
        let key = "\(appStoreID)::\(storefrontCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        if let app = storefrontResolvedApps[key] {
            return app
        }
        guard let app = resolvedApps[appStoreID] else {
            throw OpenASOError.appNotFound
        }
        return app
    }

    func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp] {
        Array(searchResults.prefix(limit))
    }
}

private struct MCPMetadataEnrichmentRecord: Equatable, Sendable {
    let requests: [RankingMetadataEnrichmentRequest]
    let committedCrawlCount: Int
    let committedSnapshotCount: Int
}

private final class MCPMetadataEnrichmentRecorder: Sendable {
    private let modelContainer: ModelContainer
    private let records = Mutex<[MCPMetadataEnrichmentRecord]>([])

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    func record(_ requests: [RankingMetadataEnrichmentRequest]) {
        let modelContext = ModelContext(modelContainer)
        let record = MCPMetadataEnrichmentRecord(
            requests: requests,
            committedCrawlCount: (try? modelContext.fetchCount(
                FetchDescriptor<RankingCrawlRecord>()
            )) ?? -1,
            committedSnapshotCount: (try? modelContext.fetchCount(
                FetchDescriptor<TrackedKeywordDailyRanking>()
            )) ?? -1
        )
        records.withLock { records in
            records.append(record)
        }
    }

    func snapshot() -> [MCPMetadataEnrichmentRecord] {
        records.withLock { records in
            records
        }
    }
}

private actor StubMCPRankingProvider: SearchRankingProvider {
    private var pages: [String: SearchRankingPage]
    private var failures: [String: OpenASOError]
    private var searchedKeys: [String] = []
    private var searchedLimits: [Int] = []

    init(
        pages: [String: SearchRankingPage],
        failures: [String: OpenASOError] = [:]
    ) {
        self.pages = pages
        self.failures = failures
    }

    func setPage(_ page: SearchRankingPage, for key: String) {
        pages[key] = page
    }

    func clearFailure(for key: String) {
        failures.removeValue(forKey: key)
    }

    func searchedKeysSnapshot() -> [String] {
        searchedKeys
    }

    func searchedLimitsSnapshot() -> [Int] {
        searchedLimits
    }

    func search(keyword: String, storefrontCode: String, platform: AppPlatform, limit: Int) async throws -> SearchRankingPage {
        let key = TrackedAppKeyword.makeQueryKey(
            term: keyword,
            storefront: storefrontCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            platform: platform
        )
        searchedKeys.append(key)
        searchedLimits.append(limit)
        if let failure = failures[key] {
            throw failure
        }
        guard let page = pages[key] else {
            return SearchRankingPage(items: [], source: .iTunesFallback)
        }
        return SearchRankingPage(
            items: Array(page.items.prefix(limit)),
            source: page.source,
            fallbackContext: page.fallbackContext
        )
    }
}

private actor GatedMCPRankingProvider: SearchRankingProvider {
    private var searchedKeys: [String] = []
    private var searchCountWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var releaseContinuations: [CheckedContinuation<Void, Never>] = []

    func searchedKeysSnapshot() -> [String] {
        searchedKeys
    }

    func waitForSearchCount(_ count: Int) async {
        guard searchedKeys.count < count else { return }
        await withCheckedContinuation { continuation in
            searchCountWaiters.append((count, continuation))
        }
    }

    func releaseAll() {
        let continuations = releaseContinuations
        releaseContinuations.removeAll()
        continuations.forEach { $0.resume() }
    }

    func search(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int
    ) async throws -> SearchRankingPage {
        searchedKeys.append(
            TrackedAppKeyword.makeQueryKey(
                term: keyword,
                storefront: storefrontCode,
                platform: platform
            )
        )
        let readyWaiters = searchCountWaiters.filter { searchedKeys.count >= $0.count }
        searchCountWaiters.removeAll { searchedKeys.count >= $0.count }
        readyWaiters.forEach { $0.continuation.resume() }
        await withCheckedContinuation { continuation in
            releaseContinuations.append(continuation)
        }
        try Task.checkCancellation()
        return SearchRankingPage(items: [], source: .iTunesFallback)
    }
}

private actor CancellationAwareMCPRankingProvider: SearchRankingProvider {
    private var searchedKeys: [String] = []
    private var firstSearchWaiters: [CheckedContinuation<Void, Never>] = []

    func searchedKeysSnapshot() -> [String] {
        searchedKeys
    }

    func waitUntilFirstSearchStarts() async {
        guard searchedKeys.isEmpty else { return }
        await withCheckedContinuation { continuation in
            firstSearchWaiters.append(continuation)
        }
    }

    func search(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int
    ) async throws -> SearchRankingPage {
        searchedKeys.append(
            TrackedAppKeyword.makeQueryKey(
                term: keyword,
                storefront: storefrontCode,
                platform: platform
            )
        )
        let waiters = firstSearchWaiters
        firstSearchWaiters.removeAll()
        waiters.forEach { $0.resume() }
        if searchedKeys.count == 1 {
            try await Task.sleep(nanoseconds: 30_000_000_000)
        }
        return SearchRankingPage(items: [], source: .iTunesFallback)
    }
}

private enum InjectedRankingAttemptPersistenceError: Error {
    case expected
}

private actor FailingRankingAttemptPersistenceProbe {
    private var batches: [[String]] = []

    func persist(
        _ requests: [RankingRefreshRequest],
        appStoreID _: Int64,
        attemptedAt _: Date
    ) throws {
        batches.append(requests.map(\.identityKey))
        throw InjectedRankingAttemptPersistenceError.expected
    }

    func identityKeyBatches() -> [[String]] {
        batches
    }
}

private struct ReviewSeed {
    let id: String
    let storefront: String
    let rating: Int
    let version: String
    let reviewedAt: Date
}

private struct RankingRow {
    let position: Int
    let appStoreID: Int64
    let name: String
    let bundleID: String?
    let subtitle: String?
    let sellerName: String?

    init(
        position: Int,
        appStoreID: Int64,
        name: String,
        bundleID: String? = nil,
        subtitle: String? = nil,
        sellerName: String? = nil
    ) {
        self.position = position
        self.appStoreID = appStoreID
        self.name = name
        self.bundleID = bundleID
        self.subtitle = subtitle
        self.sellerName = sellerName
    }
}

@MainActor
private func makeService(
    resolver: StubMCPAppResolver = StubMCPAppResolver()
) throws -> OpenASOMCPService {
    try MCPTestContext(resolver: resolver).service
}

private func makeResolvedApp(
    appStoreID: Int64,
    name: String,
    subtitle: String? = nil,
    sellerURLString: String? = nil,
    trackViewURLString: String? = nil
) -> ResolvedApp {
    ResolvedApp(
        appStoreID: appStoreID,
        bundleID: "com.example.\(appStoreID)",
        name: name,
        subtitle: subtitle,
        sellerName: "Example Seller",
        iconURLString: "https://example.com/\(appStoreID).png",
        version: "1.0",
        primaryGenreName: "Productivity",
        sellerURLString: sellerURLString,
        trackViewURLString: trackViewURLString,
        screenshotURLs: ["https://example.com/screenshot.png"],
        defaultPlatform: .iphone
    )
}

private func makeRankingItem(
    position: Int,
    appStoreID: Int64,
    name: String,
    ratingCount: Int
) -> SearchRankingItem {
    SearchRankingItem(
        position: position,
        appStoreID: appStoreID,
        bundleID: "com.example.\(appStoreID)",
        name: name,
        sellerName: "Example Seller",
        iconURLString: "https://example.com/\(appStoreID).png",
        primaryGenreName: "Health & Fitness",
        screenshotURLs: ["https://example.com/\(appStoreID)-1.png"],
        ratingCount: ratingCount,
        averageRating: 4.7,
        platform: .iphone
    )
}

private func rankingQueryKey(_ term: String) -> String {
    TrackedAppKeyword.makeQueryKey(term: term, storefront: "us", platform: .iphone)
}

private func isoDate(_ value: String) -> Date {
    ISO8601DateFormatter().date(from: value) ?? Date(timeIntervalSince1970: 0)
}

private func makeReviewsFeed(reviewCount: Int, startIndex: Int = 1) -> Data {
    let reviewIndexes = reviewCount > 0 ? Array(startIndex..<(startIndex + reviewCount)) : []
    let entries = reviewIndexes.map { index in
        let day = ((index - 1) % 28) + 1
        let date = String(format: "2026-05-%02dT10:00:00Z", day)
        return """
        {
          "author": { "name": { "label": "Reviewer \(index)" } },
          "updated": { "label": "\(date)" },
          "im:rating": { "label": "\(max(1, 6 - index))" },
          "im:version": { "label": "1.\(index)" },
          "id": { "label": "review-\(index)" },
          "title": { "label": "Review \(index)" },
          "content": { "label": "Competitor review content \(index). Feature request: better planning and clearer onboarding." }
        }
        """
    }.joined(separator: ",")
    return Data("""
    {
      "feed": {
        "entry": [\(entries)]
      }
    }
    """.utf8)
}

/// An app from an earlier version with two keywords that only differ in the bytes of their accents.
@MainActor
struct RespelledKeywordPairTests {
    private func pair(append: Bool = true, useCoordinator: Bool = true, fail: Bool = false, db: ModelContainer? = nil) throws -> MCPTestContext {
        let context = try MCPTestContext(
            modelContainer: db, rankingProvider: StubMCPRankingProvider(pages: [:], failures: fail ? ["caf\u{E9}::us::iphone": .providerUnavailable("offline")] : [:]),
            useRankingRefreshCoordinator: useCoordinator
        )
        let app = try context.insertTrackedApp(appStoreID: 123, name: "Target")
        let date = isoDate("2026-05-05T10:00:00Z")
        for (index, spelling) in ["Caf\u{E9}", "Cafe\u{301}"].enumerated() {
            let query = KeywordQuery(term: spelling, storefront: "us", platform: .iphone)
            let track = TrackedAppKeyword(term: spelling, storefront: "us", platform: .iphone, trackedApp: app, query: query, createdAt: date.addingTimeInterval(Double(index)))
            track.notes = "note \(index)"
            context.modelContext.insert(query)
            context.modelContext.insert(track)
            if append || (db != nil && index == 0) { app.keywordTracks.append(track) }
            try context.insertRankingCrawl(keyword: spelling, query: query, storefront: "us", observedAt: date, rows: [RankingRow(position: 1, appStoreID: Int64(index + 7), name: "App")])
        }
        return context
    }

    @Test func readersFindKeywordsWithoutRelationship() async throws {
        let context = try pair(append: false)
        #expect(try await context.service.listKeywords(appStoreID: 123).total == 2)
        #expect(try await context.service.listKeywordRankingResults(appStoreID: 123).total == 2)
        let competitors = try await context.service.listCompetitors(appStoreID: 123).map(\.appStoreID).sorted()
        #expect(competitors == ["7", "8"])
        let plan = try await DailyRefreshPlanLoader(backgroundModelStore: context.backgroundModelStore).load(
            configuration: DailyRefreshPlanConfiguration(
                fallbackStorefrontCodes: ["us"], refreshRatingsAndReviews: false, popularityContextAppStoreID: nil,
                appleAdsWebSession: nil,
                appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: "")
            )
        )
        let dailyKeys = plan.apps.flatMap(\.appDetailRequest.trackIdentityKeys)
        #expect(dailyKeys.count == 2)
    }

    @Test func bothKeywordsKeepTheirErrorAndAttempt() async throws {
        let context = try pair(fail: true)
        let result = try await context.service.refreshKeywordRankings(appStoreID: 123, limit: 2)
        #expect(result.outcomes.count == 2)
        #expect(result.summary.failed == 2)
        let db = ModelContext(context.container)
        let attempts = try db.fetch(FetchDescriptor<TrackedAppKeywordRefreshAttempt>()).map(\.trackIdentityKey)
        #expect(attempts.count == 2)
        let statuses = try db.fetch(FetchDescriptor<TrackedKeywordRefreshStatus>()).compactMap(\.message)
        #expect(statuses.count == 2)
        let returnedErrors = result.outcomes.compactMap(\.track.rankingStatusMessage)
        #expect(returnedErrors.count == 2)
        let listedErrors = try await context.service.listKeywords(appStoreID: 123).items.compactMap(\.rankingStatusMessage)
        #expect(listedErrors.count == 2)
        let workspaceErrors = try KeywordWorkspaceLoader.load(appStoreID: 123, in: db).rows.compactMap(\.refreshStatus.rankingMessage)
        #expect(workspaceErrors.count == 2)
    }

    @Test func singleRefreshesTakeTurns() async throws {
        let context = try pair(fail: true)
        var seen = [String]()
        for _ in 0..<4 {
            let result = try await context.service.refreshKeywordRankings(appStoreID: 123, limit: 1)
            seen.append(contentsOf: result.outcomes.map(\.track.notes))
        }
        #expect(Set(seen) == ["note 0", "note 1"])
    }

    @Test func refreshWithoutCoordinatorSavesBothResults() async throws {
        let context = try pair(useCoordinator: false)
        let result = try await context.service.refreshKeywordRankings(appStoreID: 123, limit: 2)
        #expect(result.summary.refreshed == 2)
        let refreshed = try await context.service.listKeywordRankingHistory(appStoreID: 123)
        #expect(refreshed.total == 2)
        let crawls = try await context.service.listKeywordRankingResults(appStoreID: 123)
        #expect(crawls.total == 4)
    }

    @Test func pagesHoldBothSearches() async throws {
        let context = try pair()
        let first = try await context.service.listKeywordRankingResults(appStoreID: 123, page: .init(limit: 1, cursor: nil))
        let cursor = try #require(first.nextCursor)
        let second = try await context.service.listKeywordRankingResults(appStoreID: 123, page: .init(limit: 1, cursor: cursor))
        #expect(Set((first.items + second.items).map { ExactText($0.queryKey) }).count == 2)
    }

    @Test func chartShowsOnlyTheChosenKeyword() throws {
        let context = try pair()
        let content = try KeywordWorkspaceLoader.load(appStoreID: 123, in: ModelContext(context.container))
        let rows = content.rows.enumerated().map { index, row in
            KeywordWorkspaceRow(track: row.track, storefront: nil, metrics: nil, history: Self.checks(ofRank: index + 1), rankingApps: [])
        }
        var options = KeywordWorkspaceOptions()
        options.chartSelection = KeywordChartSelection(places: [rows[0].id])
        let page = KeywordWorkspacePage(RangedKeywords(rows, since: nil, sortOrder: options.sortOrder), options: options)
        #expect(page.chart?.lines.map(\.id) == [ExactText(rows[0].id)])
        #expect(page.rows.count { $0.chartPlace != nil } == 1)
    }
}

extension RespelledKeywordPairTests {
    @Test func popularityDoesNotDependOnThePage() async throws {
        let context = try pair()
        let ordered = try await context.service.listKeywords(appStoreID: 123).items
        let second = try #require(ordered.last)
        context.modelContext.insert(KeywordDailyMetric(queryKey: second.queryKey, keyword: second.keyword, storefront: "us", platform: .iphone, popularityScore: 77, difficultyScore: nil, source: .appleAdsPopularity))
        try context.modelContext.save()
        let together = try await context.service.listKeywords(appStoreID: 123).items
        let separate = try await context.service.listKeywords(appStoreID: 123, page: .init(limit: 1, cursor: "1")).items
        #expect(separate.first?.popularityScore == 77)
        #expect(together.last?.popularityScore == separate.first?.popularityScore)
        let rows = try KeywordWorkspaceLoader.load(appStoreID: 123, in: ModelContext(context.container)).rows
        #expect(rows.compactMap(\.displayedPopularityScore) == [77, 77])
    }

    @Test func storedKeywordsWithoutRelationshipCount() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-respelled-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try ModelContainerFactory.makePersistentModelContainer(at: folder.appendingPathComponent("default.store"))
        let context = try pair(append: false, db: db)
        let overview = try await context.service.getAppOverview(appStoreID: 123)
        #expect(overview.app.keywordCount == 2)
        #expect(overview.keywordSummary.totalCount == 2)
        let competitors = try await context.service.listCompetitors(appStoreID: 123).map(\.appStoreID).sorted()
        #expect(competitors == ["7", "8"])
        let plan = try await DailyRefreshPlanLoader(backgroundModelStore: context.backgroundModelStore).load(
            configuration: DailyRefreshPlanConfiguration(
                fallbackStorefrontCodes: ["us"], refreshRatingsAndReviews: false, popularityContextAppStoreID: nil,
                appleAdsWebSession: nil,
                appStoreConnectCredentials: AppStoreConnectCredentials(issuerID: "", keyID: "", privateKey: "")
            )
        )
        let dailyKeys = plan.apps.flatMap(\.appDetailRequest.trackIdentityKeys)
        #expect(dailyKeys.count == 2)
        let removed = try await context.service.removeKeywords(appStoreID: 123, keywords: ["Café"], storefronts: ["us"])
        #expect(removed.summary.removed == 2)
    }
}

extension RespelledKeywordPairTests {
    /// Checks of two days, because one day makes no line.
    private static func checks(ofRank rank: Int) -> [KeywordRankingCrawlSummary] {
        [(Date.now.addingTimeInterval(-86_400), 50), (.now, rank)].map { date, rank in
            KeywordRankingCrawlSummary(id: UUID().uuidString, rank: rank, searchedAt: date, source: .appStoreWeb, resultCount: 60)
        }
    }

    @Test func chartStartsWithFiveKeywords() throws {
        let terms = ["Caf\u{E9}", "Cafe\u{301}"] + (3...10).map { "keyword \($0)" }
        let rows = terms.enumerated().map { index, term in
            let track = KeywordTrackSnapshot(identityKey: "123::\(term.lowercased())::us::iphone", appStoreID: 123, queryKey: "\(term.lowercased())::us::iphone", term: term, storefront: "us", platform: .iphone, rankingAppCount: nil, lastRefreshAt: .now, notes: "", statusMessage: nil, createdAt: .now)
            return KeywordWorkspaceRow(track: track, storefront: nil, metrics: nil, history: Self.checks(ofRank: index + 1), rankingApps: [])
        }
        let options = KeywordWorkspaceOptions()
        let page = KeywordWorkspacePage(RangedKeywords(rows, since: nil, sortOrder: options.sortOrder), options: options)
        #expect(page.chart?.lines.map(\.id) == rows.prefix(5).map { ExactText($0.id) })
        #expect(page.rows.count { $0.chartPlace != nil } == 5)
    }
}

@MainActor
struct RecoveredRankingListTests {
    @Test func sameDayRefreshMustNotRepurposeAnotherAppsRecoveredList() async throws {
        let page = SearchRankingPage(items: [SearchRankingItem(position: 1, appStoreID: 456, bundleID: nil, name: "Other", sellerName: nil)], source: .iTunesFallback)
        let context = try MCPTestContext(rankingProvider: StubMCPRankingProvider(pages: ["budget::us::iphone": page]), useRankingRefreshCoordinator: true)
        let first = try context.insertTrackedApp(appStoreID: 123, name: "Target")
        let second = try context.insertTrackedApp(appStoreID: 456, name: "Other")
        let track = try context.insertKeyword("budget", trackedApp: first.storeApp, storefront: "us")
        _ = try context.insertKeyword("budget", trackedApp: second.storeApp, storefront: "us")
        // The shape RankingSchemaV6Migrator.makeRecoveryCrawl emits for a tracked-only snapshot.
        try context.insertDailyRanking(track: track, rank: 1, resultCount: 1,
            searchedAt: isoDate("2026-05-07T10:00:00Z"), source: .iTunesFallback,
            rows: [RankingRow(position: 1, appStoreID: 123, name: "Target")])
        let before = try await context.service.listKeywordRankingHistory(appStoreID: 123, resultLimit: 10)
        #expect(before.items.flatMap(\.rankedApps).map(\.appStoreID) == ["123"])
        #expect(try await context.service.listKeywordRankingResults(appStoreID: 123).total == 0)
        let refreshed = try await context.service.refreshKeywordRankings(appStoreID: 456, limit: 1)
        #expect(refreshed.summary.refreshed == 1)
        let after = try await context.service.listKeywordRankingHistory(appStoreID: 123, resultLimit: 10)
        #expect(after.items.first?.rank == 1)
        #expect(after.items.first?.searchedAt == before.items.first?.searchedAt)
        let idsAfter = after.items.flatMap(\.rankedApps).map(\.appStoreID)
        #expect(idsAfter == ["123"])
        let secondHistory = try await context.service.listKeywordRankingHistory(appStoreID: 456, resultLimit: 10)
        #expect(secondHistory.items.flatMap(\.rankedApps).map(\.appStoreID) == ["456"])
        let db = ModelContext(context.container)
        let crawls = try db.fetch(FetchDescriptor<RankingCrawlRecord>())
        let keysAfter = crawls.map(\.observationKey)
        #expect(keysAfter.count == 2)
        #expect(crawls.filter(\.isTrackedRecovery).count == 1)
        let persistedLists = try RankingResultStore.lists(of: crawls, in: db).values.map { $0.apps.map(\.appStoreID) }
        #expect(Set(persistedLists) == [[123],[456]])
    }
}

/// A window's context can hold rows from before another process saved.
@MainActor
struct WindowCatalogWriteTests {
    @Test(arguments: [false, true])
    func keepsPageTextThatAnotherProcessSaved(addsApp: Bool) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-catalog-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("default.store")
        let container = try ModelContainerFactory.makePersistentModelContainer(at: url)
        let otherProcess = try ModelContainerFactory.makePersistentModelContainer(at: url)

        let page = ResolvedApp(
            appStoreID: 123, bundleID: nil, name: "Budget", sellerName: nil, iconURLString: "https://example.com/icon.png",
            screenshotURLs: ["https://example.com/page.png"], defaultPlatform: .iphone
        )
        let modelStore = BackgroundModelStore(modelContainer: container)
        let catalog = AppCatalogService(appResolver: StubMCPAppResolver(resolvedApps: [123: page]), modelStore: modelStore)
        let window = ModelContext(container)
        _ = try catalog.upsertStoreApp(
            from: ResolvedApp(appStoreID: 123, bundleID: nil, name: "Budget", sellerName: nil, defaultPlatform: .iphone),
            storefrontCode: "us", in: window
        )
        try window.save()
        #expect(try window.fetchCount(FetchDescriptor<StorefrontListingArchive>()) == 0)

        try ModelContainerFactory.withWriteTransaction(in: otherProcess) { context in
            _ = try catalog.upsertStoreApp(
                from: SearchRankingItem(
                    position: 1, appStoreID: 123, bundleID: nil, name: "Budget", sellerName: nil,
                    descriptionText: "Full description", releaseNotes: "Version 2"
                ),
                storefrontCode: "us", rankingSource: .iTunesFallback, fetchedAt: .now, requestedPlatform: .iphone, in: context
            )
        }
        if addsApp {
            let services = AppServices.mocked(
                httpClient: MockHTTPClient { _ in throw OpenASOError.networkUnavailable }, modelContainer: container
            )
            for _ in 1...2 {
                try await AppAdder(services: services).add(page, storefrontCode: "us", source: "search")
            }
            #expect(try ModelContext(otherProcess).fetchCount(FetchDescriptor<TrackedApp>()) == 1)
        } else {
            let icon = try await catalog.iconURLString(appStoreID: 123, storefrontCode: "us", in: window)
            #expect(icon == "https://example.com/icon.png")
        }

        let listing = try #require(StorefrontListingStore.listings(appStoreID: 123, in: ModelContext(otherProcess))["us"])
        #expect(listing.descriptionText == "Full description")
        #expect(listing.releaseNotes == "Version 2")
        #expect(!listing.screenshots.isEmpty)
    }
}
