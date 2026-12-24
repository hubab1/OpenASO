import Foundation

/// The countries whose prices stand next to each other, in the order of their columns.
///
/// The choice is remembered. A keyword from another country puts that country in front, but only for as long as its sheet is open.
struct ComparedCountries: Equatable {
    static let maximumCount = 5

    /// The remembered choice. Empty until the person adds a country for the first time.
    private(set) var chosen: [String]
    let keywordCountry: String
    private(set) var showsKeywordCountry: Bool

    /// - Parameter saved: What `saved` was the last time.
    init(saved: String, keywordCountry: String, showsKeywordCountry: Bool = true) {
        var codes = Set<String>()
        chosen = saved.split(separator: ",").map(String.init).filter { code in
            StorefrontCatalog.definitionsByCode[code] != nil && codes.insert(code).inserted
        }
        self.keywordCountry = StorefrontCatalog.normalizedStorefrontCode(keywordCountry)
        self.showsKeywordCountry = showsKeywordCountry
    }

    var saved: String { chosen.joined(separator: ",") }

    var codes: [String] {
        let isExtra = !chosen.contains(keywordCountry) && (showsKeywordCountry || chosen.isEmpty)
        return Array(((isExtra ? [keywordCountry] : []) + chosen).prefix(Self.maximumCount))
    }

    var canAdd: Bool { codes.count < Self.maximumCount }
    var canRemove: Bool { codes.count > 1 }

    mutating func add(_ code: String) {
        guard canAdd, !codes.contains(code) else { return }
        // The first choice includes the country that was there already.
        if chosen.isEmpty { chosen = codes }
        chosen.append(code)
    }

    mutating func remove(_ code: String) {
        guard canRemove else { return }
        chosen.removeAll { $0 == code }
        if code == keywordCountry { showsKeywordCountry = false }
    }
}

/// Country names inside a sentence.
extension CountryNames {
    /// "Germany, Japan and the United States". The app only speaks English, also on a Mac in another language.
    static func inSentence(_ codes: [String]) -> String {
        codes.map(inSentence).formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }

    static func inSentence(_ code: String) -> String {
        let name = StorefrontCatalog.country(code).name
        return partsWithArticle.contains(where: name.contains) ? "the \(name)" : name
    }

    private static let partsWithArticle = [
        "United ", "Republic", "Islands", "States", "Netherlands", "Philippines", "Bahamas", "Maldives", "Gambia"
    ]
}
