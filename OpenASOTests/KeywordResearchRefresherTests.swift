import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchRefresherTests {
    private let project = makeProject()
    private let requests = ControlledResearchRequests()
    private let refresher: KeywordResearchRefresher
    private let log = Log()

    @MainActor
    private final class Log {
        var saved: [String] = []
        var finishCount = 0
    }

    init() {
        refresher = KeywordResearchRefresher(dependencies: requests.dependencies)
        refresher.onSave = { [log] in log.saved += $0.map(\.term) }
        refresher.onFinish = { [log] in log.finishCount += 1 }
    }

    private func keywords(_ terms: String..., country: String = "us") -> [KeywordResearchKeywordSnapshot] {
        terms.map { makeKeyword(project: project, term: $0, storefront: country) }
    }

    private func waitForEnd() async throws {
        try await eventually { !refresher.isRunning }
    }

    // MARK: Checks

    @Test
    func checksFourKeywordsAtATimeAndCountsThem() async throws {
        let keywords = keywords("1", "2", "3", "4", "5", "6")
        refresher.start(checks: keywords, popularity: [], policy: .requireNetwork)

        try await eventually { requests.checks.count == 4 }
        #expect(refresher.isRunning)
        #expect(refresher.progressText == "Checking 1 of 6")
        #expect(refresher.checkStates[keywords[0].id] == .checking)
        #expect(refresher.checkStates[keywords[5].id] == .waiting)

        requests.answerCheck("1")
        try await eventually { requests.checks.count == 5 }
        #expect(refresher.progressText == "Checking 2 of 6")
        #expect(refresher.checkStates[keywords[0].id] == nil)

        for term in ["2", "3", "4", "5", "6"] {
            try await eventually { requests.checks.contains(term) }
            requests.answerCheck(term)
        }
        try await waitForEnd()
        #expect(log.saved.sorted() == ["1", "2", "3", "4", "5", "6"])
        #expect(log.finishCount == 1)
        #expect(refresher.checkStates.isEmpty)
        #expect(refresher.failure.isEmpty)
        #expect(requests.popularity.isEmpty)
    }

    @Test
    func aStoppedRefreshKeepsWhatIsSaved() async throws {
        let keywords = keywords("1", "2", "3", "4", "5", "6")
        refresher.start(checks: keywords, popularity: keywords, policy: .requireNetwork)
        try await eventually { requests.checks.count == 4 && requests.popularity.count == 1 }
        requests.answerCheck("1", with: OpenASOError.unexpectedResponse)
        requests.answerCheck("2")
        try await eventually { log.saved == ["2"] && requests.checks.count == 6 }

        refresher.stop()
        #expect(!refresher.isRunning)
        #expect(Array(refresher.checkStates.keys) == [keywords[0].id])
        #expect(refresher.popularityIDs.isEmpty)
        #expect(log.finishCount == 1)

        // The App Store had answered this one already.
        requests.answerCheck("3")
        try await eventually { log.saved == ["2", "3"] && log.finishCount == 2 }
        for term in ["4", "5", "6"] { requests.answerCheck(term, with: CancellationError()) }
        requests.answerPopularity(with: CancellationError())
        #expect(!refresher.isRunning)
        #expect(refresher.failure.checks == [keywords[0]])
        #expect(refresher.failure.popularity.isEmpty)
    }

    @Test
    func newKeywordsJoinARunningRefresh() async throws {
        let first = keywords("1", "2")
        refresher.start(checks: first, popularity: [], policy: .requireNetwork)
        try await eventually { requests.checks.count == 2 }

        // The one that is on its way already is not checked twice.
        refresher.start(checks: keywords("3") + [first[1]], popularity: [], policy: .useFreshCache)
        try await eventually { requests.checks == ["1", "2", "3"] }
        #expect(refresher.progressText == "Checking 1 of 3")

        for term in ["1", "2", "3"] { requests.answerCheck(term) }
        try await waitForEnd()
        #expect(log.saved.sorted() == ["1", "2", "3"])
        #expect(log.finishCount == 1)
    }

    @Test
    func removedKeywordsLeaveTheRefresh() async throws {
        let keywords = keywords("1", "2", "3", "4", "5", "6")
        refresher.start(checks: keywords, popularity: keywords, policy: .requireNetwork)
        try await eventually { requests.checks.count == 4 }

        refresher.forget([keywords[0].id, keywords[5].id])
        try await eventually { requests.checks.count == 5 }
        #expect(refresher.progressText == "Checking 1 of 4")
        #expect(refresher.checkStates[keywords[0].id] == nil)
        #expect(!refresher.popularityIDs.contains(keywords[0].id))

        requests.answerCheck("1", with: CancellationError())
        requests.answerPopularity(with: OpenASOError.unexpectedResponse)
        for term in ["2", "3", "4", "5"] { requests.answerCheck(term) }
        try await waitForEnd()
        #expect(!requests.checks.contains("6"))
        #expect(refresher.failure.checks.isEmpty)
        #expect(refresher.failure.popularity.map(\.term) == ["2", "3", "4", "5"])
    }

    // MARK: Failures

    @Test
    func aFailedCheckKeepsItsReasonAndTheOthersGoOn() async throws {
        let keywords = keywords("1", "2")
        refresher.start(checks: keywords, popularity: [], policy: .requireNetwork)
        try await eventually { requests.checks.count == 2 }
        requests.answerCheck("1", with: OpenASOError.unexpectedResponse)
        requests.answerCheck("2")
        try await waitForEnd()

        #expect(refresher.checkStates == [
            keywords[0].id: .failed("The App Store didn't send results. Try again later.")
        ])
        #expect(refresher.failure.checks == [keywords[0]])
        #expect(log.saved == ["2"])

        // The next check of the same keyword starts from the beginning.
        refresher.start(checks: [keywords[0]], popularity: [], policy: .requireNetwork)
        #expect(refresher.failure.isEmpty)
        #expect(refresher.checkStates == [keywords[0].id: .checking])
        try await eventually { requests.checks.count == 3 }
        requests.answerCheck("1")
        try await waitForEnd()
        #expect(refresher.checkStates.isEmpty)
    }

    @Test(arguments: [OpenASOError.networkUnavailable, .rateLimited])
    func nothingElseIsAskedForWhenItWouldFailAsWell(error: OpenASOError) async throws {
        let keywords = keywords("1", "2", "3", "4", "5", "6")
        refresher.start(checks: keywords, popularity: [], policy: .requireNetwork)
        try await eventually { requests.checks.count == 4 }
        for term in ["1", "2", "3", "4"] { requests.answerCheck(term, with: error) }
        try await waitForEnd()

        #expect(requests.checks.count == 4)
        #expect(Set(refresher.failure.checks.map(\.term)) == ["1", "2", "3", "4", "5", "6"])
        #expect(log.finishCount == 0)
        // Every row says the same, whether somebody asked for it or not.
        let state = KeywordResearchKeywordRow.CheckState.failed(ErrorText.research(error).message)
        #expect(refresher.checkStates == Dictionary(uniqueKeysWithValues: keywords.map { ($0.id, state) }))
    }

    @Test
    func aKeywordThatIsGoneIsNoFailure() async throws {
        let keywords = keywords("1")
        refresher.start(checks: keywords, popularity: keywords, policy: .requireNetwork)
        try await eventually { requests.checks.count == 1 && requests.popularity.count == 1 }
        requests.answerCheck("1", with: KeywordResearchProjectStoreError.keywordNotFound(keywords[0].id))
        requests.answerPopularity(with: KeywordResearchProjectStoreError.projectNotFound(project.id))
        try await waitForEnd()

        #expect(refresher.failure.isEmpty)
        #expect(refresher.checkStates.isEmpty)
    }

    // MARK: Popularity

    @Test
    func popularityComesForOneCountryAfterTheOther() async throws {
        let american = keywords("1", "2")
        let german = keywords("3", country: "de")
        refresher.start(checks: [], popularity: american + german, policy: .useFreshCache)
        try await eventually { requests.popularity == [["3"]] }
        #expect(refresher.progressText == "Getting popularity")
        #expect(refresher.popularityIDs == Set((american + german).map(\.id)))

        requests.answerPopularity([makeMetric(keyword: german[0], score: 40)])
        try await eventually { requests.popularity == [["3"], ["1", "2"]] }
        #expect(refresher.popularityIDs == Set(american.map(\.id)))
        #expect(log.saved == ["3"])

        requests.answerPopularity([
            makeMetric(keyword: american[0], score: 50, disposition: .freshCache),
            makeMetric(keyword: american[1], score: nil, disposition: .notFound)
        ])
        try await waitForEnd()
        #expect(requests.policies == [.useFreshCache, .useFreshCache])
        // The second answer had nothing new.
        #expect(log.saved == ["3"])
        #expect(log.finishCount == 1)
        #expect(refresher.popularityNotes == [
            american[1].id: "Apple Ads didn't send popularity for this keyword. The next refresh asks again."
        ])
        #expect(refresher.failure.isEmpty)
    }

    @Test
    func aProblemOfTheAccountEndsTheRequestsForPopularity() async throws {
        let american = keywords("1")
        let german = keywords("2", country: "de")
        refresher.start(checks: [], popularity: american + german, policy: .requireNetwork)
        try await eventually { requests.popularity == [["2"]] }
        requests.answerPopularity([
            makeMetric(keyword: german[0], score: nil, issue: .init(code: .missingContextApp, message: "No app."))
        ])
        try await waitForEnd()

        #expect(requests.popularity.count == 1)
        #expect(refresher.failure.popularity == german + american)
        #expect(refresher.failure.text?.message == "No app.")
    }
}
