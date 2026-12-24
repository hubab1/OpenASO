import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppSearchModelTests {
    private let resolver = StubResolver()
    private let model: AppSearchModel

    init() {
        model = AppSearchModel(resolver: resolver) { [otter.appStoreID] }
    }

    @Test
    func asksAppleOnlyWhenASearchStarts() async throws {
        model.countryCode = "de"
        model.device = .mac
        model.text = "otter"
        #expect(model.status == .idle)

        model.search()
        #expect(model.status == .searching)
        try await answer(1, with: [otter, pages])

        #expect(await resolver.requests.values == ["search otter, de, mac"])
        let results = try #require(model.results)
        #expect(results.search == AppSearch(input: .name("otter"), countryCode: "de", device: .mac))
        #expect(results.apps == [otter, pages])
        #expect(results.trackedIDs == [otter.appStoreID])
        #expect(model.highlightedID == nil)
    }

    @Test
    func anotherCountryOrDeviceSearchesAgainAtOnce() async throws {
        model.text = "otter"
        model.search()
        try await answer(1, with: [otter])

        model.countryCode = "de"
        #expect(model.status == .searching)
        #expect(model.results?.search.countryCode == "us")
        try await answer(2, with: [pages])
        #expect(model.results?.search.countryCode == "de")

        model.device = .ipad
        #expect(model.status == .searching)
        try await answer(3, with: [otter])

        #expect(await resolver.requests.values == ["search otter, us, iphone", "search otter, de, iphone", "search otter, de, ipad"])
    }

    @Test
    func aLateAnswerNeverReplacesANewerOne() async throws {
        model.text = "otter"
        model.search()
        await resolver.answers.waitForCallCount(1)
        model.countryCode = "de"
        await resolver.answers.waitForCallCount(2)
        model.countryCode = "fr"
        await resolver.answers.waitForCallCount(3)

        // The first answer comes while the newest search still runs, the second one after it.
        await resolver.answers.succeed(at: 0, with: [otter])
        await resolver.answers.succeed(at: 1, with: [pages])
        try await eventually { model.status == .finished }
        await resolver.answers.fail(at: 0, with: URLError(.timedOut))
        try await Task.sleep(for: .milliseconds(50))

        #expect(model.status == .finished)
        #expect(model.results?.search.countryCode == "fr")
        #expect(model.results?.apps == [pages])
    }

    @Test
    func pressingReturnTwiceAsksAppleOnce() async throws {
        model.text = "otter"
        model.search()
        model.search()
        model.text = " otter "
        model.search()
        try await answer(1, with: [otter])

        #expect(await resolver.answers.callCount == 1)
    }

    @Test
    func aFailedSearchKeepsTheOldResultsAndCanBeRepeated() async throws {
        model.text = "otter"
        model.search()
        try await answer(1, with: [otter])

        model.countryCode = "de"
        await resolver.answers.waitForCallCount(2)
        await resolver.answers.fail(at: 0, with: URLError(.notConnectedToInternet))
        try await eventually { model.status != .searching }
        #expect(model.status == .failed(ErrorText("Your Mac is offline. Connect to the internet and try again.")))
        #expect(model.results?.search.countryCode == "us")

        model.search()
        #expect(model.status == .searching)
        try await answer(3, with: [pages])
        #expect(model.results?.search.countryCode == "de")
    }

    @Test
    func anEmptyFieldStartsOver() async throws {
        model.text = "otter"
        model.search()
        try await answer(1, with: [otter])
        model.device = .ipad
        await resolver.answers.waitForCallCount(2)

        model.text = " "
        #expect(model.status == .idle)
        #expect(model.results == nil)
        #expect(!model.canSearch)

        await resolver.answers.succeed(at: 0, with: [otter])
        model.countryCode = "de"
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.status == .idle)
        #expect(await resolver.answers.callCount == 2)
    }

    @Test
    func aLinkShowsExactlyItsApp() async throws {
        model.text = "https://apps.apple.com/de/app/pages/id361309726"
        model.search()
        try await answer(1, with: [pages])

        #expect(await resolver.requests.values == ["lookup 361309726, us"])
        #expect(model.results?.apps == [pages])
        #expect(model.highlightedID == pages.appStoreID)
    }

    @Test
    func aLinkToAnAppThatIsNotThereFindsNothing() async throws {
        model.text = "361309726"
        model.search()
        try await answer(1, with: [])

        #expect(model.results?.apps.isEmpty == true)
        #expect(model.highlightedID == nil)
    }

    @Test
    func otherLinksAreExplainedWithoutAskingApple() async throws {
        model.text = "otter"
        model.search()
        try await answer(1, with: [otter])

        model.text = "https://apps.apple.com/us/developer/apple/id284417353"
        model.search()
        #expect(model.status == .unsupported(.developer))
        #expect(model.results == nil)

        model.text = "pages"
        #expect(model.status == .idle)
        #expect(await resolver.answers.callCount == 1)
    }

    @Test
    func theArrowKeysMoveThroughTheResults() async throws {
        #expect(!model.highlightNext())

        model.text = "otter"
        model.search()
        try await answer(1, with: [otter, pages])
        #expect(!model.highlightPrevious())

        #expect(model.highlightNext())
        #expect(model.highlightedApp == otter)
        #expect(model.highlightNext())
        #expect(model.highlightNext())
        #expect(model.highlightedApp == pages)
        #expect(model.highlightPrevious())
        #expect(model.highlightedApp == otter)
        #expect(model.highlightPrevious())
        #expect(model.highlightedID == nil)

        #expect(model.highlightNext())
        model.text = "otter notes"
        #expect(model.highlightedID == nil)

        #expect(model.highlightNext())
        model.device = .ipad
        #expect(model.highlightedID == nil)
        #expect(!model.highlightNext())
    }

    /// Answers the newest request, which is the only one that waits. `count` says how many there were so far.
    private func answer(_ count: Int, with apps: [ResolvedApp]) async throws {
        await resolver.answers.waitForCallCount(count)
        await resolver.answers.succeed(at: 0, with: apps)
        try await eventually { model.status != .searching }
    }
}

