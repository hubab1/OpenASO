import Foundation

/// What the column "Rank" says about a keyword.
struct KeywordRankText: Equatable {
    static let columnHelp = """
        Where the app is in the App Store's search results. \
        A rank with * is from Apple's search service, and a device can show another order.
        """

    /// Nil when there is only `text`.
    let rank: Int?
    /// "18", "Not ranked", "Checking…" or "Not checked yet".
    let text: String
    /// The App Store can show another rank than Apple's search service.
    let isFromSearchService: Bool
    let help: String
    /// For VoiceOver.
    let spokenText: String

    /// - Parameter isChecking: Whether a check runs or waits.
    init(_ row: KeywordWorkspaceRow, isChecking: Bool) {
        guard let check = row.latestSnapshot else {
            rank = nil
            text = isChecking ? "Checking…" : "Not checked yet"
            isFromSearchService = false
            help = isChecking ? "The first check is running." : "The next refresh checks this keyword."
            spokenText = isChecking ? "Checking the rank" : text
            return
        }
        let checked = "Checked \(DisplayText.moment(check.searchedAt))"
        rank = check.rank
        guard let rank = check.rank else {
            text = "Not ranked"
            isFromSearchService = false
            help = "Not among the first \(SearchRankingCrawl.fullKeywordRankingLimit) apps.\n\(checked)"
            spokenText = text
            return
        }
        text = rank.formatted()
        isFromSearchService = check.isFromSearchService
        if check.source == .importedFile {
            help = "From an imported file.\n\(checked)"
            spokenText = "Rank \(rank), from an imported file"
        } else if isFromSearchService {
            let device = row.track.platform == .mac ? "A Mac" : "An \(row.track.platform.displayName)"
            help = "From Apple's search service. \(device) can show another order.\n\(checked)"
            spokenText = "Rank \(rank), from Apple's search service"
        } else {
            help = checked
            spokenText = "Rank \(rank)"
        }
    }
}
