import Foundation

/// How the charts write what a check found.
enum RankText {
    static let notRanked = "Not ranked"
    private static let notChecked = "Not checked yet"

    static func short(_ rank: Int?) -> String {
        rank.map { "#\($0)" } ?? notRanked
    }

    /// "#18*" for a rank that is explained by `searchServiceNote`.
    static func marked(_ rank: Int?, isFromSearchService: Bool) -> String {
        isFromSearchService ? "\(short(rank))*" : short(rank)
    }

    /// - Parameter check: Nil when there was none.
    static func marked(_ check: KeywordRankingCrawlSummary?) -> String {
        check.map { marked($0.rank, isFromSearchService: $0.isFromSearchService) } ?? notChecked
    }

    /// For VoiceOver.
    static func spoken(_ rank: Int?) -> String {
        rank.map { "Rank \($0)" } ?? notRanked
    }

    static func spoken(_ check: KeywordRankingCrawlSummary?) -> String {
        check.map { spoken($0.rank) } ?? notChecked
    }

    /// Belongs to every rank that is not from the App Store's page.
    static func searchServiceNote(for platforms: Set<AppPlatform>) -> String {
        let device = switch platforms {
        case [.iphone]: "An iPhone"
        case [.ipad]: "An iPad"
        case [.mac]: "A Mac"
        default: "The App Store"
        }
        return "From Apple's search service. \(device) can show another order."
    }
}
