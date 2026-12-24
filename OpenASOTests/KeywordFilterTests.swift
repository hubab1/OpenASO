import Foundation
import Testing
@testable import OpenASO

/// The filters of the keyword page and the words they are shown with.
struct KeywordFilterTests {
    // MARK: - Numbers

    @Test
    func anEmptyFieldMeansNoLimit() {
        #expect(NumberRange().contains(nil))
        #expect(NumberRange().contains(500))
        #expect(NumberRange(from: 10).contains(10) && !NumberRange(from: 10).contains(9))
        #expect(NumberRange(to: 10).contains(1) && !NumberRange(to: 10).contains(11))
        #expect(!NumberRange(from: 1).contains(nil))
        #expect(!NumberRange(to: 200).contains(nil))
    }

    @Test
    func aFromAboveToIsReadTheOtherWayRound() {
        let range = NumberRange(from: 60, to: 40)
        #expect(range.contains(50) && range.contains(40) && !range.contains(61))
        #expect(range.text == "40–60")
        #expect(range.inOrder == NumberRange(40...60))
        #expect(range.limits(in: 1...50) == 40...50)
    }

    @Test
    func rangesHaveShortTexts() {
        #expect(NumberRange(60...100).text == "60–100")
        #expect(NumberRange(from: 60).text == "from 60")
        #expect(NumberRange(to: 40).text == "up to 40")
        #expect(NumberRange(7...7).text == "7")
    }

    // MARK: - Show

    @Test
    func oneChoiceOfShowReplacesTheOther() {
        var state = KeywordWorkspaceState()
        #expect(state.show == .all)
        let lost = KeywordChangeFilter(change: .droppedOut, since: .period)
        state.show = .change(lost)
        #expect(state.change == lost)
        state.show = .notRanked
        #expect(state.change == nil)
        #expect(state.rank == .notRanked)
        state.show = .failedChecks
        #expect(state.rank == .any)
        #expect(state.showsOnlyFailedChecks)
        #expect(state.show == .failedChecks)
        state.show = .all
        #expect(!state.hasActiveFilters)
    }

    @Test
    func typedLimitsStayWithAChangeButNotWithoutARank() {
        var state = KeywordWorkspaceState()
        state.rank.numbers = NumberRange(1...10)
        state.show = .change(KeywordChangeFilter(change: .up, since: .period))
        #expect(state.rank == .range(NumberRange(1...10)))
        state.show = .all
        #expect(state.rank == .range(NumberRange(1...10)))
        state.show = .notChecked
        #expect(state.rank.numbers.isEmpty)
        // Typing a rank ends "Not Checked Yet".
        state.rank.numbers.from = 3
        #expect(state.show == .all)
        state.rank.numbers.from = nil
        #expect(state.rank == .any)
    }

    @Test
    func resetKeepsThePeriod() {
        var state = KeywordWorkspaceState()
        state.period = .last90Days
        #expect(!state.hasActiveFilters)
        state.selectedPlatformFilter = .platform(.ipad)
        state.popularity.from = 40
        #expect(state.hasActiveFilters)
        state.resetFilters()
        #expect(!state.hasActiveFilters)
        #expect(state.period == .last90Days)
    }

    // MARK: - Tags

    @Test
    func everyLimitHasATagThatTakesItAway() {
        var state = KeywordWorkspaceState()
        state.selectedPlatformFilter = .platform(.ipad)
        state.change = KeywordChangeFilter(change: .up, since: .period)
        state.rank = .range(NumberRange(1...10))
        state.popularity = NumberRange(60...100)
        state.showsOnlyFailedChecks = true

        let tags = KeywordFilterTag.all(searchText: " ai ", state: state)
        #expect(tags.map(\.title) == [
            "Search “ai”", "iPad", "Went up in the last 7 days", "Rank 1–10", "Not updated", "Popularity 60–100"
        ])
        for tag in tags { state.remove(tag.kind) }
        #expect(!state.hasActiveFilters)
        #expect(KeywordFilterTag.all(searchText: "  ", state: state).isEmpty)

        // Country and period have their own menus.
        state.period = .allTime
        #expect(KeywordFilterTag.all(searchText: "", state: state).isEmpty)
    }

    @Test
    func changesSayWhatTheyAreComparedWith() {
        let lost = KeywordChangeFilter(change: .droppedOut, since: .lastCheck)
        #expect(lost.text(in: .last7Days) == "Dropped out since the last check")
        #expect(lost.title(in: .last7Days) == "Dropped Out Since the Last Check")
        let up = KeywordChangeFilter(change: .up, since: .period)
        #expect(up.text(in: .last12Months) == "Went up in the last 12 months")
        #expect(up.title(in: .last30Days) == "Went Up in the Last 30 Days")
        #expect(up.text(in: .allTime) == "Went up since the first check")
        #expect(up.title(in: .allTime) == "Went Up Since the First Check")
    }

    @Test
    func voiceOverReadsTheNumberWithItsMeaning() {
        func text(_ change: KeywordChange, _ count: Int) -> String {
            KeywordFigures.Subject.change(.init(change: change, since: .period)).text(for: count, in: .last7Days)
        }
        #expect(text(.up, 9) == "9 keywords went up in the last 7 days")
        #expect(text(.new, 1) == "1 keyword is new in the last 7 days")
        #expect(text(.same, 15) == "15 keywords kept the same rank in the last 7 days")

        func text(_ rank: RankFilter, _ count: Int) -> String {
            KeywordFigures.Subject.rank(rank).text(for: count, in: .last7Days)
        }
        #expect(text(.range(NumberRange(1...5)), 19) == "19 keywords rank 1 to 5")
        #expect(text(.range(NumberRange(26...100)), 1) == "1 keyword ranks 26 to 100")
        #expect(text(.notRanked, 8) == "8 keywords are not ranked")
        #expect(text(.notChecked, 1) == "1 keyword is not checked yet")
    }
}