struct AppSearchTextTests {
    @Test
    func countsTheAppsThatWereFound() {
        #expect(summary(appCount: 1) == "1 app found · Germany")
        #expect(summary(appCount: 22) == "22 apps found · Germany")
        #expect(summary(appCount: 25) == "First 25 apps · Germany")
    }

    @Test
    func aMacAppStaysAMacApp() {
        let macApp = ResolvedApp(
            appStoreID: 1_289_583_905, bundleID: nil, name: "Pixelmator Pro", sellerName: "Apple Inc.", defaultPlatform: .mac
        )
        let search = AppSearch(input: .app(id: 1_289_583_905, countryInLink: nil), countryCode: "us", device: .ipad)

        #expect(search.device(of: macApp) == .mac)
        #expect(search.device(of: pages) == .ipad)
    }

    @Test
    func tellsSearchesFromLinks() {
        #expect(AppSearch(input: .name("pages"), countryCode: "us", device: .iphone).source == "search")
        #expect(AppSearch(input: .app(id: 361_309_726, countryInLink: nil), countryCode: "us", device: .iphone).source == "manual")
    }

    @Test
    func namesWhatWasNotFoundAndWhere() {
        let name = NoAppsText(AppSearch(input: .name("meeting nots"), countryCode: "de", device: .ipad))
        #expect(name.title == "No Results for “meeting nots”")
        #expect(name.place == "iPad · Germany")

        let sameCountry = NoAppsText(AppSearch(input: .app(id: 361_309_726, countryInLink: "de"), countryCode: "de", device: .iphone))
        #expect(sameCountry.place == "App ID 361309726 · Germany")
        #expect(sameCountry.countryInLink == nil)

        let otherCountry = NoAppsText(AppSearch(input: .app(id: 361_309_726, countryInLink: "jp"), countryCode: "de", device: .iphone))
        #expect(otherCountry.countryInLink?.name == "Japan")
        #expect(otherCountry.advice.contains("another country"))
    }

    @Test
    func failuresSayWhatToDo() {
        #expect(ErrorText(appSearchError: URLError(.notConnectedToInternet)).message.hasPrefix("Your Mac is offline."))
        #expect(ErrorText(appSearchError: URLError(.timedOut)).message.hasPrefix("The App Store didn't answer."))
        #expect(ErrorText(appSearchError: OpenASOError.rateLimited).message.hasPrefix("Apple is limiting requests"))
        #expect(ErrorText(appSearchError: OpenASOError.decodingFailed).message.contains("OpenASO update"))

        let serverError = ErrorText(appSearchError: OpenASOError.providerUnavailable("HTTP 503"))
        #expect(serverError.message == "The App Store didn't send results. Try again in a few minutes.")
        #expect(serverError.details == "HTTP 503")
    }

    private func summary(appCount: Int) -> String {
        AppSearchResults(
            search: AppSearch(input: .name("pages"), countryCode: "de", device: .iphone),
            apps: Array(repeating: pages, count: appCount),
            trackedIDs: []
        ).summary
    }
}

private let otter = ResolvedApp(
    appStoreID: 1_276_437_113, bundleID: nil, name: "Otter Transcribe Voice Notes", sellerName: "Otter.ai, Inc.",
    defaultPlatform: .iphone
)
private let pages = ResolvedApp(
    appStoreID: 361_309_726, bundleID: nil, name: "Pages: Create Documents", sellerName: "Apple Inc.", defaultPlatform: .iphone
)

/// Writes down what it is asked and answers when the test wants it to, also after the search was cancelled.
private final class StubResolver: AppResolver {
    let requests = Recorder<String>()
    let answers = ControlledOperation<[ResolvedApp]>()

    func resolve(appStoreID: Int64, storefrontCode: String) async throws -> ResolvedApp {
        await requests.record("lookup \(appStoreID), \(storefrontCode)")
        guard let app = try await answers.call().first else { throw OpenASOError.appNotFound }
        return app
    }

    func searchApps(named query: String, storefrontCode: String, limit: Int) async throws -> [ResolvedApp] {
        try await searchApps(named: query, storefrontCode: storefrontCode, platform: .iphone, limit: limit)
    }

    func searchApps(
        named query: String, storefrontCode: String, platform: AppPlatform, limit: Int
    ) async throws -> [ResolvedApp] {
        await requests.record("search \(query), \(storefrontCode), \(platform.rawValue)")
        return try await answers.call()
    }
}
