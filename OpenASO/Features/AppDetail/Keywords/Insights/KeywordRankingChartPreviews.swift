import SwiftUI

#Preview("Ranking Chart") {
    VStack(spacing: 32) {
        KeywordRankingChartView(chart: .preview(keywords: 5, days: 7))
        KeywordRankingChartView(chart: .preview(keywords: 5, days: 30, losesKeywords: true))
        KeywordRankingChartView(chart: .preview(keywords: 20, days: 90))
        KeywordRankingChartView(chart: KeywordRankingChart(series: []))
    }
    .padding(24)
    .frame(width: 980)
}

extension KeywordRankingChart {
    fileprivate static func preview(keywords: Int, days: Int, losesKeywords: Bool = false) -> KeywordRankingChart {
        let terms = ["ai meeting notes", "meeting summary", "note taker", "ai notetaker", "ai transcription"]
        return KeywordRankingChart(series: (0..<keywords).map { index in
            let term = index < terms.count ? terms[index] : "\(terms[index % terms.count]) \(index)"
            let ranks = (0..<days).map { day in
                let isLost = losesKeywords && index % 3 == 2 && day > days * 2 / 3
                return isLost ? nil : max(1, 1 + index * index * 2 + (day * (index + 1)) % 5 - day * index / days)
            }
            let row = KeywordWorkspaceRow.preview(
                term, storefront: index == 0 ? "ca" : "us", platform: index == 3 ? .ipad : .iphone, ranks: ranks
            )
            return KeywordRankingChartSeries(row, place: index)
        })
    }
}

extension KeywordWorkspaceRow {
    /// A keyword for previews, with one check a day until today.
    static func preview(
        _ term: String, storefront: String = "us", platform: AppPlatform = .iphone, ranks: [Int?]
    ) -> KeywordWorkspaceRow {
        let id = "\(term)::\(storefront)::\(platform.rawValue)"
        return KeywordWorkspaceRow(
            track: KeywordTrackSnapshot(
                identityKey: id, appStoreID: 1, queryKey: id, term: term, storefront: storefront, platform: platform,
                rankingAppCount: 200, lastRefreshAt: .now, notes: "", statusMessage: nil, createdAt: .now
            ),
            storefront: StorefrontCatalog.definitionsByCode[storefront],
            metrics: nil,
            history: ranks.enumerated().map { index, rank in
                KeywordRankingCrawlSummary(
                    id: "\(id)-\(index)",
                    rank: rank,
                    searchedAt: .now.addingTimeInterval(TimeInterval(index + 1 - ranks.count) * 86_400),
                    source: .appStoreWeb,
                    resultCount: 200
                )
            },
            rankingApps: []
        )
    }
}
