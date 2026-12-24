import Foundation

/// Keywords that a person wants to delete, and the words for it.
struct KeywordDeletion {
    let keywords: [KeywordWorkspaceRow]

    var ids: Set<String> { Set(keywords.map(\.id)) }

    /// “Delete “ai notes” in Germany?”
    var title: String {
        guard let track = keywords.first?.track, keywords.count == 1 else {
            return "Delete \(DisplayText.count(keywords.count, "keyword"))?"
        }
        let device = track.platform == .iphone ? "" : " on \(track.platform.displayName)"
        return "Delete “\(track.term)” in \(StorefrontCatalog.country(track.storefront).name)\(device)?"
    }

    /// What goes and what stays.
    var message: String {
        let noteCount = keywords.count { !$0.track.notes.isEmpty }
        let ranks = "The saved ranks stay. They are back when you add \(keywords.count == 1 ? "the keyword" : "the keywords") again."
        let notes = switch (noteCount, keywords.count) {
        case (0, _): ""
        case (1, 1): "Its notes are deleted too. "
        case (keywords.count, _): "Their notes are deleted too. "
        case (1, _): "1 of them has notes, which are deleted too. "
        default: "\(noteCount) of them have notes, which are deleted too. "
        }
        return notes + ranks
    }

    var buttonTitle: String {
        keywords.count == 1 ? "Delete Keyword" : "Delete \(keywords.count.formatted()) Keywords"
    }

    /// Next to the button "Undo".
    var doneText: String {
        guard let keyword = keywords.first, keywords.count == 1 else {
            return "\(DisplayText.count(keywords.count, "keyword")) deleted"
        }
        return "“\(keyword.track.term)” deleted"
    }
}
