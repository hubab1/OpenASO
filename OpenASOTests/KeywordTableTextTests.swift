import Foundation
import Testing
@testable import OpenASO

/// What the cells of the keyword table say.
@MainActor
struct KeywordTableTextTests {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    /// One check a day, the last one now.
    private func row(
        ranks: [Int?] = [], sources: [RankingSource] = [], storefront: String = "us", platform: AppPlatform = .iphone,
        popularity: Int? = nil, popularityDate: Date? = nil, status: KeywordRefreshStatusSnapshot = .empty
    ) -> KeywordWorkspaceRow {
        let row = makeKeywordRow("meeting notes", storefront: storefront, platform: platform, ranks: ranks, latestSearch: now)
        return KeywordWorkspaceRow(
            track: row.track,
            storefront: row.storefront,
            metrics: KeywordMetricsSnapshot(
                popularityScore: popularity, difficultyScore: nil, updatedAt: popularityDate ?? now, notes: nil
            ),
            refreshStatus: status,
            history: row.trendSnapshots.enumerated().map { index, check in
                KeywordRankingCrawlSummary(
                    id: check.id, rank: check.rank, searchedAt: check.searchedAt,
                    source: sources.indices.contains(index) ? sources[index] : .appStoreWeb, resultCount: 200
                )
            },
            rankingApps: []
        )
    }

    // MARK: - Rank

    @Test
    func aRankSaysWhereItIsFrom() {
        let page = KeywordRankText(row(ranks: [18]), isChecking: true)
        #expect(page.rank == 18)
        #expect(page.text == "18")
        #expect(!page.isFromSearchService)
        #expect(page.help == "Checked \(DisplayText.moment(now))")
        #expect(page.spokenText == "Rank 18")

        let service = KeywordRankText(row(ranks: [18], sources: [.iTunesFallback], platform: .ipad), isChecking: false)
        #expect(service.text == "18")
        #expect(service.isFromSearchService)
        #expect(service.help.hasPrefix("From Apple's search service. An iPad can show another order."))
        #expect(service.spokenText == "Rank 18, from Apple's search service")

        let imported = KeywordRankText(row(ranks: [18], sources: [.importedFile]), isChecking: false)
        #expect(!imported.isFromSearchService)
        #expect(imported.help.hasPrefix("From an imported file."))
        #expect(imported.spokenText == "Rank 18, from an imported file")
    }

    @Test
    func aMissingRankSaysWhy() {
        let notRanked = KeywordRankText(row(ranks: [4, nil], sources: [.appStoreWeb, .iTunesFallback]), isChecking: false)
        #expect(notRanked.rank == nil)
        #expect(notRanked.text == "Not ranked")
        #expect(!notRanked.isFromSearchService)
        #expect(notRanked.help.hasPrefix("Not among the first 200 apps."))

        #expect(KeywordRankText(row(), isChecking: false).text == "Not checked yet")
        #expect(KeywordRankText(row(), isChecking: true).text == "Checking…")
    }

    // MARK: - Change

    @Test(arguments: [
        (ranks: [12, 9, 7], text: "+5", direction: .up, help: "#12 to #7", spokenText: "Up 5 in the last 7 days"),
        ([3, 8, 4], "−1", .down, "#3 to #4", "Down 1 in the last 7 days"),
        ([4, 9, 4], "±0", nil, "still #4", "Same rank in the last 7 days"),
        ([nil, 40], "New", .up, "not ranked before, now #40", "New in the last 7 days"),
        ([12, 22, nil], "Dropped out, was #22", .down, "was #22, now not ranked", "Dropped out in the last 7 days, was rank 22")
    ] as [(ranks: [Int?], text: String, direction: KeywordChangeText.Direction?, help: String, spokenText: String)])
    func aChangeNamesTheRanksBehindIt(
        ranks: [Int?], text: String, direction: KeywordChangeText.Direction?, help: String, spokenText: String
    ) {
        let change = KeywordChangeText(row(ranks: ranks), period: .last7Days)
        #expect(change.text == text)
        #expect(change.direction == direction)
        #expect(change.help == "Last 7 days: \(help)")
        #expect(change.spokenText == spokenText)
    }

    @Test
    func aChangeBetweenDifferentListsHasNoNumber() {
        // The first check can't be compared with the last one, and the second one did not find the app.
        let ranks = [22, nil, 10], sources: [RankingSource] = [.iTunesFallback, .appStoreWeb, .appStoreWeb]
        let change = KeywordChangeText(row(ranks: ranks, sources: sources), period: .last30Days)
        #expect(change.text == "Up")
        #expect(change.direction == .up)
        #expect(change.help.hasPrefix("Last 30 days: up to #10. The places can't be counted"))
    }

    @Test
    func withoutAChangeTheTooltipSaysWhy() {
        func help(_ row: KeywordWorkspaceRow, _ period: Period = .last7Days) -> String {
            let change = KeywordChangeText(row, period: period)
            #expect(change.text == "–")
            #expect(change.direction == nil)
            #expect(change.help == change.spokenText + ".")
            return change.help
        }
        #expect(help(row()) == "Not checked yet.")
        #expect(help(row(ranks: [4])) == "Only one check in the last 7 days.")
        #expect(help(row(ranks: [4]), .allTime) == "Only one check so far.")
        #expect(help(row(ranks: [4, 5]).limitingTrend(to: now + 1)) == "No check in the last 7 days.")
        #expect(help(row(ranks: [nil, nil])) == "Not ranked in the last 7 days.")
        #expect(help(row(ranks: [11, 18], sources: [.appStoreWeb, .iTunesFallback])).hasPrefix("The ranks can't be compared."))
    }

