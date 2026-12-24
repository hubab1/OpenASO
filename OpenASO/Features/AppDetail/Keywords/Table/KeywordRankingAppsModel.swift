import Foundation
import Observation

/// The apps of a ranking list the way a person arranges them: found, sorted, ticked and selected. All views of the
/// sheet share it, so they show the same rows in the same order.
@MainActor
@Observable
final class KeywordRankingAppsModel {
    /// The table of prices has room for this many apps.
    nonisolated static let maximumTickCount = 10
    /// "Prices" shows this many apps until a person ticks some.
    nonisolated static let suggestedPriceCount = 5

    /// The app this list was opened for. It is marked with "This App".
    let ownAppStoreID: Int64?

    /// The rows of the table.
    private(set) var rows: [KeywordRankingTableRow] = []
    /// All apps of the list by rank, also those that the search leaves out.
    private(set) var apps: [KeywordRankingCatalogRow] = []
    /// The ticked apps of this list.
    private(set) var tickedIDs: Set<Int64> = []
    var selectedIDs: Set<Int64> = []

    var searchText = "" {
        didSet { if searchText != oldValue { arrangeRows() } }
    }

    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }

    var sortOrder = [KeyPathComparator(\KeywordRankingTableRow.rank)] {
        didSet { arrangeRows() }
    }

    /// Ticks stay for apps that are missing in the list of an older check.
    @ObservationIgnored private var allTickedIDs: Set<Int64> = []
    @ObservationIgnored private var allRows: [KeywordRankingTableRow] = []
    private var includesScreenshots = false
    private var trackedIDs: Set<Int64> = []
    private var prices: [Int64: RankedAppPriceResult] = [:]
    private var revisions: [Int64: UInt64] = [:]

    init(ownAppStoreID: Int64?) {
        self.ownAppStoreID = ownAppStoreID
        selectedIDs = ownAppStoreID.map { [$0] } ?? []
    }

    var ownApp: KeywordRankingCatalogRow? {
        apps.first { $0.appStoreID == ownAppStoreID }
    }

    // MARK: Values from outside

    func show(_ snapshot: KeywordRankingListLoader.Snapshot?) {
        apps = snapshot?.rows ?? []
        includesScreenshots = snapshot?.includesScreenshots ?? false
        trackedIDs.formUnion(snapshot?.trackedAppStoreIDs ?? [])
        makeRows()
    }

    func show(prices: [Int64: RankedAppPriceResult]) {
        guard prices != self.prices else { return }
        self.prices = prices
        makeRows()
    }

    func show(revisions: [Int64: UInt64]) {
        guard revisions != self.revisions else { return }
        self.revisions = revisions
        makeRows()
    }

    func markTracked(_ ids: some Sequence<Int64>) {
        trackedIDs.formUnion(ids)
        makeRows()
    }

    func isTracked(_ id: Int64) -> Bool {
        id == ownAppStoreID || trackedIDs.contains(id)
    }

    // MARK: Ticks

    var canTickMore: Bool { tickedIDs.count < Self.maximumTickCount }

    /// Ticks all of these apps, or takes their ticks away when all have one. Apps that are too many stay without.
    func toggleTicks(of ids: [Int64]) {
        if tickedIDs.isSuperset(of: ids) {
            allTickedIDs.subtract(ids)
        } else {
            let room = Self.maximumTickCount - tickedIDs.count
            allTickedIDs.formUnion(ids.filter { !tickedIDs.contains($0) }.prefix(room))
            // Ticks that this list can't show give way, so that there are never too many.
            if allTickedIDs.count > Self.maximumTickCount { allTickedIDs.formIntersection(apps.map(\.appStoreID)) }
        }
        makeRows()
    }

    func removeTicks() {
        allTickedIDs = []
        makeRows()
    }

    /// Ticks exactly these apps. A single one is compared with the open app.
    func tickOnly(_ ids: [Int64]) {
        let companion = ids.count == 1 ? ownApp.map { [$0.appStoreID] } ?? [] : []
        allTickedIDs = Set((ids + companion).prefix(Self.maximumTickCount))
        makeRows()
    }

    /// Whether a person has chosen the apps for "Prices". A single app is nothing to compare.
    var hasPriceChoice: Bool { tickedIDs.count >= 2 }

    /// The apps for "Prices" by rank: the ticked ones, or else the first ones together with the open app.
    var priceApps: [KeywordRankingCatalogRow] {
        if hasPriceChoice {
            return apps.filter { tickedIDs.contains($0.appStoreID) }
        }
        return apps.prefix(Self.suggestedPriceCount) + suggestedOthers
    }

    var priceChoice: KeywordRankingPriceChoice {
        hasPriceChoice
            ? .ticked(tickedIDs.count)
            : .suggested(
                firstCount: min(apps.count, Self.suggestedPriceCount), others: suggestedOthers.map(\.appName)
            )
    }

    /// The open app and the only ticked one, when they come after the first apps.
    private var suggestedOthers: [KeywordRankingCatalogRow] {
        apps.dropFirst(Self.suggestedPriceCount).filter {
            $0.appStoreID == ownAppStoreID || tickedIDs.contains($0.appStoreID)
        }
    }

    // MARK: Rows

    private func makeRows() {
        tickedIDs = allTickedIDs.intersection(apps.map(\.appStoreID))
        allRows = apps.map { app in
            KeywordRankingTableRow(
                id: app.appStoreID,
                rank: app.position,
                name: app.appName,
                detail: app.subtitle ?? app.sellerName,
                sellerName: app.sellerName,
                iconURLString: app.iconURLString,
                revision: revisions[app.appStoreID, default: 0],
                tag: app.appStoreID == ownAppStoreID ? .thisApp : trackedIDs.contains(app.appStoreID) ? .tracked : nil,
                isTicked: tickedIDs.contains(app.appStoreID),
                ratingCount: app.ratingCount,
                averageRating: app.averageRating,
                price: prices[app.appStoreID],
                newRatings: app.newRatings,
                countryLanguage: app.countryLanguage,
                releaseDate: app.releaseDate,
                updateDate: app.currentVersionReleaseDate,
                screenshots: includesScreenshots ? app.screenshots : nil,
                hasPageDetails: app.storefrontMetadata?.includesDetails ?? false
            )
        }
        arrangeRows()
    }

    private func arrangeRows() {
        // Apps with the same value stay in the order of their ranks.
        rows = allRows
            .filter { $0.matches(searchText) }
            .sorted(using: sortOrder + [KeyPathComparator(\.rank)])
    }
}
