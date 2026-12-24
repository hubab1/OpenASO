import Foundation

/// Asks Apple Ads which keywords fit an app. The sheets for new keywords and the MCP server use it.
struct AppleAdsKeywordSuggester: Sendable {
    /// The most keywords Apple answers for at once.
    static let maximumCount = 50

    /// How long one answer from Apple may take.
    private static let timeout = Duration.seconds(20)

    let api: any AppleAdsPlatformAPI
    let credentials: AppleAdsCredentials
    var metricsService: KeywordMetricsService?

    /// The keywords for one country with their popularity, best first.
    /// Those without a popularity are in the list, too.
    func suggestions(forApp appStoreID: Int64, country: String) async throws -> [KeywordSuggestion] {
        let suggestions = try await keywords(forApp: appStoreID, country: country)
        guard !suggestions.isEmpty else { return [] }
        let popularities = await popularities(of: suggestions.map(\.keyword), country: country)
        try Task.checkCancellation()
        return suggestions
            .map { suggestion in
                let popularity = popularities[AppleAdsSearchTermPopularity.normalized(suggestion.keyword)]
                return (suggestion, popularity)
            }
            .sorted { first, second in
                let isFirstReadable = KeywordScript.isUsual(first.0.keyword, in: country)
                guard isFirstReadable == KeywordScript.isUsual(second.0.keyword, in: country) else {
                    return isFirstReadable
                }
                return Self.isBetter(first.0, popularity: first.1, than: second.0, popularity: second.1)
            }
            .map { KeywordSuggestion(keyword: $0.keyword, popularity: $1) }
    }

    /// The popularity is an extra. Without it the keywords are still worth showing.
    private func popularities(of keywords: [String], country: String) async -> [String: Int] {
        guard let metricsService else { return [:] }
        let lookups = try? await Self.withTimeout {
            try await metricsService.lookupPopularity(for: keywords, storefront: country)
        }
        return Dictionary((lookups ?? []).compactMap { lookup in
            lookup.popularityScore.map { (AppleAdsSearchTermPopularity.normalized(lookup.keyword), $0) }
        }) { first, _ in first }
    }

    /// One page of keywords as Apple sends them.
    func keywords(
        forApp appStoreID: Int64, country: String, seedKeyword: String? = nil, limit: Int = maximumCount, offset: Int = 0
    ) async throws -> [AppleAdsKeywordSuggestion] {
        do {
            return try await Self.withTimeout {
                try await api.keywordSuggestions(
                    appStoreID: appStoreID,
                    countryOrRegion: country,
                    seedKeyword: seedKeyword,
                    limit: limit,
                    offset: offset,
                    using: credentials
                )
            }
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw error
        }
    }

    /// The more popular keyword is better, then the one Apple finds more fitting.
    static func isBetter(
        _ first: AppleAdsKeywordSuggestion, popularity firstPopularity: Int?,
        than second: AppleAdsKeywordSuggestion, popularity secondPopularity: Int?
    ) -> Bool {
        let firstKey = (firstPopularity ?? -1, first.suggestionScore ?? -1)
        let secondKey = (secondPopularity ?? -1, second.suggestionScore ?? -1)
        return firstKey == secondKey ? first.keyword < second.keyword : firstKey > secondKey
    }

    private static func withTimeout<Value: Sendable>(
        operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await withThrowingTaskGroup(of: Value.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await Task.sleep(for: timeout)
                throw OpenASOError.providerUnavailable(
                    "Apple Ads suggestions timed out after \(timeout.components.seconds) seconds. "
                        + "Reduce the keyword/storefront batch size and retry."
                )
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}

/// Recognizes keywords that people in a country can hardly read. Apple sends some of them.
enum KeywordScript {
    /// Latin letters are usual everywhere, others only in countries that write with them.
    static func isUsual(_ keyword: String, in country: String) -> Bool {
        let foreignLetters = keyword.filter { $0.isLetter }.replacing(/\p{Script=Latin}+/, with: "")
        return foreignLetters.isEmpty || foreignLetters.wholeMatch(of: letters(of: country)) != nil
    }

    private static func letters(of country: String) -> Regex<Substring> {
        let language = Locale.Language(identifier: "und-\(country.uppercased())")
        let script = Locale.Language(identifier: language.maximalIdentifier).script?.identifier
        return switch script {
        case "Jpan": /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー]+/
        case "Kore": /[\p{Script=Hangul}\p{Script=Han}]+/
        case "Hans", "Hant": /\p{Script=Han}+/
        case "Cyrl": /\p{Script=Cyrillic}+/
        case "Arab": /\p{Script=Arabic}+/
        case "Hebr": /\p{Script=Hebrew}+/
        case "Grek": /\p{Script=Greek}+/
        case "Thai": /\p{Script=Thai}+/
        case "Deva": /\p{Script=Devanagari}+/
        default: /\p{Script=Latin}+/
        }
    }
}