    // MARK: - Popularity

    private func note(
        popularity: Int? = nil, age: TimeInterval = 0, date: Date? = nil, message: String? = nil,
        access: KeywordPopularityAccess = .connected
    ) -> KeywordPopularityNote? {
        let status = KeywordRefreshStatusSnapshot(
            rankingMessage: nil, rankingUpdatedAt: nil, popularityMessage: message, popularityUpdatedAt: now
        )
        return KeywordPopularityNote(
            row(popularity: popularity, popularityDate: date ?? now - age, status: status),
            access: access, freshDate: now - 7 * 86_400, now: now
        )
    }

    @Test
    func aFreshPopularityNeedsNoNote() {
        #expect(note(popularity: 62) == nil)
        #expect(note(popularity: 62, message: "Popularity failed to fetch. HTTP 503") == nil)
        #expect(note(popularity: 62, access: .expired) == nil)
    }

    @Test
    func withoutAppleAdsNoRowSaysAnything() {
        #expect(note(access: .notConnected) == nil)
        #expect(note(popularity: 62, age: 30 * 86_400, access: .notConnected) == nil)
        #expect(note(message: "Popularity unavailable. Apple Ads returned no eligible row.", access: .notConnected) == nil)
    }

    @Test(arguments: [KeywordPopularityAccess.connected, .expired])
    func anAnswerWithoutPopularityGivesItsReason(access: KeywordPopularityAccess) {
        // An older value does not count any more.
        let rare = note(popularity: 65, message: "Popularity unavailable. Apple Ads returned no eligible row.", access: access)
        #expect(rare?.text.hasPrefix("Too few searches.") == true)
        #expect(rare?.action == nil)

        let country = note(
            message: "Popularity unavailable. Apple Ads does not support keyword popularity in Angola.", access: access
        )
        #expect(country?.text == "Apple Ads doesn't cover this country.")
        #expect(country?.action == nil)
    }

    @Test
    func anOldPopularityHasItsDateAndAWayOut() {
        let age: TimeInterval = 13 * 86_400
        let day = (now - age).formatted(.dateTime.day().month(.wide))

        let old = note(popularity: 27, age: age)
        #expect(old?.text == "Popularity is from \(day). The next refresh updates it.")
        #expect(old?.action == .refresh)

        let expired = note(popularity: 27, age: age, access: .expired)
        #expect(expired?.text == "Popularity is from \(day). Your Apple Ads sign-in has expired.")
        #expect(expired?.action == .reconnect)

        let refused = note(popularity: 27, age: age, access: .refused)
        #expect(refused?.text == "Popularity is from \(day). Apple Ads doesn't accept your key.")
        #expect(refused?.action == .openSettings)

        let lastYear = note(popularity: 27, age: 200 * 86_400)
        let dayWithYear = (now - 200 * 86_400).formatted(.dateTime.day().month(.wide).year())
        #expect(lastYear?.text.hasPrefix("Popularity is from \(dayWithYear).") == true)
    }

    @Test
    func aPopularityFromAFileWithoutADateSaysSo() {
        let imported = note(popularity: 27, date: .distantPast)
        #expect(imported?.text == "Popularity is from an imported file. The next refresh updates it.")
        #expect(imported?.action == .refresh)
    }

    @Test
    func aMissingPopularityOffersWhatHelps() {
        let failed = note(message: "Popularity failed to fetch. HTTP 503")
        #expect(failed?.text == "No popularity yet. The last request to Apple Ads failed. The next refresh tries again.")
        #expect(failed?.action == .refresh)
        #expect(failed?.hasSign == true)

        let limited = note(message: "Popularity failed to fetch. Apple is limiting requests. Try again in a few minutes.")
        #expect(limited?.text == "No popularity yet. Apple is limiting requests. Try again in a few minutes.")
        #expect(limited?.action == .refresh)

        let setup = note(message: "Popularity failed to fetch. Choose an app for popularity in Settings.")
        #expect(setup?.text == "No popularity yet. Choose an app for popularity in Settings.")
        #expect(setup?.action == .openSettings)
    }

    @Test
    func aKeywordNobodyAskedForYetHasNoSign() {
        let new = note()
        #expect(new?.text == "No popularity yet. The next refresh asks Apple Ads for it.")
        #expect(new?.hasSign == false)
        #expect(note(access: .expired)?.hasSign == true)
    }

    // MARK: - Last check

    @Test
    func onlyAFailureAfterTheLastCheckCounts() throws {
        func status(_ date: Date) -> KeywordRefreshStatusSnapshot {
            KeywordRefreshStatusSnapshot(
                rankingMessage: "Ranking failed to refresh. The App Store did not answer.", rankingUpdatedAt: date,
                popularityMessage: nil, popularityUpdatedAt: nil
            )
        }
        #expect(KeywordFailedCheck(row(ranks: [4])) == nil)
        #expect(KeywordFailedCheck(row(ranks: [4], status: status(now - 60))) == nil)
        let failedCheck = try #require(KeywordFailedCheck(row(ranks: [4], status: status(now + 60))))
        #expect(failedCheck.reason == "The App Store did not answer.")
        #expect(KeywordFailedCheck(row(status: status(now)))?.failedAt == now)
    }
}
