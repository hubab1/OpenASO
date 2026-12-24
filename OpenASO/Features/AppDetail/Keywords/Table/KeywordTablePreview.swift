import SwiftData
import SwiftUI

/// The keyword page with sample keywords.
struct KeywordTablePreview: View {
    let previewContainer: OpenASOPreviewContainer<(rows: [KeywordWorkspaceRow], trackedAppStoreID: Int64)>
    let services: AppServices
    private let workspace: KeywordWorkspaceModel
    private let options = AppDetailOptions()
    private let table = KeywordTableState()
    private let refresh = AppDetailRefreshModel()
    private let navigation = MainNavigation()
    private let undoOffer = UndoOffer()

    init() {
        let previewContainer = OpenASOPreviewContainer(seed: Self.seed)
        let rows = KeywordWorkspaceProjection.orderedRows(previewContainer.seedData.rows)
        self.previewContainer = previewContainer
        self.services = AppServices.mocked(
            httpClient: PreviewHTTPClient(),
            modelContainer: previewContainer.modelContainer
        )
        self.workspace = KeywordWorkspaceModel(appStoreID: previewContainer.seedData.trackedAppStoreID) { _ in
            KeywordWorkspaceContent(rows: rows)
        }
    }

    var rows: [KeywordWorkspaceRow] {
        previewContainer.seedData.rows
    }

    var trackedAppStoreID: Int64 {
        previewContainer.seedData.trackedAppStoreID
    }

    var body: some View {
        AppKeywordsView(
            app: AppDetailRefreshAppSnapshot(
                appStoreID: trackedAppStoreID, bundleID: nil, name: "ChatGPT", subtitle: nil, sellerName: nil,
                defaultPlatform: .iphone
            ),
            workspace: workspace,
            table: table,
            storefront: options.storefront,
            searchText: options.searchText,
            state: options.keywordState
        )
        .undoBar(undoOffer)
        .environment(options)
        .environment(refresh)
        .environment(navigation)
        .environment(undoOffer)
        .task { await workspace.reload() }
        .frame(width: 1280, height: 760)
        .padding(24)
        .openASOPreviewEnvironment(previewContainer)
    }

