import Foundation

/// One line of the table: a keyword and what is known about it.
struct KeywordResearchKeywordRow: Identifiable, Equatable, Sendable {
    /// What happens to the check of a keyword at the moment.
    enum CheckState: Equatable, Sendable {
        case waiting
        case checking
        /// The reason, for the tooltip.
        case failed(String)
    }

    let keyword: KeywordResearchKeywordSnapshot
    let countryName: String
    var results = KeywordResearchResults()
    var checkState: CheckState?
    var isLoadingPopularity = false
    /// Why there is no popularity, for the tooltip.
    var popularityNote: String?

    init(
        keyword: KeywordResearchKeywordSnapshot,
        results: KeywordResearchResults = KeywordResearchResults(),
        checkState: CheckState? = nil,
        isLoadingPopularity: Bool = false,
        popularityNote: String? = nil
    ) {
        self.keyword = keyword
        countryName = StorefrontCatalog.country(keyword.storefront).name
        self.results = results
        self.checkState = checkState
        self.isLoadingPopularity = isLoadingPopularity
        self.popularityNote = popularityNote
    }

    var id: UUID { keyword.id }

    private var firstAppName: String? { results.topApps.first?.name }

    fileprivate var firstAppSortKey: String? { firstAppName?.lowercased() }
}

// MARK: - Sorting and filtering

extension KeywordResearchKeywordRow {
    typealias Comparator = KeyPathComparator<KeywordResearchKeywordRow>

    static var byKeyword: Comparator { Comparator(\.keyword.term, comparator: .localizedStandard) }
    static var byCountry: Comparator { Comparator(\.countryName, comparator: .localizedStandard) }
    static var byPopularity: Comparator { Comparator(\.results.popularity, comparator: MissingLastComparator<Int>()) }
    static var byFirstApp: Comparator { Comparator(\.firstAppSortKey, comparator: MissingLastComparator<String>()) }
    static var byCheck: Comparator { Comparator(\.results.checkedAt, comparator: MissingLastComparator<Date>()) }

    /// The most popular keywords first.
    static var defaultSortOrder: [Comparator] {
        var byPopularity = byPopularity
        byPopularity.order = .reverse
        return [byPopularity]
    }

    /// Decides between equal rows, so that they never change places by themselves.
    private static var tieBreakers: [Comparator] {
        [byKeyword, byCountry, Comparator(\.keyword.platform.rawValue), Comparator(\.id.uuidString)]
    }

    func matches(searchText: String, country: String?) -> Bool {
        if let country, keyword.storefront != country { return false }
        let searchText = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return searchText.isEmpty
            || keyword.term.localizedStandardContains(searchText)
            || keyword.notes.localizedStandardContains(searchText)
    }

    static func sorted(
        _ rows: [KeywordResearchKeywordRow],
        by order: [Comparator]
    ) -> [KeywordResearchKeywordRow] {
        rows.sorted(using: order + tieBreakers)
    }
}

// MARK: - Texts

extension KeywordResearchKeywordRow {
    /// What VoiceOver says for the whole row.
    func accessibilityLabel(isTicked: Bool) -> String {
        [
            isTicked ? "ticked" : nil,
            keyword.keywordResearchAccessibilityLabel,
            results.popularity.map { "popularity \($0)" } ?? "no popularity",
            appsLabel,
            checkLabel,
            keyword.notes.isEmpty ? nil : "note \(keyword.notes)"
        ]
        .compactMap(\.self)
        .joined(separator: ", ")
    }

    private var appsLabel: String? {
        if let firstAppName { return "first app \(firstAppName)" }
        return results.checkedAt == nil ? nil : "no apps found"
    }

    private var checkLabel: String {
        switch checkState {
        case .waiting: "waiting for its check"
        case .checking: "checking"
        case .failed(let reason): "check failed, \(reason)"
        case nil: results.checkedAt.map { "checked \(DisplayText.moment($0))" } ?? "not checked yet"
        }
    }
}
