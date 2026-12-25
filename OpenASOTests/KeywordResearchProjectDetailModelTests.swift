import AppKit
import SwiftData
import SwiftUI
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchProjectDetailModelTests {
    private let container: ModelContainer
    private let backgroundStore: BackgroundModelStore
    private let store: KeywordResearchProjectStore
    private let requests = ControlledResearchRequests()

    init() throws {
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        backgroundStore = BackgroundModelStore(modelContainer: container)
        store = KeywordResearchProjectStore(backgroundModelStore: backgroundStore, now: { testDate })
    }

    /// A model of a new project with these keywords, loaded.
    private func makeModel(
        _ keywords: [KeywordResearchKeywordDraft] = [], isPopularityConnected: Bool = false
    ) async throws -> KeywordResearchProjectDetailModel {
        let project = try await store.createProject(name: "Next release")
        _ = try await store.addKeywords(keywords, to: project.generation)
        let model = KeywordResearchProjectDetailModel(
            project: project,
            store: store,
            refresher: KeywordResearchRefresher(dependencies: requests.dependencies),
            isPopularityConnected: { isPopularityConnected },
            now: { testDate }
        )
        await model.load()
        return model
    }

    private func draft(
        _ term: String, _ country: String = "us", _ platform: AppPlatform = .iphone, notes: String = ""
    ) -> KeywordResearchKeywordDraft {
        KeywordResearchKeywordDraft(term: term, storefront: country, platform: platform, notes: notes)
    }

    private func savePopularity(_ popularity: Int, for draft: KeywordResearchKeywordDraft) async throws {
        try await backgroundStore.write { modelContext in
            modelContext.insert(KeywordDailyMetric(
                queryKey: draft.queryKey, keyword: draft.term, storefront: draft.storefront, platform: draft.platform,
                popularityScore: popularity, difficultyScore: nil, source: .appleAdsPopularity, updatedAt: testDate
            ))
        }
    }

    private func saveCheck(of draft: KeywordResearchKeywordDraft, hoursAgo: Double) async throws {
        try await backgroundStore.write { modelContext in
            let query = try KeywordQuery.fetchOrInsert(
                term: draft.term, storefront: draft.storefront, platform: draft.platform, in: modelContext
            )
            modelContext.insert(RankingCrawlRecord(
                keyword: draft.term, storefront: draft.storefront, platform: draft.platform,
                observedAt: testDate.addingTimeInterval(-hoursAgo * 3_600), source: .appStoreWeb,
                resultCount: 0, query: query
            ))
        }
    }

    private func terms(_ model: KeywordResearchProjectDetailModel) -> [String] {
        model.rows.map(\.keyword.term)
    }

    // MARK: Load

    @Test
    func savedResultsAreThereWhenAProjectOpens() async throws {
        let notes = draft("meeting notes")
        try await savePopularity(55, for: notes)
        try await saveCheck(of: notes, hoursAgo: 2)
        let model = try await makeModel([draft("ai notetaker"), notes])

        #expect(model.hasLoaded)
        #expect(terms(model) == ["meeting notes", "ai notetaker"])
        #expect(model.rows[0].results.popularity == 55)
        #expect(model.rows[0].results.checkedAt == testDate.addingTimeInterval(-7_200))
        #expect(model.rows[1].results == KeywordResearchResults())
        #expect(requests.checks.isEmpty)
    }

    @Test
    func aDeletedProjectSaysSoAndKeepsItsRows() async throws {
        let model = try await makeModel([draft("meeting notes")])
        try await store.deleteProject(revision: model.project.revision)

        await model.load()
        #expect(model.loadFailure == ErrorText("This project no longer exists."))
        #expect(terms(model) == ["meeting notes"])
    }

    @Test
    func loadingAgainShowsChangesFromElsewhereAndKeepsTheTicks() async throws {
        let model = try await makeModel([draft("one"), draft("two")])
        let one = try #require(model.keywords.first { $0.term == "one" })
        let two = try #require(model.keywords.first { $0.term == "two" })
        model.tickedIDs = [one.id, two.id]
        model.selectedIDs = [one.id]

        _ = try await store.removeKeywords([one.generation], from: model.project.generation)
        _ = try await store.addKeywords([draft("three")], to: model.project.generation)
        await model.load()

        #expect(terms(model) == ["three", "two"])
        #expect(model.tickedIDs == [two.id])
        #expect(model.selectedIDs.isEmpty)
    }

    // MARK: Add and change

    @Test
    func newKeywordsAppearAtOnceAndGetTheirResults() async throws {
        let model = try await makeModel(isPopularityConnected: true)
        let checkedToday = draft("checked today")
        let checkedYesterday = draft("checked yesterday")
        try await saveCheck(of: checkedToday, hoursAgo: 23)
        try await saveCheck(of: checkedYesterday, hoursAgo: 25)
        try await savePopularity(40, for: checkedToday)

        let addition = try await model.add([draft("new"), checkedToday, checkedYesterday])

        #expect(addition.added.count == 3)
        #expect(terms(model) == ["checked today", "checked yesterday", "new"])
        #expect(model.rows[0].results.popularity == 40)
        #expect(model.project.updatedAt == addition.project.updatedAt)
        try await eventually { requests.checks.count == 2 && requests.popularity.count == 1 }
        #expect(requests.checks == ["new", "checked yesterday"])
        #expect(requests.popularity == [["new", "checked today", "checked yesterday"]])
        #expect(requests.policies == [.useFreshCache])
        #expect(model.rows.map(\.checkState) == [nil, .checking, .checking])
        #expect(model.rows.map(\.isLoadingPopularity) == [true, true, true])

        try await savePopularity(70, for: draft("new"))
        requests.answerPopularity(addition.added.map { makeMetric(keyword: $0, score: 70) })
        requests.answerCheck("checked yesterday")
        requests.answerCheck("new", with: OpenASOError.unexpectedResponse)
        try await eventually { !model.refresher.isRunning }
        #expect(terms(model) == ["new", "checked today", "checked yesterday"])
        #expect(model.rows[0].results.popularity == 70)
        #expect(model.rows[0].checkState?.isFailure == true)
    }

    @Test
    func withoutAnAppleAdsConnectionNobodyAsksForPopularity() async throws {
        let model = try await makeModel()
        try await model.add([draft("one")])
        try await eventually { requests.checks == ["one"] }
        requests.answerCheck("one")
        try await eventually { !model.refresher.isRunning }

        #expect(requests.popularity.isEmpty)
    }

    @Test
    func popularityComesOnceAppleAdsIsConnected() async throws {
        try await savePopularity(55, for: draft("one"))
        let model = try await makeModel([draft("one"), draft("two"), draft("three")], isPopularityConnected: true)

        model.getMissingPopularity()
        try await eventually { requests.popularity.count == 1 }
        #expect(requests.popularity == [["three", "two"]])
        #expect(requests.policies == [.useFreshCache])
        #expect(requests.checks.isEmpty)
        requests.answerPopularity()
        try await eventually { !model.refresher.isRunning }
    }

    @Test
    func aReloadWhileKeywordsAreAddedShowsThemOnce() async throws {
        let model = try await makeModel()
        for number in 1...20 {
            let keyword = draft("keyword \(number)")
            try await saveCheck(of: keyword, hoursAgo: 1)
            async let addition = model.add([keyword])
            async let reload: Void = model.load()
            _ = try await (addition, reload)
        }
        #expect(model.rows.count == 20)
        #expect(Set(model.rows.map(\.id)).count == 20)
    }

    /// From the first key with ⌘ on, SwiftUI keeps the action of a button as long as its title stays the same.
    @Test
    func commandReturnAddsTheTextOnScreen() async throws {
        let model = try await makeModel()
        let services = AppServices.mocked(
            httpClient: MockHTTPClient { _ in throw OpenASOError.networkUnavailable }, modelContainer: container
        )
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 720, height: 640), styleMask: .titled, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(
            rootView: KeywordResearchAddKeywordsSheet(model: model).environment(services)
        )
        window.layoutIfNeeded()
        let textView = try #require(window.contentView?.textView)
        func press(_ key: String) -> Bool {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0
            ).map(window.performKeyEquivalent) ?? false
        }

        textView.insertText("one, tw", replacementRange: textView.selectedRange())
        try await Task.sleep(for: .milliseconds(200))
        _ = press("c")
        textView.insertText("o", replacementRange: textView.selectedRange())
        try await eventually { press("\r") }

        try await eventually { model.rows.count == 2 }
        #expect(terms(model) == ["one", "two"])
        try await eventually { requests.checks.count == 2 }
        requests.answerCheck("one")
        requests.answerCheck("two")
        try await eventually { !model.refresher.isRunning }
    }

    @Test
    func aNewNoteNeedsNoNewResults() async throws {
        let model = try await makeModel([draft("one", notes: "Core")])
        let keyword = try #require(model.keywords.first)

        try await model.update(keyword, to: draft("one", notes: "Later"))

        #expect(model.keywords.map(\.notes) == ["Later"])
        #expect(model.rows.map(\.keyword.notes) == ["Later"])
        #expect(!model.refresher.isRunning)
    }

    @Test
    func anotherCountryGetsItsOwnResultsAndKeepsTheTick() async throws {
        try await savePopularity(55, for: draft("one"))
        let model = try await makeModel([draft("one")])
        let keyword = try #require(model.keywords.first)
        model.tickedIDs = [keyword.id]
        model.selectedIDs = [keyword.id]

        try await model.update(keyword, to: draft("one", "de"))

        let row = try #require(model.rows.first)
        #expect(model.rows.count == 1)
        #expect(row.countryName == "Germany")
        #expect(row.results.popularity == nil)
        #expect(model.tickedIDs == [row.id])
        #expect(model.selectedIDs == [row.id])
        try await eventually { requests.checks == ["one"] }
        requests.answerCheck("one")
        try await eventually { !model.refresher.isRunning }
    }

    // MARK: Remove

    @Test
    func removedKeywordsComeBackWithTheirResults() async throws {
        try await savePopularity(55, for: draft("one"))
        let model = try await makeModel([draft("one", notes: "Core"), draft("two")])
        let one = try #require(model.keywords.first { $0.term == "one" })
        model.tickedIDs = [one.id]

        let removed = await model.remove([one.id])
        #expect(removed == [one])
        #expect(terms(model) == ["two"])
        #expect(model.tickedIDs.isEmpty)

        await model.restore(removed)
        #expect(terms(model) == ["one", "two"])
        #expect(model.rows[0].id == one.id)
        #expect(model.rows[0].keyword.notes == "Core")
        #expect(model.rows[0].results.popularity == 55)
        #expect(!model.refresher.isRunning)
        #expect(model.changeFailure == nil)
    }

    @Test
    func aFailedRemovalSaysSo() async throws {
        let model = try await makeModel([draft("one")])
        try await store.deleteProject(revision: model.project.revision)

        #expect(await model.remove([model.keywords[0].id]).isEmpty)
        #expect(model.changeFailure == ErrorText("This project no longer exists."))
        #expect(terms(model) == ["one"])
        model.closeChangeFailure()
        #expect(model.changeFailure == nil)
    }

    // MARK: Refresh

    @Test
    func aRefreshAlwaysGetsNewResultsAndStartsAtTheTop() async throws {
        for (term, popularity) in [("one", 10), ("two", 20), ("three", 30)] {
            try await savePopularity(popularity, for: draft(term))
            try await saveCheck(of: draft(term), hoursAgo: 1)
        }
        let model = try await makeModel(["one", "two", "three"].map { draft($0) }, isPopularityConnected: true)
        let two = try #require(model.keywords.first { $0.term == "two" })

        model.refresh()
        try await eventually { requests.checks.count == 3 && requests.popularity.count == 1 }
        #expect(requests.checks == ["three", "two", "one"])
        #expect(requests.policies == [.requireNetwork])
        requests.answerCheck("one", with: OpenASOError.unexpectedResponse)
        requests.answerCheck("two")
        requests.answerCheck("three")
        requests.answerPopularity()
        try await eventually { !model.refresher.isRunning }

        // Only what failed.
        model.refreshFailedKeywords()
        try await eventually { requests.checks.count == 4 }
        #expect(requests.checks.last == "one")
        requests.answerCheck("one")
        try await eventually { !model.refresher.isRunning }

        model.refresh([two.id])
        try await eventually { requests.checks.count == 5 && requests.popularity.count == 2 }
        #expect(requests.checks.last == "two")
        #expect(requests.popularity.last == ["two"])
        requests.answerCheck("two")
        requests.answerPopularity()
        try await eventually { !model.refresher.isRunning }
    }

    @Test
    func savedValuesStayAfterAFailure() async throws {
        try await savePopularity(55, for: draft("one"))
        try await saveCheck(of: draft("one"), hoursAgo: 30)
        let model = try await makeModel([draft("one")], isPopularityConnected: true)

        model.refresh()
        #expect(model.rows[0].results.popularity == 55)
        try await eventually { requests.checks.count == 1 && requests.popularity.count == 1 }
        requests.answerCheck("one", with: OpenASOError.networkUnavailable)
        requests.answerPopularity(with: URLError(.notConnectedToInternet))
        try await eventually { !model.refresher.isRunning }

        #expect(model.rows[0].results.popularity == 55)
        #expect(model.rows[0].results.checkedAt == testDate.addingTimeInterval(-108_000))
        #expect(model.refresher.failure.text?.message == "Your Mac is offline. Connect to the internet and try again.")
    }

    // MARK: Search, sort, and ticks

    @Test
    func theSearchAndTheCountryLeaveOutRowsButNoTicks() async throws {
        let model = try await makeModel([draft("one", notes: "Core"), draft("two"), draft("one", "de")])
        #expect(!model.isFiltered)
        #expect(model.countryCounts.values == ["us": 2, "de": 1])

        model.tickAllRows(true)
        model.country = "us"
        #expect(terms(model) == ["one", "two"])
        #expect(model.isFiltered)
        #expect(model.areAllRowsTicked == true)
        model.searchText = "core"
        #expect(terms(model) == ["one"])
        model.tickAllRows(false)
        #expect(model.areAllRowsTicked == false)
        #expect(model.tickedIDs.count == 2)

        model.showAllKeywords()
        #expect(model.rows.count == 3)
        #expect(model.areAllRowsTicked == nil)
        #expect(!model.isFiltered)
    }

    @Test
    func theSpaceBarTicksAllSelectedRowsOrNone() async throws {
        let model = try await makeModel([draft("one"), draft("two")])
        let ids = Set(model.rows.map(\.id))
        model.tickedIDs = [model.rows[0].id]

        model.toggleTicks(of: ids)
        #expect(model.tickedIDs == ids)
        model.toggleTicks(of: ids)
        #expect(model.tickedIDs.isEmpty)
    }

    @Test
    func theCountryFilterEndsWithItsLastKeyword() async throws {
        let model = try await makeModel([draft("one"), draft("two", "de")])
        model.country = "de"
        #expect(terms(model) == ["two"])

        _ = await model.remove([model.rows[0].id])
        #expect(model.country == nil)
        #expect(terms(model) == ["one"])
    }

    @Test
    func theSortOrderOfTheTableIsUsed() async throws {
        let model = try await makeModel([draft("b"), draft("a"), draft("c")])
        model.sortOrder = [KeywordResearchKeywordRow.byKeyword]
        #expect(terms(model) == ["a", "b", "c"])
        model.sortOrder[0].order = .reverse
        #expect(terms(model) == ["c", "b", "a"])

        // Also for ticked keywords that the search hides.
        model.searchText = "a"
        let ids = Set(model.keywords.filter { $0.term != "b" }.map(\.id))
        #expect(model.sortedKeywords(ids).map(\.term) == ["c", "a"])
        #expect(model.sortedKeywords().map(\.term) == ["c", "b", "a"])
    }
}
