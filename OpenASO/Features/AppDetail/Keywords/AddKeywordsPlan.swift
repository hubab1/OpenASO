import Foundation

/// The keywords an app tracks already, ready for quick questions about many keywords.
struct TrackedKeywordIndex: Equatable {
    private struct Market: Hashable {
        let country: String
        let platform: AppPlatform
    }

    private var keywords: [Market: Set<String>] = [:]

    init(_ tracks: some Sequence<KeywordTrackSnapshot> = []) {
        for track in tracks {
            keywords[Market(country: track.storefront, platform: track.platform), default: []]
                .insert(track.term.lowercased())
        }
    }

    func contains(_ keyword: String, country: String, platform: AppPlatform) -> Bool {
        keywords[Market(country: country, platform: platform)]?.contains(keyword.lowercased()) == true
    }

    /// How many of these keywords, in small letters, the app tracks in a country.
    func count(of lowercasedKeywords: Set<String>, country: String, platform: AppPlatform) -> Int {
        keywords[Market(country: country, platform: platform)]?.intersection(lowercasedKeywords).count ?? 0
    }

    /// The number of keywords in each country.
    func counts(on platform: AppPlatform) -> [String: Int] {
        keywords.reduce(into: [:]) { counts, entry in
            if entry.key.platform == platform { counts[entry.key.country] = entry.value.count }
        }
    }
}

/// What "Add Keywords" is about to do: every typed keyword in every ticked country.
/// The line in the sheet, the button and the saving all use the same plan.
struct AddKeywordsPlan: Equatable {
    let keywords: [String]
    /// The ticked countries, those with the most keywords first.
    let countries: [String]
    let platform: AppPlatform
    let trackedCount: Int
    /// The typed keywords in small letters.
    let typedKeywords: Set<String>

    /// Works with sets only, because it runs whenever the text changes.
    init(text: String, countries: Set<String>, platform: AppPlatform, tracked: TrackedKeywordIndex) {
        keywords = KeywordList.keywords(in: text)
        self.platform = platform
        self.countries = CountrySections.sorted(countries, counts: tracked.counts(on: platform))
        let typedKeywords = Set(keywords.map { $0.lowercased() })
        self.typedKeywords = typedKeywords
        trackedCount = countries.reduce(0) {
            $0 + tracked.count(of: typedKeywords, country: $1, platform: platform)
        }
    }

    var totalCount: Int { keywords.count * countries.count }
    var newCount: Int { totalCount - trackedCount }
    var canAdd: Bool { newCount > 0 && lengthProblem == nil }

    /// Why a keyword is refused.
    var lengthProblem: String? { KeywordList.lengthProblem(in: keywords) }

    func request(for app: AppDetailRefreshAppSnapshot) -> KeywordAddRequest {
        KeywordAddRequest(app: app, keywords: keywords, storefrontCodes: Set(countries), platform: platform)
    }

    // MARK: Texts

    /// "Add 7 Keywords"
    var addTitle: String {
        switch newCount {
        case 0: "Add Keywords"
        case 1: "Add 1 Keyword"
        default: "Add \(newCount.formatted()) Keywords"
        }
    }

    /// "3 keywords × 3 countries (US, DE, GB) = 9, 2 already tracked"
    var summary: String {
        if keywords.isEmpty { return "Type or paste keywords." }
        if countries.isEmpty { return "Choose at least one country." }
        let text = DisplayText.count(keywords.count, "keyword")
            + " × \(DisplayText.count(countries.count, "country", "countries")) (\(countryCodes))"
            + " = \(totalCount.formatted())"
        return switch trackedCount {
        case 0: text
        case 1 where totalCount == 1: "\(text), already tracked"
        case totalCount: "\(text), all already tracked"
        default: "\(text), \(trackedCount.formatted()) already tracked"
        }
    }

    /// "US, DE, GB, CA and 5 more"
    private var countryCodes: String {
        let codes = countries.prefix(4).map { $0.uppercased() }.joined(separator: ", ")
        return countries.count > 4 ? "\(codes) and \((countries.count - 4).formatted()) more" : codes
    }

    // MARK: Start

    /// The country that is ticked when the sheet opens.
    static func firstCountry(requested: String?, counts: [String: Int], region: String?) -> String {
        if let requested { return StorefrontCatalog.normalizedStorefrontCode(requested) }
        if let mostUsed = CountrySections.sorted(Set(counts.keys), counts: counts).first { return mostUsed }
        let region = StorefrontCatalog.normalizedStorefrontCode(region)
        return StorefrontCatalog.definitionsByCode[region] == nil ? "us" : region
    }
}
