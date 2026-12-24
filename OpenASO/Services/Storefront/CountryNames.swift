import Foundation

/// Finds the country that a person or another program means: "de", "DEU",
/// "Germany", "Allemagne" or "UK".
enum CountryNames {
    static func code(for text: String) -> String? {
        if let code = knownCode(text) { return code }
        let key = key(text)
        return names[key] ?? systemNames[key] ?? knownCode(key)
    }

    private static let countries = (try? StorefrontCatalog().bundledStorefronts()) ?? []

    /// The names in the app, and others in use that the system doesn't have.
    private static let names = countries.reduce(into: [
        "america": "us",
        "burma": "mm",
        "caboverde": "cv",
        "china": "cn",
        "congodemocraticrepublicofthe": "cd",
        "congorepublicofthe": "cg",
        "england": "gb",
        "greatbritain": "gb",
        "holland": "nl",
        "hongkongsar": "hk",
        "hongkongsarchina": "hk",
        "ivorycoast": "ci",
        "korea": "kr",
        "korearepublicof": "kr",
        "macao": "mo",
        "macaosarchina": "mo",
        "mainlandchina": "cn",
        "republicofkorea": "kr",
        "russianfederation": "ru",
        "swaziland": "sz",
        "uae": "ae",
        "uk": "gb",
        "unitedstatesofamerica": "us"
    ]) { codes, country in
        codes[key(country.name)] = country.code
    }

    /// The names in every language of an App Store country. "Kongo" is left
    /// out: it is another country in Polish than in Norwegian.
    private static let systemNames: [String: String] = {
        var codes: [String: Set<String>] = [:]
        for language in Set(countries.map(\.languageCode)) {
            let locale = Locale(identifier: language)
            for country in countries {
                guard let name = locale.localizedString(forRegionCode: country.code) else { continue }
                codes[key(name), default: []].insert(country.code)
            }
        }
        return codes.compactMapValues { $0.count == 1 ? $0.first : nil }
    }()

    /// The two or three letters of a country in the app's list.
    private static func knownCode(_ text: String) -> String? {
        StorefrontCatalog.definitionsByCode[StorefrontCatalog.normalizedStorefrontCode(text)]?.code
    }

    /// The letters and digits without accents: "St. Kitts & Nevis" becomes
    /// "stkittsandnevis", and "U.S." becomes "us".
    private static func key(_ text: String) -> String {
        text.replacing("&", with: " and ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .drop { $0 == "the" }
            .joined()
    }
}

/// The name inside a sentence.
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
        "United ", "Republic", "Islands", "States", "Netherlands", "Philippines", "Bahamas", "Maldives", "Gambia",
        "Seychelles"
    ]
}