/// What the person chose, when another app or another page is opened.
@MainActor
struct AppDetailOptionsTests {
    private let options = AppDetailOptions()

    @Test
    func theNextAppStartsWithoutTheSearchAndFiltersOfTheLastOne() {
        options.storefrontCode = "de"
        options.searchText = "ai"
        options.reviewSearchText = "crash"
        options.keywordState.period = .last30Days
        options.keywordState.rank = .notRanked
        options.reviewFilters.period = .last90Days
        options.reviewFilters.stars = .oneAndTwo
        options.reviewFilters.needsReply = true

        options.clearForNextApp()
        #expect(options.searchText.isEmpty)
        #expect(options.reviewSearchText.isEmpty)
        #expect(options.keywordFilterTags.isEmpty)
        #expect(options.reviewFilters.stars == .all)
        #expect(!options.reviewFilters.needsReply)
        #expect(options.storefrontCode == "de")
        #expect(options.keywordState.period == .last30Days)
        #expect(options.reviewFilters.period == .last90Days)
    }

    @Test
    func tagsTakeAwaySearchAndFilters() throws {
        options.searchText = "ai"
        options.keywordState.popularity.from = 60
        #expect(options.keywordFilterTags.count == 2)
        options.remove(try #require(options.keywordFilterTags.first))
        #expect(options.searchText.isEmpty)
        #expect(options.keywordState.popularity.from == 60)
        options.clearKeywordFilters()
        #expect(options.keywordFilterTags.isEmpty)
    }

    @Test
    func failedKeywordsAreListedWithoutOtherFilters() {
        options.searchText = "ai"
        options.keywordState.rank = .notRanked
        options.showFailedChecks()
        #expect(options.keywordFilterTags.map(\.kind) == [.failedChecks])
    }

    @Test
    func searchGoesToTheFieldOfThePageOnScreen() {
        options.search()
        #expect(options.keywordSearchRequest == 1)
        options.workspaceView = .ratings
        options.search()
        #expect(options.ratingsSection == .reviews)
        #expect((options.keywordSearchRequest, options.reviewSearchRequest) == (1, 1))
    }
}

struct KeywordPageContentTests {
    @Test
    func thePageSaysWhyThereIsNoTable() {
        let error = ErrorText("Your keywords could not be read.")
        func content(app: Int?, country: Int = 0, matches: Int = 0, error: ErrorText? = nil) -> KeywordPageContent {
            KeywordPageContent(appKeywordCount: app, loadError: error, keywordCount: country, matchCount: matches)
        }
        #expect(content(app: nil) == .loading)
        #expect(content(app: nil, error: error) == .unreadable(error))
        #expect(content(app: 0) == .noKeywords)
        #expect(content(app: 4) == .noneInCountry(otherCount: 4))
        #expect(content(app: 4, country: 2) == .noMatches)
        #expect(content(app: 4, country: 2, matches: 1) == .table)
        // Keywords that were read before stay when reading them again fails.
        #expect(content(app: 4, country: 2, matches: 1, error: error) == .table)
    }

    @Test
    func anotherCountryIsNoReasonToSayThatThereAreNoKeywords() {
        #expect(KeywordPageContent.noneInCountryText(appName: "Otter", country: "Germany", otherCount: 4)
            == "Otter has no keywords in Germany, but 4 in other countries.")
        #expect(KeywordPageContent.noneInCountryText(appName: "Otter", country: "Germany", otherCount: 1)
            == "Otter has no keywords in Germany, but 1 in another country.")
    }
}