    private static func seed(
        in modelContext: ModelContext
    ) -> (rows: [KeywordWorkspaceRow], trackedAppStoreID: Int64) {
        let trackedApp = TrackedApp(
            appStoreID: 6448311069,
            bundleID: "com.openai.chat",
            name: "ChatGPT",
            subtitle: "AI chatbot for writing and learning",
            sellerName: "OpenAI",
            defaultPlatform: .iphone
        )
        let storefronts = [
            Storefront(code: "us", name: "United States", flagEmoji: "US", languageCode: "en"),
            Storefront(code: "gb", name: "United Kingdom", flagEmoji: "GB", languageCode: "en"),
            Storefront(code: "ca", name: "Canada", flagEmoji: "CA", languageCode: "en"),
            Storefront(code: "au", name: "Australia", flagEmoji: "AU", languageCode: "en"),
            Storefront(code: "de", name: "Germany", flagEmoji: "DE", languageCode: "de"),
            Storefront(code: "ao", name: "Angola", flagEmoji: "AO", languageCode: "pt")
        ]
        let storefrontByCode = Dictionary(uniqueKeysWithValues: storefronts.map { ($0.code, $0) })
        let competitors = [
            PreviewRankedApp(appStoreID: trackedApp.appStoreID, name: trackedApp.name, subtitle: trackedApp.subtitle, sellerName: trackedApp.sellerName ?? "OpenAI"),
            PreviewRankedApp(appStoreID: 310633997, name: "Google", subtitle: "Search, images and AI chatbot help", sellerName: "Google LLC"),
            PreviewRankedApp(appStoreID: 1444383602, name: "Perplexity", subtitle: "Ask anything with AI search", sellerName: "Perplexity AI, Inc."),
            PreviewRankedApp(appStoreID: 1668000334, name: "Microsoft Copilot", subtitle: "Your everyday AI companion", sellerName: "Microsoft Corporation"),
            PreviewRankedApp(appStoreID: 6479726147, name: "Claude", subtitle: "AI assistant for deep work", sellerName: "Anthropic PBC"),
            PreviewRankedApp(appStoreID: 284882215, name: "Facebook", subtitle: "Explore social communities", sellerName: "Meta Platforms, Inc.")
        ]
        let fixtures = [
            PreviewKeywordFixture(
                term: "ai chatbot",
                storefrontCode: "us",
                popularity: 92,
                difficulty: 64,
                ranks: [19, 12, 8, 5, 3, 2, 1],
                note: "High-volume tracked keyword.",
                topApps: [0, 2, 3, 4, 1]
            ),
            PreviewKeywordFixture(
                term: "essay writer",
                storefrontCode: "us",
                popularity: 88,
                difficulty: 83,
                ranks: [7, 7, 8, 8, 9, 11, 12],
                note: "Competitive SERP with paid acquisition pressure.",
                topApps: [2, 3, 0, 4, 1]
            ),
            PreviewKeywordFixture(
                term: "homework help",
                storefrontCode: "gb",
                popularity: 76,
                difficulty: 71,
                ranks: [34, 31, 30, 28, 25, 21, 16],
                note: "Moving steadily after metadata update.",
                topApps: [3, 0, 2, 4, 1]
            ),
            PreviewKeywordFixture(
                term: "ai image generator",
                storefrontCode: "ca",
                popularity: 84,
                difficulty: 91,
                ranks: [42, 39, 44, 36, 38, 29, 24],
                note: "Volatile but improving.",
                topApps: [1, 2, 4, 0, 3]
            ),
            PreviewKeywordFixture(
                term: "translate app",
                storefrontCode: "de",
                popularity: 63,
                difficulty: 42,
                ranks: [14, 14, 14, 14, 14, 14, 14],
                note: "Stable position across the week.",
                topApps: [1, 0, 3, 2, 4]
            ),
            PreviewKeywordFixture(
                term: "voice assistant",
                storefrontCode: "au",
                popularity: 70,
                difficulty: 67,
                ranks: [22, 18, 19, 17, 14, 18, 23],
                note: "Lost ground after weekend refresh.",
                topApps: [3, 1, 4, 0, 2]
            ),
            PreviewKeywordFixture(
                term: "productivity ai",
                storefrontCode: "us",
                popularity: 58,
                difficulty: 46,
                ranks: [nil],
                errorMessage: "Lookup failed",
                note: "Latest refresh returned a provider error.",
                topApps: []
            ),
            PreviewKeywordFixture(
                term: "study planner",
                storefrontCode: "gb",
                popularity: 41,
                difficulty: 25,
                ranks: [51, 48, 45, 43, 41, 37, 33],
                note: "Lower volume, easier ranking opportunity.",
                resultCount: 75,
                topApps: [0, 4, 2, 3]
            ),
            PreviewKeywordFixture(
                term: "meeting notes",
                storefrontCode: "ca",
                popularity: 55,
                difficulty: 58,
                ranks: [5, 5, 6, 5, 5, 6, 5],
                note: nil,
                topApps: [0, 3, 2, 4, 1]
            ),
            PreviewKeywordFixture(
                term: "chat bot free",
                storefrontCode: "us",
                popularity: 96,
                difficulty: 94,
                ranks: [2, 3, 4, 4, 5, 7, 9],
                popularityUpdatedAt: Calendar.current.date(byAdding: .day, value: -8, to: .now) ?? .now,
                note: "High intent, rank softened this week.",
                topApps: [2, 0, 4, 3, 1]
            ),
            PreviewKeywordFixture(
                term: "ai keyboard",
                storefrontCode: "au",
                popularity: nil,
                difficulty: 39,
                ranks: [28, 26, 22, 23, 19, 17, 15],
                errorMessage: "Connect an Apple Ads web session in Settings.",
                note: "Popularity score unavailable.",
                topApps: [4, 0, 2, 3]
            ),
            PreviewKeywordFixture(
                term: "business planner",
                storefrontCode: "ao",
                popularity: nil,
                difficulty: nil,
                ranks: [nil],
                errorMessage: "Apple Ads does not support keyword popularity in Angola.",
                statusMessage: "Popularity unavailable. Apple Ads does not support keyword popularity in Angola.",
                note: "Unsupported Apple Ads popularity storefront.",
                topApps: []
            ),
            PreviewKeywordFixture(
                term: "grammar checker",
                storefrontCode: "de",
                popularity: 79,
                difficulty: nil,
                ranks: [],
                note: "Waiting for first rank capture.",
                topApps: []
            )
        ]

        modelContext.insert(trackedApp)
        storefronts.forEach(modelContext.insert)

        let rows = fixtures.map { fixture in
            let storefront = storefrontByCode[fixture.storefrontCode]
            let storefrontDefinition = storefront.map {
                StorefrontDefinition(
                    code: $0.code,
                    name: $0.name,
                    flagEmoji: $0.flagEmoji,
                    title: $0.title
                )
            }
            let query = try! KeywordQuery.fetchOrInsert(
                term: fixture.term,
                storefront: fixture.storefrontCode,
                platform: .iphone,
                in: modelContext
            )
            let track = TrackedAppKeyword(
                term: fixture.term,
                storefront: fixture.storefrontCode,
                platform: .iphone,
                trackedApp: trackedApp,
                query: query
            )
            track.notes = fixture.note ?? ""
            track.statusMessage = fixture.statusMessage ?? fixture.errorMessage.map { "Popularity failed to fetch. \($0)" }
            let metrics = KeywordDailyMetric(
                queryKey: track.queryKey,
                keyword: track.term,
                storefront: track.storefront,
                platform: track.platform,
                popularityScore: fixture.popularity,
                difficultyScore: fixture.difficulty,
                source: .appleAdsPopularity,
                updatedAt: fixture.popularityUpdatedAt
            )
            let snapshots = fixture.ranks.enumerated().map { offset, rank in
                TrackedKeywordDailyRanking(
                    rank: rank,
                    searchedAt: Calendar.current.date(
                        byAdding: .day,
                        value: offset - max(fixture.ranks.count - 1, 0),
                        to: .now
                    ) ?? .now,
                    source: .appStoreWeb,
                    resultCount: fixture.resultCount,
                    errorMessage: rank == nil ? fixture.errorMessage : nil,
                    keywordTrack: track
                )
            }

            trackedApp.keywordTracks.append(track)
            modelContext.insert(track)
            modelContext.insert(metrics)
            snapshots.forEach {
                track.snapshots.append($0)
                modelContext.insert($0)
            }

            if let latestSnapshot = snapshots.last {
                fixture.topApps.enumerated().forEach { position, competitorIndex in
                    let app = competitors[competitorIndex]
                    let result = TrackedKeywordRankedResult(
                        position: position + 1,
                        appStoreID: app.appStoreID,
                        bundleID: nil,
                        name: app.name,
                        subtitle: app.subtitle,
                        sellerName: app.sellerName,
                        snapshot: latestSnapshot
                    )
                    latestSnapshot.topResults.append(result)
                    modelContext.insert(result)
                }
            }

            return KeywordWorkspaceRow(
                track: track,
                storefront: storefrontDefinition,
                metrics: metrics,
                latestSnapshot: snapshots.last,
                trendSnapshots: snapshots,
                rankingApps: Array(snapshots.last?.topResults.prefix(5) ?? [])
            )
        }
        try? modelContext.save()
        return (rows, trackedApp.appStoreID)
    }

    private struct PreviewKeywordFixture {
        let term: String
        let storefrontCode: String
        let popularity: Int?
        let difficulty: Int?
        let ranks: [Int?]
        let errorMessage: String?
        let statusMessage: String?
        let popularityUpdatedAt: Date
        let note: String?
        let resultCount: Int
        let topApps: [Int]

        init(
            term: String,
            storefrontCode: String,
            popularity: Int?,
            difficulty: Int?,
            ranks: [Int?],
            errorMessage: String? = nil,
            statusMessage: String? = nil,
            popularityUpdatedAt: Date = .now,
            note: String?,
            resultCount: Int = 50,
            topApps: [Int]
        ) {
            self.term = term
            self.storefrontCode = storefrontCode
            self.popularity = popularity
            self.difficulty = difficulty
            self.ranks = ranks
            self.errorMessage = errorMessage
            self.statusMessage = statusMessage
            self.popularityUpdatedAt = popularityUpdatedAt
            self.note = note
            self.resultCount = resultCount
            self.topApps = topApps
        }
    }

    private struct PreviewRankedApp {
        let appStoreID: Int64
        let name: String
        let subtitle: String?
        let sellerName: String
    }
}
