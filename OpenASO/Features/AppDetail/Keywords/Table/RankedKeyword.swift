import Foundation

/// The keyword of a ranking list, with its country and device.
struct RankedKeyword: Hashable, Sendable {
    let term: String
    let storefrontCode: String
    let platform: AppPlatform
    /// What the store files the checks of this keyword under.
    let queryKey: String

    init(term: String, storefrontCode: String, platform: AppPlatform, queryKey: String? = nil) {
        self.term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        self.storefrontCode = storefrontCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.platform = platform
        self.queryKey = queryKey ?? KeywordQuery.makeQueryKey(
            term: self.term, storefront: self.storefrontCode, platform: platform
        )
    }
}
