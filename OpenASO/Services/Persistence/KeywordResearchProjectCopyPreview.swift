import Foundation

struct KeywordResearchCopyTargetSnapshot: Equatable, Hashable, Identifiable, Sendable {
    /// Canonically encoded store-row identity. Direct `PersistentIdentifier`
    /// equality is container-instance-sensitive even when its durable Core
    /// Data URI is unchanged after reopening the same store.
    let persistentIdentifierToken: Data
    let appStoreID: Int64
    let createdAt: Date
    let name: String
    let bundleID: String?
    let subtitle: String?
    let sellerName: String?
    let iconURLString: String?
    let defaultPlatform: AppPlatform

    var id: Int64 { appStoreID }
}

enum KeywordResearchBundleCompatibility: Equatable, Hashable, Sendable {
    case matches
    case mismatch
    case unavailable
}

enum KeywordResearchProjectCopyDisposition: Equatable, Hashable, Sendable {
    case add
    case alreadyPresent
}

struct KeywordResearchProjectCopyItem: Equatable, Hashable, Identifiable, Sendable {
    let keyword: KeywordResearchKeywordSnapshot
    let trackIdentityKey: String
    let disposition: KeywordResearchProjectCopyDisposition
    /// The saved popularity. It helps to choose and is not part of the copy.
    var popularity: Int?

    var id: KeywordResearchKeywordGeneration { keyword.generation }
}

struct KeywordResearchProjectCopyPreview: Equatable, Hashable, Sendable {
    let project: KeywordResearchProjectSnapshot
    let target: KeywordResearchCopyTargetSnapshot
    let bundleCompatibility: KeywordResearchBundleCompatibility
    let items: [KeywordResearchProjectCopyItem]

    /// Keywords the app doesn't have yet.
    var additions: [KeywordResearchProjectCopyItem] {
        items.filter { $0.disposition == .add }
    }

    /// Keywords the app already has.
    var duplicates: [KeywordResearchProjectCopyItem] {
        items.filter { $0.disposition == .alreadyPresent }
    }

    var trackIdentityKeys: [String] { items.map(\.trackIdentityKey) }

    /// The same preview with only some of the new keywords.
    func copyingOnly(_ keywordIDs: Set<UUID>) -> KeywordResearchProjectCopyPreview {
        KeywordResearchProjectCopyPreview(
            project: project,
            target: target,
            bundleCompatibility: bundleCompatibility,
            items: additions.filter { keywordIDs.contains($0.keyword.id) }
        )
    }
}

struct KeywordResearchProjectCopyResult: Equatable, Sendable {
    let project: KeywordResearchProjectSnapshot
    let target: KeywordResearchCopyTargetSnapshot
    let trackIdentityKeys: [String]
    let insertedTrackIdentityKeys: [String]
    let alreadyPresentTrackIdentityKeys: [String]
    /// True when every formerly missing track already satisfied the copy
    /// postcondition before this attempt. This is semantic convergence, not a
    /// claim that a particular earlier process executed the operation.
    let convergedCompletedCopy: Bool

    var totalKeywordCount: Int { trackIdentityKeys.count }
    var insertedCount: Int { insertedTrackIdentityKeys.count }
}

enum KeywordResearchProjectCopyError: Error, Equatable, Sendable {
    case targetNotFound(Int64)
    case staleTarget(Int64)
    case stalePreview
    case projectKeywordLimitExceeded(maximum: Int)
    case sharedQueryNotFound(String)
    case sharedQueryMismatch(String)
    case targetTrackMismatch(String)
}
