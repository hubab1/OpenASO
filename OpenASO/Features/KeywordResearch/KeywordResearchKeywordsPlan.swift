import Foundation

/// What the form is about to add: every typed keyword in every ticked country.
struct KeywordResearchKeywordsPlan: Equatable {
    /// Those that are not in the project yet.
    private(set) var newKeywords: [KeywordResearchKeywordDraft] = []
    /// Those that are.
    private(set) var existingKeywords: [KeywordResearchKeywordSnapshot] = []

    private let keywords: [String]
    private let countryCount: Int
    private let notes: String
    private let limit: Int
    private let freeCount: Int

    private var totalCount: Int { keywords.count * countryCount }

    init(
        text: String,
        countries: Set<String>,
        platform: AppPlatform,
        notes: String = "",
        projectKeywords: [KeywordResearchKeywordSnapshot],
        limit: Int = KeywordResearchProjectStore.maximumKeywordCountPerProject
    ) {
        keywords = KeywordList.keywords(in: text)
        countryCount = countries.count
        self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        self.limit = limit
        freeCount = max(limit - projectKeywords.count, 0)

        // More can never fit, so there is no need to go through all of them on every key.
        guard totalCount <= projectKeywords.count + freeCount else { return }
        let existing = Dictionary(projectKeywords.map { ($0.queryKey, $0) }) { first, _ in first }
        for keyword in keywords {
            for country in countries.sorted() {
                let draft = KeywordResearchKeywordDraft(
                    term: keyword, storefront: country, platform: platform, notes: self.notes
                )
                if let keyword = existing[draft.queryKey] {
                    existingKeywords.append(keyword)
                } else {
                    newKeywords.append(draft)
                }
            }
        }
    }

    var canAdd: Bool {
        !newKeywords.isEmpty && problem == nil
    }

    /// "Add 21 Keywords"
    var addTitle: String {
        switch newKeywords.count {
        case 0: "Add Keywords"
        case 1: "Add 1 Keyword"
        case let count: "Add \(count.formatted()) Keywords"
        }
    }

    /// "12 keywords × 2 countries = 24, 3 already in this project"
    var summary: String? {
        guard !keywords.isEmpty, onlyExistingKeyword == nil else { return nil }
        var text = DisplayText.count(keywords.count, "keyword")
        if countryCount != 1 {
            text += " × \(DisplayText.count(countryCount, "country", "countries")) = \(totalCount.formatted())"
        }
        if !existingKeywords.isEmpty {
            let count = existingKeywords.count
            text += ", \(count == totalCount ? "all" : count.formatted()) already in this project"
        }
        return text
    }

    /// Why nothing can be added, and what helps.
    var problem: String? {
        let missingCount = totalCount - existingKeywords.count
        if freeCount == 0, keywords.isEmpty || missingCount > 0 {
            return "This project has \(DisplayText.count(limit, "keyword")), which is the maximum. "
                + "Remove some, or start another project."
        }
        if keywords.isEmpty { return nil }
        if countryCount == 0 { return "Select at least one country." }
        if let keyword = keywords.first(where: { $0.utf8.count > KeywordResearchProjectStore.maximumTermByteCount }) {
            return "“\(keyword.prefix(40))…” is too long for a keyword. Put each keyword on its own line."
        }
        if missingCount > freeCount {
            return "Only \(DisplayText.count(freeCount, "more keyword")) will fit. "
                + "A project can have up to \(limit.formatted())."
        }
        return nil
    }

    // MARK: One keyword that is there already

    /// The keyword when it is the only one and already in the project.
    var onlyExistingKeyword: KeywordResearchKeywordSnapshot? {
        totalCount == 1 ? existingKeywords.first : nil
    }

    /// Whether the typed note can take the place of the saved one.
    var canReplaceNote: Bool {
        guard let onlyExistingKeyword else { return false }
        return !notes.isEmpty && notes != onlyExistingKeyword.notes
    }

    /// The same keyword with the typed note.
    var noteReplacement: KeywordResearchKeywordDraft? {
        guard canReplaceNote, let keyword = onlyExistingKeyword else { return nil }
        return KeywordResearchKeywordDraft(
            term: keyword.term, storefront: keyword.storefront, platform: keyword.platform, notes: notes
        )
    }
}
