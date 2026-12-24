import Foundation
@testable import OpenASO

/// Charts are tested in one time zone and language, whatever the Mac uses.
enum ChartCalendar {
    static let gmt = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()

    static let now = date(24, hour: 10)

    /// A moment in December 2026.
    static func date(_ day: Int, hour: Int = 9, minute: Int = 0) -> Date {
        date(year: 2026, month: 12, day: day, hour: hour, minute: minute)
    }

    static func date(year: Int, month: Int, day: Int, hour: Int = 9, minute: Int = 0) -> Date {
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        return gmt.date(from: components) ?? .distantPast
    }

    /// One check a day, the last one today at nine.
    static func daily(_ count: Int) -> [Date] {
        (0..<count).reversed().map { date(24).addingTimeInterval(TimeInterval(-$0) * 86_400) }
    }
}

/// A check with its rank, date and source.
struct ChartCheck {
    let rank: Int?
    let date: Date
    var source = RankingSource.appStoreWeb

    static func daily(_ ranks: [Int?], source: RankingSource = .appStoreWeb) -> [ChartCheck] {
        zip(ranks, ChartCalendar.daily(ranks.count)).map { ChartCheck(rank: $0, date: $1, source: source) }
    }
}

/// A keyword as the keyword page shows it, with checks at any time.
@MainActor
func makeKeywordRow(
    _ term: String, storefront: String = "us", platform: AppPlatform = .iphone, checks: [ChartCheck]
) -> KeywordWorkspaceRow {
    let row = makeKeywordRow(term, storefront: storefront, platform: platform)
    return KeywordWorkspaceRow(
        track: row.track,
        storefront: row.storefront,
        metrics: row.metrics,
        history: checks.enumerated().map { index, check in
            KeywordRankingCrawlSummary(
                id: "\(term)-\(index)", rank: check.rank, searchedAt: check.date, source: check.source, resultCount: 200
            )
        },
        rankingApps: []
    )
}
