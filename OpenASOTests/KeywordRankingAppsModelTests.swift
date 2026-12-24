import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingAppsModelTests {
    private func model(
        _ rows: [KeywordRankingCatalogRow], own: Int64? = nil, tracked: Set<Int64> = []
    ) -> KeywordRankingAppsModel {
        let model = KeywordRankingAppsModel(ownAppStoreID: own)
        model.show(.sample(rows, tracked: tracked))
        return model
    }

    /// Apps with the IDs 1 to `count` on the ranks 1 to `count`.
    private func rows(_ count: Int) -> [KeywordRankingCatalogRow] {
        (1 ... count).map { .sample(Int64($0), rank: $0) }
    }

    // MARK: Rows

    @Test
    func theOpenAppIsSelectedAndKnownAppsAreTagged() {
        let model = model(rows(4), own: 2, tracked: [2, 3])

        #expect(model.selectedIDs == [2])
        #expect(model.ownApp?.position == 2)
        #expect(model.rows.map(\.tag) == [nil, .thisApp, .tracked, nil])

        model.markTracked([4])
        #expect(model.rows.last?.tag == .tracked)
        #expect(model.isTracked(4))
        #expect(!model.isTracked(1))
    }

    @Test
    func theSearchFindsWhatTheRowsShowAndKeepsEverythingElse() {
        let model = model([
            .sample(1, rank: 1, name: "Otter", subtitle: "Voice notes"),
            .sample(2, rank: 2, name: "Café Notes"),
            .sample(3, rank: 3, name: "Granola"),
        ])
        model.toggleTicks(of: [3])
        #expect(!model.isSearching)

        model.searchText = " cafe "
        #expect(model.rows.map(\.id) == [2])
        #expect(model.isSearching)
        model.searchText = "notes"
        #expect(model.rows.map(\.id) == [1, 2])
        // The row of the first app shows its subtitle in place of the developer.
        model.searchText = "developer"
        #expect(model.rows.map(\.id) == [2, 3])
        model.searchText = "nothing like this"
        #expect(model.rows.isEmpty)
        #expect(model.apps.count == 3)
        #expect(model.tickedIDs == [3])
        model.searchText = ""
        #expect(model.rows.map(\.id) == [1, 2, 3])
    }

    @Test
    func missingValuesComeLastInBothDirectionsAndTiesKeepTheirRanks() {
        let model = model([
            .sample(1, rank: 1),
            .sample(2, rank: 2, releaseDate: Date(timeIntervalSince1970: 200)),
            .sample(3, rank: 3, releaseDate: Date(timeIntervalSince1970: 100)),
            .sample(4, rank: 4, releaseDate: Date(timeIntervalSince1970: 200)),
        ])
        guard var comparator = KeywordRankingColumn.released.tableColumn(showsScreenshots: false).comparator else {
            Issue.record("The release date can't be sorted")
            return
        }

        model.sortOrder = [comparator]
        #expect(model.rows.map(\.id) == [3, 2, 4, 1])
        comparator.order = .reverse
        model.sortOrder = [comparator]
        #expect(model.rows.map(\.id) == [2, 4, 3, 1])
    }

    @Test
    func aRowShowsItsPriceItsRefreshesAndWhetherItsScreenshotsWereRead() {
        let model = model([.sample(1, rank: 1, screenshots: ["https://example.com/1.png"]), .sample(2, rank: 2)])
        #expect(model.rows.map(\.screenshots) == [nil, nil])

        let price = RankedAppPriceResult(
            appStoreID: 1, storefrontCode: "us",
            value: .paid(amount: 4.99, displayPrice: "$4.99", currencyCode: "USD"), observedAt: .now
        )
        model.show(prices: [1: price])
        model.show(revisions: [2: 5])
        #expect(model.rows.map(\.priceAmount) == [4.99, nil])
        #expect(model.rows.map(\.revision) == [0, 5])

        model.show(.sample(model.apps, includesScreenshots: true))
        #expect(model.rows.map(\.screenshots?.count) == [1, 0])
    }

    // MARK: Ticks

    @Test
    func tenAppsCanBeTicked() {
        let model = model(rows(12))

        model.toggleTicks(of: [1])
        #expect(model.canTickMore)
        // A long selection fills the free places.
        model.toggleTicks(of: Array(1 ... 12))
        #expect(model.tickedIDs == Set(1 ... 10))
        #expect(!model.canTickMore)
        model.toggleTicks(of: [11])
        #expect(!model.tickedIDs.contains(11))

        // All of them are ticked, so the same key takes the ticks away.
        model.toggleTicks(of: [9, 10])
        #expect(model.tickedIDs == Set(1 ... 8))
        model.removeTicks()
        #expect(model.tickedIDs.isEmpty)
        #expect(model.rows.allSatisfy { !$0.isTicked })
    }

    @Test
    func ticksStayWhileAnOlderCheckWithoutTheAppIsOpen() {
        let model = model(rows(6))
        model.toggleTicks(of: [2, 6])

        model.show(.sample(rows(3), checkID: "older"))
        #expect(model.tickedIDs == [2])
        #expect(!model.hasPriceChoice)

        model.show(.sample(rows(6)))
        #expect(model.tickedIDs == [2, 6])
    }

    @Test
    func ticksThatAnOlderCheckCannotShowGiveWay() {
        let model = model(rows(20))
        model.toggleTicks(of: Array(11 ... 20))

        model.show(.sample(rows(10), checkID: "older"))
        #expect(model.canTickMore)
        model.toggleTicks(of: [1])
        #expect(model.tickedIDs == [1])

        // Never more than ten, whichever check is open.
        model.show(.sample(rows(20)))
        #expect(model.tickedIDs == [1])
        model.toggleTicks(of: Array(1 ... 12))
        #expect(model.tickedIDs == Set(1 ... 10))
    }

    // MARK: Prices

    @Test
    func pricesSuggestTheFirstAppsAndTheOpenOne() {
        let model = model(rows(9), own: 8)
        #expect(model.priceApps.map(\.appStoreID) == [1, 2, 3, 4, 5, 8])
        #expect(model.priceChoice == .suggested(firstCount: 5, others: ["App 8"]))

        // One tick is not enough for a choice, but the app joins the suggestion.
        model.toggleTicks(of: [7])
        #expect(model.priceApps.map(\.appStoreID) == [1, 2, 3, 4, 5, 7, 8])
        #expect(model.priceChoice == .suggested(firstCount: 5, others: ["App 7", "App 8"]))
    }

    @Test
    func theOpenAppIsNotNamedTwiceWhenItIsAmongTheFirst() {
        let model = model(rows(3), own: 2)

        #expect(model.priceApps.map(\.appStoreID) == [1, 2, 3])
        #expect(model.priceChoice == .suggested(firstCount: 3, others: []))
    }

    @Test
    func twoTicksAreTheChoiceInTheOrderOfTheRanks() {
        let model = model(rows(9), own: 8)
        model.toggleTicks(of: [6])
        model.toggleTicks(of: [3])

        #expect(model.priceApps.map(\.appStoreID) == [3, 6])
        #expect(model.priceChoice == .ticked(2))
    }

    @Test
    func theMenuComparesASingleAppWithTheOpenOne() {
        let model = model(rows(9), own: 8)
        model.toggleTicks(of: [1, 2])

        model.tickOnly([4])
        #expect(model.tickedIDs == [4, 8])
        model.tickOnly([1, 5, 6])
        #expect(model.tickedIDs == [1, 5, 6])
        // The open app has nobody to be compared with, so the suggestion stays.
        model.tickOnly([8])
        #expect(model.tickedIDs == [8])
        #expect(model.priceChoice.isSuggestion)
    }
}
