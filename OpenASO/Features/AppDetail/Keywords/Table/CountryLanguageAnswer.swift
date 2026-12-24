import Foundation

/// Whether an app is translated into the main language of a country.
struct CountryLanguageAnswer: Equatable, Sendable {
    /// Nil when the languages of the app or of the country are not known.
    let isLocalized: Bool?
    /// Puts all apps with the language above those without it, and apps with more languages first.
    let sortValue: Int?
    /// The languages behind the answer, for the tooltip.
    let explanation: String

    /// - Parameters:
    ///   - appLanguageCodes: As Apple lists them, such as "EN" or "pt-BR".
    ///   - countryLanguageCode: Such as "en-US".
    init(appLanguageCodes: [String], countryLanguageCode: String?) {
        let appLanguages = Set(appLanguageCodes.compactMap(Self.language))
        let countryLanguage = countryLanguageCode.flatMap(Self.language)
        let isLocalized = appLanguages.isEmpty ? nil : countryLanguage.map(appLanguages.contains)

        self.isLocalized = isLocalized
        sortValue = isLocalized.map { ($0 ? 1_000 : 0) + appLanguages.count }
        explanation = Self.explanation(appLanguages, countryLanguage: countryLanguage, isLocalized: isLocalized)
    }

    var text: String {
        isLocalized.map { $0 ? "Yes" : "No" } ?? DisplayText.missing
    }

    private static func explanation(
        _ appLanguages: Set<String>, countryLanguage: String?, isLocalized: Bool?
    ) -> String {
        guard !appLanguages.isEmpty else { return "The languages of this app are not known yet." }
        let appNames = appLanguages.map(name)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .joined(separator: ", ")
        guard let isLocalized, let countryLanguage else { return "Languages: \(appNames)" }
        let countryName = name(of: countryLanguage)
        if !isLocalized { return "Not in \(countryName). Languages: \(appNames)" }
        return appLanguages.count == 1 ? "Only in \(countryName)" : "In \(countryName). All languages: \(appNames)"
    }

    /// The language without its region or script, because Apple lists "ZH" for every kind of Chinese.
    private static func language(of code: String) -> String? {
        let parts = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
        return parts.first.map(String.init)
    }

    private static func name(of language: String) -> String {
        Locale.current.localizedString(forLanguageCode: language) ?? language.uppercased()
    }
}
