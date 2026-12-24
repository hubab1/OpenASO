import Foundation

/// A keyword whose last check failed. It still shows the rank from before.
struct KeywordFailedCheck: Equatable, Sendable {
    let keywordID: String
    let storefront: String
    let failedAt: Date
    let reason: String

    /// Nil when the last check worked.
    init?(_ row: KeywordWorkspaceRow) {
        guard let message = row.refreshStatus.rankingMessage,
              let failedAt = row.refreshStatus.rankingUpdatedAt,
              failedAt > row.latestSnapshot?.searchedAt ?? .distantPast
        else { return nil }
        keywordID = row.id
        storefront = row.track.storefront
        self.failedAt = failedAt
        // The database keeps the reason behind this sentence.
        reason = message.trimmingPrefix("Ranking failed to refresh.").trimmingCharacters(in: .whitespaces)
    }
}

/// The keywords of one country, or of all, whose last check failed.
struct KeywordFailures: Equatable {
    let keywordIDs: Set<String>
    /// How many keywords there are in the country.
    let keywordCount: Int
    let lastFailedAt: Date
    /// Each reason once, the most frequent one first.
    let reasons: [String]

    /// Nil when there are none.
    /// - Parameter countryCounts: How many keywords the app has in each country.
    init?(_ checks: [KeywordFailedCheck], in country: StorefrontFilter, countryCounts: [String: Int]) {
        let checks = checks.filter { country.matches($0.storefront) }
        guard let lastFailedAt = checks.map(\.failedAt).max() else { return nil }
        keywordIDs = Set(checks.map(\.keywordID))
        keywordCount = countryCounts.filter { country.matches($0.key) }.values.reduce(0, +)
        self.lastFailedAt = lastFailedAt

        let counts = checks.map(\.reason).filter { !$0.isEmpty }.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        reasons = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
    }

    /// "4 of 36 keywords could not be refreshed."
    var text: ErrorText {
        let keywords = "\(keywordIDs.count.formatted()) of \(DisplayText.count(keywordCount, "keyword"))"
        return ErrorText(
            "\(keywords) could not be refreshed.",
            details: reasons.isEmpty ? nil : reasons.prefix(3).joined(separator: "\n")
        )
    }
}
