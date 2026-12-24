import Foundation
import SwiftData

/// Deletes the public copies that were stored before downloads did that
/// themselves. It works in small steps, each of which is complete on its own.
/// When the app is quit in between, the next start begins again.
struct PublicReviewCopyCleanup: Sendable {
    private static let doneKey = "reviews.publicCopiesWereDeleted"

    let modelStore: BackgroundModelStore
    /// Safe to use from any thread.
    nonisolated(unsafe) var defaults = UserDefaults.openASOShared
    var stepSize = 200
    /// Leaves the database to everybody else for a moment.
    var pause = Duration.milliseconds(50)

    func runOnce() async {
        guard !defaults.bool(forKey: Self.doneKey) else { return }
        do {
            var lastKey = ""
            while let step = try await modelStore.read({ [lastKey, stepSize] in
                try Step.load(after: lastKey, size: stepSize, in: $0)
            }) {
                if step.hasCopies {
                    try await modelStore.write { try step.deleteCopies(in: $0) }
                }
                lastKey = step.lastKey
                try await Task.sleep(for: pause)
            }
            defaults.set(true, forKey: Self.doneKey)
        } catch {
            // Until it works at a later start, the list hides the copies.
            guard !Task.isCancelled else { return }
            OpenASOLog.ratings.error("Public review copies were not deleted: \(String(reflecting: error), privacy: .public)")
        }
    }
}

/// A few stored reviews from App Store Connect.
private struct Step: Sendable {
    let reviewKeys: [String]
    let lastKey: String
    let hasCopies: Bool

    /// Nil at the end.
    static func load(after key: String, size: Int, in modelContext: ModelContext) throws -> Step? {
        let source = AppStorefrontReviewSource.appStoreConnect.rawValue
        var descriptor = FetchDescriptor<AppStorefrontReview>(
            predicate: #Predicate { $0.reviewKey > key && $0.sourceRaw == source },
            sortBy: [SortDescriptor(\.reviewKey, comparator: .lexical)]
        )
        descriptor.fetchLimit = size
        let reviews = try modelContext.fetch(descriptor)
        guard let last = reviews.last else { return nil }
        return Step(
            reviewKeys: reviews.map(\.reviewKey),
            lastKey: last.reviewKey,
            hasCopies: try Dictionary(grouping: reviews, by: \.appStoreID).contains { appStoreID, reviews in
                try !PublicReviewCopies.find(of: reviews, appStoreID: appStoreID, in: modelContext).isEmpty
            }
        )
    }

    /// Reads the reviews again, because another process can have changed them.
    func deleteCopies(in modelContext: ModelContext) throws {
        let (reviewKeys, source) = (reviewKeys, AppStorefrontReviewSource.appStoreConnect.rawValue)
        let reviews = try modelContext.fetch(FetchDescriptor<AppStorefrontReview>(
            predicate: #Predicate { reviewKeys.contains($0.reviewKey) && $0.sourceRaw == source }
        ))
        for (appStoreID, reviews) in Dictionary(grouping: reviews, by: \.appStoreID) {
            try PublicReviewCopies.delete(of: reviews, appStoreID: appStoreID, in: modelContext)
        }
    }
}
