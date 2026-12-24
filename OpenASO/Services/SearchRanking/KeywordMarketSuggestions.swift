import Foundation
import SwiftData

/// An app in the App Store of one country, on one device.
struct KeywordMarket: Hashable, Sendable {
    let appStoreID: Int64
    /// The code of the country, such as "us".
    let country: String
    let platform: AppPlatform
}

/// A keyword that could fit an app, and what is known about it.
struct KeywordSuggestion: Identifiable, Equatable, Sendable {
    let keyword: String
    var popularity: Int?
    /// The place of the app in the last search for this keyword.
    var rank: Int?

    var id: String { keyword.lowercased() }
}

extension KeywordSuggestionService {
    /// What OpenASO can suggest without asking anybody: searches of the last
    /// months that found the app, best rank first, then phrases from its name and subtitle.
    func storedSuggestions(
        for market: KeywordMarket, using backgroundModelStore: BackgroundModelStore
    ) async throws -> [KeywordSuggestion] {
        let trackedKeys = try await backgroundModelStore.read { modelContext in
            Set(try Self.trackedKeywords(for: market.appStoreID, in: modelContext).map(\.identityKey))
        }
        let found = try await suggestions(
            for: KeywordSuggestionRequest(market: market, trackedIdentityKeys: trackedKeys), using: backgroundModelStore
        ).keywordSuggestions
        return try await backgroundModelStore.read { modelContext in
            let keywords = found.map { KeywordSuggestion(keyword: $0.keyword, rank: $0.currentObservedRank) }
                + (try Self.phrases(for: market, in: modelContext)).map { KeywordSuggestion(keyword: $0) }
            var seen: Set<String> = []
            return try Self.addingPopularities(
                to: keywords.filter { seen.insert($0.id).inserted }, in: market, modelContext: modelContext
            )
        }
    }

    /// The texts of the country's App Store fit better than those of the app's own country.
    private static func phrases(for market: KeywordMarket, in modelContext: ModelContext) throws -> [String] {
        let appStoreID = market.appStoreID
        let key = AppStorefrontMetadata.makeIdentityKey(appStoreID: appStoreID, storefront: market.country)
        let listing = try modelContext.fetch(FetchDescriptor<AppStorefrontMetadata>(
            predicate: #Predicate { $0.identityKey == key }
        )).first
        if let listing {
            return KeywordPhrases.suggestions(name: listing.name, subtitle: listing.subtitle)
        }
        let app = try modelContext.fetch(FetchDescriptor<StoreApp>(
            predicate: #Predicate { $0.appStoreID == appStoreID }
        )).first
        return app.map { KeywordPhrases.suggestions(name: $0.name, subtitle: $0.subtitle) } ?? []
    }

    private static func addingPopularities(
        to suggestions: [KeywordSuggestion], in market: KeywordMarket, modelContext: ModelContext
    ) throws -> [KeywordSuggestion] {
        let keys = suggestions.map(\.keyword).map {
            KeywordQuery.makeQueryKey(term: $0, storefront: market.country, platform: market.platform)
        }
        let metrics = try KeywordDailyMetric.byQueryKey(keys, in: modelContext)
        return zip(suggestions, keys).map { suggestion, key in
            KeywordSuggestion(keyword: suggestion.keyword, popularity: metrics[key]?.popularityScore, rank: suggestion.rank)
        }
    }

    static func queryKeys(of market: KeywordMarket, in modelContext: ModelContext) throws -> [String] {
        let country = market.country
        let platform = market.platform.rawValue
        return try modelContext.fetch(FetchDescriptor<KeywordQuery>(
            predicate: #Predicate { $0.storefront == country && $0.platformRaw == platform }
        )).map(\.queryKey)
    }
}

extension AppServices {
    /// The app in the sidebar with this bundle ID.
    func trackedApp(withBundleID bundleID: String?) async -> AppDetailRefreshAppSnapshot? {
        guard let bundleID else { return nil }
        return try? await backgroundModelStore?.read { modelContext in
            try modelContext.fetch(FetchDescriptor<TrackedApp>())
                .first { $0.bundleID?.caseInsensitiveCompare(bundleID) == .orderedSame }
                .map { AppDetailRefreshAppSnapshot($0) }
        }
    }
}
