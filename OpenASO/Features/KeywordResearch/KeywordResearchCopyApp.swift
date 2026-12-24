import Foundation
import SwiftData

/// An app from the sidebar that can take keywords.
struct KeywordResearchCopyApp: Equatable, Identifiable, Sendable {
    let appStoreID: Int64
    let name: String

    var id: Int64 { appStoreID }
    var shortName: String { DisplayText.shortAppName(name) }

    /// Pinned apps first, then from A to Z.
    static func load(in modelContext: ModelContext) throws -> [KeywordResearchCopyApp] {
        var descriptor = FetchDescriptor<TrackedApp>()
        descriptor.relationshipKeyPathsForPrefetching = [\.storeApp]
        return try modelContext.fetch(descriptor)
            .map { (isPinned: $0.isPinned, app: KeywordResearchCopyApp(appStoreID: $0.appStoreID, name: $0.storeApp.name)) }
            .sorted { first, second in
                guard first.isPinned == second.isPinned else { return first.isPinned }
                return first.app.name.localizedStandardCompare(second.app.name) == .orderedAscending
            }
            .map(\.app)
    }
}
