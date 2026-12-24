import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordSuggestionsModelTests {
    private let model = KeywordSuggestionsModel()
    private let stored = (1...10).map { (rank: Int) in KeywordSuggestion(keyword: "stored \(rank)", rank: rank) }
    private let fromApple = [KeywordSuggestion(keyword: "Stored 2", popularity: 70)]
        + (1...30).map { (index: Int) in KeywordSuggestion(keyword: "apple \(index)", popularity: 60 - index) }

    @Test
    func applesSuggestionsFollowThoseThatAreThereAlready() async throws {
        let apple = PausedAnswer(fromApple)
        choose(["us"])
        await load { _ in try await apple.value() }

        let before = shown
        #expect(before == (1...6).map { "stored \($0)" })
        #expect(model.isLooking)

        await apple.resume()
        try await eventually { !model.isLooking }
        #expect(Array(shown.prefix(6)) == before)
        #expect(shown[6] == "apple 1")
        #expect(shown.count == 20)
        #expect(!shown.contains("Stored 2"))
    }

    @Test
    func withoutAppleAdsTheOthersShowAtOnce() async {
        choose(["us"])
        await load(askApple: nil)

        #expect(!model.isLooking)
        #expect(shown == stored.map(\.keyword))
    }

    @Test
    func aFailedRequestLeavesTheOthers() async throws {
        choose(["us"])
        await load { _ in throw OpenASOError.providerUnavailable("HTTP 503") }

        try await eventually { !model.isLooking }
        #expect(shown == stored.map(\.keyword))
    }

    @Test
    func appleIsAskedOncePerCountry() async throws {
        let count = Counter()
        let ask: KeywordSuggestionsModel.Load = { market in
            await count.add(market.country)
            return []
        }
        for (country, platform) in [("us", AppPlatform.iphone), ("us", .ipad), ("de", .iphone), ("us", .iphone)] {
            choose([country], on: platform)
            await load(ask)
            try await eventually { !model.isLooking }
        }
        #expect(await count.values == ["us", "de"])
    }

    @Test
    func theCountryStaysWhileItIsTicked() {
        choose(["de"])
        choose(["us", "de"])
        #expect(model.market?.country == "de")
        choose(["us", "gb"])
        #expect(model.market?.country == "us")
        choose([])
        #expect(model.market == nil)
        #expect(shown.isEmpty)
    }

    @Test
    func knownKeywordsAreLeftOut() async {
        choose(["us"])
        await load(askApple: nil)

        let suggestions = model.suggestions { suggestion, market in
            market.country == "us" && suggestion.keyword == "stored 1"
        }
        #expect(suggestions.first?.keyword == "stored 2")
    }

    // MARK: - Helpers

    private var shown: [String] {
        model.suggestions { _, _ in false }.map(\.keyword)
    }

    private func choose(_ countries: [String], on platform: AppPlatform = .iphone) {
        model.choose(from: countries, appStoreID: 1, platform: platform)
    }

    private func load(_ ask: @escaping KeywordSuggestionsModel.Load) async {
        await load(askApple: ask)
    }

    private func load(askApple: KeywordSuggestionsModel.Load?) async {
        await model.load(stored: { [stored] _ in stored }, askApple: askApple, delay: .zero)
    }
}

private actor Counter {
    private(set) var values: [String] = []

    func add(_ value: String) { values.append(value) }
}

/// An answer that comes after `resume`.
private actor PausedAnswer {
    private let answer: [KeywordSuggestion]
    private var isPaused = true
    private var waiter: CheckedContinuation<Void, Never>?

    init(_ answer: [KeywordSuggestion]) { self.answer = answer }

    func value() async throws -> [KeywordSuggestion] {
        if isPaused { await withCheckedContinuation { waiter = $0 } }
        return answer
    }

    func resume() {
        isPaused = false
        waiter?.resume()
    }
}
