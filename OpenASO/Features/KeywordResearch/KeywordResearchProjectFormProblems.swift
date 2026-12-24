import Foundation

/// What to correct in the project form before it can be saved, for each field.
struct KeywordResearchProjectFormProblems: Equatable {
    private(set) var name: String?
    private(set) var bundleID: String?
    private(set) var notes: String?

    var isEmpty: Bool { name == nil && bundleID == nil && notes == nil }

    init(_ draft: KeywordResearchProjectDraft) {
        let projectName = KeywordResearchProject.normalizedName(draft.name)
        if projectName.isEmpty {
            name = "Enter a name."
        } else if projectName.utf8.count > KeywordResearchProjectStore.maximumNameByteCount {
            name = "This name is too long."
        }

        if let appID = KeywordResearchProject.normalizedBundleID(draft.bundleID) {
            if appID.contains(/[^A-Za-z0-9._-]/) {
                bundleID = "Use only letters, numbers, dots and hyphens."
            } else if appID.utf8.count > KeywordResearchProjectStore.maximumBundleIDByteCount {
                bundleID = "This bundle ID is too long."
            }
        }

        if draft.notes.utf8.count > KeywordResearchProjectStore.maximumNotesByteCount {
            notes = "These notes are too long."
        }
    }
}
