import Foundation
import SwiftData
import Testing
@testable import OpenASO

struct KeywordPhrasesTests {
    @Test
    func phrasesStayInsideOnePartOfTheName() {
        #expect(KeywordPhrases.suggestions(name: "Granola - AI Meeting Notes", subtitle: "Notes for back-to-back meetings") == [
            "granola", "ai meeting notes", "ai meeting", "meeting notes", "back meetings",
        ])
        #expect(KeywordPhrases.suggestions(name: "Things 3", subtitle: "To-Do List | Planner") == [
            "things 3", "to do list", "planner",
        ])
        #expect(KeywordPhrases.suggestions(name: "Granola", subtitle: "AI notes with Google Calendar") == [
            "granola", "ai notes", "google calendar",
        ])
    }

    @Test
    func longSentencesAndEmptyTextsAreNoKeywords() {
        #expect(KeywordPhrases.suggestions(name: "Minutes", subtitle: "The best way to remember every call") == [
            "minutes", "remember every", "every call",
        ])
        #expect(KeywordPhrases.suggestions(name: "Go", subtitle: nil).isEmpty)
        #expect(KeywordPhrases.suggestions(name: "議事録", subtitle: nil) == ["議事録"])
    }
}

struct KeywordScriptTests {
    @Test
    func lettersOfOtherLanguagesAreUnusual() {
        #expect(KeywordScript.isUsual("café notes 2", in: "us"))
        #expect(KeywordScript.isUsual("議事録 ai", in: "jp"))
        #expect(KeywordScript.isUsual("メモ帳", in: "jp"))
        #expect(KeywordScript.isUsual("заметки", in: "ru"))
        #expect(!KeywordScript.isUsual("заметки", in: "de"))
        #expect(!KeywordScript.isUsual("ملاحظات", in: "us"))
    }
}

@MainActor
struct KeywordMarketSuggestionsTests {
    private let modelStore: BackgroundModelStore
    private let market = KeywordMarket(appStoreID: 1, country: "us", platform: .iphone)

    init() throws {
        modelStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
    }

    @Test
    func searchesThatFoundTheAppComeBeforePhrases() async throws {
        try await modelStore.write { modelContext in
            let app = makeTrackedApp(1, name: "Granola - Meeting Notes")
            modelContext.insert(app)
            try addSearch("call summary", rank: 12, in: modelContext)
            try addSearch("standup", rank: 3, in: modelContext)
            try addSearch("mitschrift", country: "de", rank: 1, in: modelContext)
            try addSearch("notebook", platform: .mac, rank: 1, in: modelContext)
            modelContext.insert(KeywordDailyMetric(
                queryKey: "meeting notes::us::iphone", keyword: "meeting notes", storefront: "us", platform: .iphone,
                popularityScore: 64, difficultyScore: nil, source: .appleAdsPopularity
            ))
            _ = try TrackedKeywordWriter.add([.init(term: "standup", storefront: "us", platform: .iphone)], toApp: 1, in: modelContext)
        }

        let suggestions = try await KeywordSuggestionService().storedSuggestions(for: market, using: modelStore)

        #expect(suggestions == [
            KeywordSuggestion(keyword: "call summary", rank: 12),
            KeywordSuggestion(keyword: "granola"),
            KeywordSuggestion(keyword: "meeting notes", popularity: 64),
        ])
    }

    @Test
    func popularityIsShownOnlyWhereAppleHasOne() async throws {
        let api = StaticAppleAdsPlatformAPI(apps: [], popularityRows: [
            row("voice notes", 42), row("ملاحظات", 90), row("memo", 71),
        ], keywordSuggestionRows: [
            "us": [
                .init(keyword: "ملاحظات", suggestionScore: 9), .init(keyword: "unknown", suggestionScore: 99),
                .init(keyword: "voice notes", suggestionScore: 1), .init(keyword: "Memo", suggestionScore: nil),
            ],
        ])
        let services = AppServices.mocked(httpClient: PreviewHTTPClient(), appleAdsPlatformAPI: api)
        let credentials = AppleAdsCredentials(clientID: "client", teamID: "team", keyID: "key", privateKey: "private")
        try services.appleAdsCredentialStore.saveAPICredentials(credentials)
        let suggester = AppleAdsKeywordSuggester(
            api: api, credentials: credentials, metricsService: services.keywordMetricsService
        )

        #expect(try await suggester.suggestions(forApp: 1, country: "us") == [
            KeywordSuggestion(keyword: "Memo", popularity: 71),
            KeywordSuggestion(keyword: "voice notes", popularity: 42),
            KeywordSuggestion(keyword: "unknown"),
            // Few people in the country can read it.
            KeywordSuggestion(keyword: "ملاحظات", popularity: 90),
        ])
    }

    private func row(_ keyword: String, _ popularity: Int) -> AppleAdsSearchTermPopularity {
        AppleAdsSearchTermPopularity(
            searchTerm: keyword, countryOrRegion: "US", genre: "Productivity", week: "2026-05-02",
            month: nil, rankInGenre: nil, popularityInGenre: nil, popularity1to100: popularity, popularity1to5: nil
        )
    }
}

/// A search from an hour ago that found app 1.
private func addSearch(
    _ keyword: String, country: String = "us", platform: AppPlatform = .iphone, rank: Int, in modelContext: ModelContext
) throws {
    let search = RankingCrawlRecord(
        keyword: keyword, storefront: country, platform: platform, observedAt: .now.addingTimeInterval(-3600),
        source: .appStoreWeb, resultCount: 50,
        query: try KeywordQuery.fetchOrInsert(term: keyword, storefront: country, platform: platform, in: modelContext)
    )
    try addRankedApp(
        position: rank, appStoreID: 1, bundleID: nil, name: "Granola", sellerName: nil, to: search, in: modelContext
    )
    modelContext.insert(search)
}
