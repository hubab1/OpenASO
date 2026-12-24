import Foundation

/// Keywords that an app should also track in another country, on the same
/// devices and with the same notes.
struct KeywordCopies {
    let storefront: String
    /// Without repetitions, because the same words can come from two countries.
    let keywords: [AddKeywordsQueryResolver.Candidate]

    init(of rows: [KeywordWorkspaceRow], to storefront: String) {
        self.storefront = storefront
        var keys: Set<String> = []
        keywords = rows.map { $0.track.copy(in: storefront) }.filter { keys.insert($0.duplicateKey).inserted }
    }

    /// False when the app tracks all of them already.
    func hasNewKeywords(for appStoreID: Int64, trackedIDs: Set<String>) -> Bool {
        keywords.contains { !trackedIDs.contains($0.trackIdentityKey(appStoreID: appStoreID)) }
    }

    /// "3 keywords copied to Germany, 1 was already there"
    func message(addedCount: Int) -> String {
        let country = StorefrontCatalog.country(storefront).name
        guard addedCount > 0 else {
            return keywords.count == 1
                ? "Nothing copied, because the keyword is already in \(country)"
                : "Nothing copied, because these keywords are already in \(country)"
        }
        let copied = "\(DisplayText.count(addedCount, "keyword")) copied to \(country)"
        let otherCount = keywords.count - addedCount
        return otherCount > 0 ? "\(copied), \(DisplayText.count(otherCount, "was", "were")) already there" : copied
    }
}

extension KeywordTrackSnapshot {
    /// The same keyword in another country, or in its own one to bring it back.
    func copy(in storefront: String) -> AddKeywordsQueryResolver.Candidate {
        .init(term: term, storefront: storefront, platform: platform, notes: notes)
    }
}
