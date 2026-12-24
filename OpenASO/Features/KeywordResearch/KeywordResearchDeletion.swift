import Foundation

/// Something people want to delete, and the question that names what gets lost.
enum KeywordResearchDeletion: Equatable {
    /// The keywords are nil when they could not be loaded.
    case project(KeywordResearchProjectSnapshot, keywords: [KeywordResearchKeywordSnapshot]?)
    case keywords([KeywordResearchKeywordSnapshot], project: KeywordResearchProjectSnapshot)

    var title: String {
        switch self {
        case .project(let project, _): "Delete “\(project.name)”?"
        case .keywords(let keywords, _): "Remove \(Self.name(of: keywords))?"
        }
    }

    var message: String {
        switch self {
        case .project(let project, let keywords):
            guard let keywords else { return "Its keywords and your notes will be deleted." }
            let hasNotes = !project.notes.isEmpty || keywords.contains { !$0.notes.isEmpty }
            let losses = [
                keywords.isEmpty ? nil : keywords.count == 1 ? "its keyword" : "its \(keywords.count.formatted()) keywords",
                hasNotes ? "your notes" : nil
            ].compactMap(\.self)
            guard !losses.isEmpty else { return "It has no keywords." }
            let text = losses.joined(separator: " and ")
            return "\(text.prefix(1).uppercased())\(text.dropFirst()) will be deleted."

        case .keywords(let keywords, let project):
            let notesCount = keywords.count { !$0.notes.isEmpty }
            let notesText = switch notesCount {
            case 0: ""
            case 1: " Your note will be deleted."
            default: " Your \(notesCount.formatted()) notes will be deleted."
            }
            if keywords.count == 1, let keyword = keywords.first {
                let country = StorefrontCatalog.country(keyword.storefront).name
                return "It will no longer be in “\(project.name)” for \(country), \(keyword.platform.displayName).\(notesText)"
            }
            return "\(Self.list(of: keywords)) will no longer be in “\(project.name)”.\(notesText)"
        }
    }

    var buttonTitle: String {
        switch self {
        case .project: "Delete Project"
        case .keywords(let keywords, _):
            keywords.count == 1 ? "Remove Keyword" : "Remove \(keywords.count.formatted()) Keywords"
        }
    }

    /// What the undo bar says afterwards.
    var doneMessage: String {
        switch self {
        case .project(let project, _): "“\(project.name)” deleted"
        case .keywords(let keywords, _): "\(Self.name(of: keywords)) removed"
        }
    }

    /// “meeting notes”, or "3 keywords".
    private static func name(of keywords: [KeywordResearchKeywordSnapshot]) -> String {
        keywords.count == 1 ? "“\(keywords[0].term)”" : DisplayText.count(keywords.count, "keyword")
    }

    /// “meeting notes”, “ai notetaker”, “voice memos”, and 5 more. A keyword counts once, also with several countries.
    private static func list(of keywords: [KeywordResearchKeywordSnapshot]) -> String {
        var seen: Set<String> = []
        let terms = keywords.map(\.term).filter { seen.insert($0.lowercased()).inserted }
        let maximum = 3
        var names = terms.prefix(maximum).map { "“\($0)”" }
        if terms.count > maximum { names.append("\((terms.count - maximum).formatted()) more") }
        return names.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }
}
