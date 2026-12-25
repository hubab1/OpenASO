import Foundation
import SwiftData

struct AppDetailRatingsExportData: Sendable {
    let latestRatings: [AppDetailRatingLatestValue]
    let ratingSnapshots: [AppDetailRatingSnapshotValue]
}

struct AppDetailRatingLatestValue: Sendable {
    let appStoreID: Int64
    let storefront: String
    let ratingCount: Int?
    let averageRating: Double?
    let oneStarRatingCount: Int?
    let twoStarRatingCount: Int?
    let threeStarRatingCount: Int?
    let fourStarRatingCount: Int?
    let fiveStarRatingCount: Int?
    let ratingDate: String
    let observedAt: Date
    let sourceRaw: String

    init(_ latest: LatestAppRating) {
        self.appStoreID = latest.appStoreID
        self.storefront = latest.storefront
        self.ratingCount = latest.ratingCount
        self.averageRating = latest.exactAverageRating
        self.oneStarRatingCount = latest.oneStarRatingCount
        self.twoStarRatingCount = latest.twoStarRatingCount
        self.threeStarRatingCount = latest.threeStarRatingCount
        self.fourStarRatingCount = latest.fourStarRatingCount
        self.fiveStarRatingCount = latest.fiveStarRatingCount
        self.ratingDate = latest.ratingDate
        self.observedAt = latest.observedAt
        self.sourceRaw = latest.sourceRaw
    }
}

struct AppDetailRatingSnapshotValue: Sendable {
    let appStoreID: Int64
    let storefront: String
    let ratingDate: String
    let ratingCount: Int?
    let averageRating: Double?
    let oneStarRatingCount: Int?
    let twoStarRatingCount: Int?
    let threeStarRatingCount: Int?
    let fourStarRatingCount: Int?
    let fiveStarRatingCount: Int?
    let observedAt: Date

    init(_ snapshot: AppDailyRating) {
        self.init(RatingHistoryRecord(snapshot))
    }

    init(_ snapshot: RatingHistoryRecord) {
        self.appStoreID = snapshot.appStoreID
        self.storefront = snapshot.storefront
        self.ratingDate = snapshot.ratingDate
        self.ratingCount = snapshot.ratingCount
        self.averageRating = snapshot.averageRating
        self.oneStarRatingCount = snapshot.oneStarRatingCount
        self.twoStarRatingCount = snapshot.twoStarRatingCount
        self.threeStarRatingCount = snapshot.threeStarRatingCount
        self.fourStarRatingCount = snapshot.fourStarRatingCount
        self.fiveStarRatingCount = snapshot.fiveStarRatingCount
        self.observedAt = snapshot.observedAt
    }
}

enum AppDetailRatingsCSVExporter {
    /// The ratings of the chosen countries, most ratings first.
    static func latest(
        appStoreID: Int64,
        appName: String,
        selectedStorefrontFilter: StorefrontFilter,
        in modelContext: ModelContext
    ) throws -> CSVExport {
        let ratingsData = try fetchRatingsExportData(appStoreID: appStoreID, in: modelContext)
        let latestByStorefront = ratingsData.latestRatings.reduce(into: [String: AppDetailRatingLatestValue]()) { partial, latest in
            guard latest.appStoreID == appStoreID else { return }
            partial[latest.storefront] = latest
        }
        let previousSnapshotsByStorefront = previousRatingSnapshotsByStorefront(
            appStoreID: appStoreID,
            latestByStorefront: latestByStorefront,
            ratingSnapshots: ratingsData.ratingSnapshots
        )

        let rows = selectedStorefrontFilter.definitions
            .compactMap { definition -> RatingsCSVRow? in
                guard
                    let latest = latestByStorefront[definition.code],
                    latest.ratingCount != nil || latest.averageRating != nil
                else {
                    return nil
                }

                let previousSnapshot = previousSnapshotsByStorefront[definition.code]
                return RatingsCSVRow(
                    appName: CSVTable.text(appName),
                    appID: String(appStoreID),
                    storefront: definition.code,
                    store: definition.name,
                    ratingCount: latest.ratingCount.map(String.init) ?? "",
                    ratingCountChange: ratingCountChangeText(latest: latest, previousSnapshot: previousSnapshot),
                    averageRating: latest.averageRating.map(ratingDecimalString) ?? "",
                    averageRatingChange: averageRatingChangeText(latest: latest, previousSnapshot: previousSnapshot),
                    oneStarRatingCount: latest.oneStarRatingCount.map(String.init) ?? "",
                    oneStarRatingCountChange: starRatingCountChangeText(current: latest.oneStarRatingCount, previous: previousSnapshot?.oneStarRatingCount),
                    twoStarRatingCount: latest.twoStarRatingCount.map(String.init) ?? "",
                    twoStarRatingCountChange: starRatingCountChangeText(current: latest.twoStarRatingCount, previous: previousSnapshot?.twoStarRatingCount),
                    threeStarRatingCount: latest.threeStarRatingCount.map(String.init) ?? "",
                    threeStarRatingCountChange: starRatingCountChangeText(current: latest.threeStarRatingCount, previous: previousSnapshot?.threeStarRatingCount),
                    fourStarRatingCount: latest.fourStarRatingCount.map(String.init) ?? "",
                    fourStarRatingCountChange: starRatingCountChangeText(current: latest.fourStarRatingCount, previous: previousSnapshot?.fourStarRatingCount),
                    fiveStarRatingCount: latest.fiveStarRatingCount.map(String.init) ?? "",
                    fiveStarRatingCountChange: starRatingCountChangeText(current: latest.fiveStarRatingCount, previous: previousSnapshot?.fiveStarRatingCount),
                    ratingDate: latest.ratingDate,
                    observedAt: RatingsCSVFormat.string(from: latest.observedAt),
                    source: latest.sourceRaw
                )
            }
            .sorted {
                let leftCount = Int($0.ratingCount) ?? 0
                let rightCount = Int($1.ratingCount) ?? 0
                if leftCount == rightCount {
                    return $0.store.localizedCaseInsensitiveCompare($1.store) == .orderedAscending
                }
                return leftCount > rightCount
            }
        return CSVExport(
            csv: RatingsCSVFormat.encode(rows: rows),
            contents: "Ratings of \(DisplayText.count(rows.count, "country", "countries"))",
            isEmpty: rows.isEmpty
        )
    }

    /// Every check of the chosen period, the oldest of each country first. Each
    /// country has one check a day.
    /// - Parameter storefrontCode: Nil for all countries.
    static func history(
        appStoreID: Int64, appName: String, storefrontCode: String?, period: Period, in modelContext: ModelContext
    ) throws -> CSVExport {
        let checks = try RatingHistoryStore.fetch(
            appStoreIDs: [appStoreID],
            storefronts: storefrontCode.map(StorefrontCatalog.storefrontCodeAliases) ?? [],
            from: period.start() ?? .distantPast,
            in: modelContext
        )
        let countries = Dictionary(grouping: checks) { StorefrontCatalog.country($0.storefront) }
            .sorted { $0.key.name.localizedStandardCompare($1.key.name) == .orderedAscending }

        let rows = countries.flatMap { country, checks in
            checks.sorted { $0.observedAt < $1.observedAt }.map { historyCells(for: $0, in: country, appName: appName) }
        }
        let contents = "\(DisplayText.count(rows.count, "check")) of \(DisplayText.count(countries.count, "country", "countries"))"
        return CSVExport(
            csv: CSVTable.encode(headers: historyHeaders, rows: rows),
            contents: period == .allTime ? contents : "\(contents) from the \(period.title.lowercased())",
            isEmpty: rows.isEmpty
        )
    }

    private static func historyCells(
        for check: RatingHistoryRecord, in country: StorefrontDefinition, appName: String
    ) -> [String] {
        let counts = [
            check.ratingCount, check.oneStarRatingCount, check.twoStarRatingCount, check.threeStarRatingCount,
            check.fourStarRatingCount, check.fiveStarRatingCount
        ].map { $0.map(String.init) ?? "" }
        let place = [CSVTable.text(appName), String(check.appStoreID), country.name, country.code, check.ratingDate]
        let average = check.averageRating.map(ratingDecimalString) ?? ""
        return place + [counts[0], average] + counts.dropFirst() + [CSVTable.string(from: check.observedAt)]
    }

    private static let historyHeaders = [
        "App Name", "App Id", "Country", "Country Code", "Date", "Rating Count", "Average Rating",
        "1 Star Rating Count", "2 Star Rating Count", "3 Star Rating Count", "4 Star Rating Count", "5 Star Rating Count",
        "Checked At"
    ]

    private static func fetchRatingsExportData(
        appStoreID: Int64,
        in modelContext: ModelContext
    ) throws -> AppDetailRatingsExportData {
        let targetAppStoreID = appStoreID
        let latestDescriptor = FetchDescriptor<LatestAppRating>(
            predicate: #Predicate { latest in
                latest.appStoreID == targetAppStoreID
            },
            sortBy: [SortDescriptor(\.storefront, order: .forward)]
        )
        let snapshots = try RatingHistoryStore.recent(appStoreIDs: [appStoreID], limitPerApp: 1_000, in: modelContext)

        return AppDetailRatingsExportData(
            latestRatings: try modelContext.fetch(latestDescriptor).map(AppDetailRatingLatestValue.init),
            ratingSnapshots: snapshots.map(AppDetailRatingSnapshotValue.init)
        )
    }

    private static func previousRatingSnapshotsByStorefront(
        appStoreID: Int64,
        latestByStorefront: [String: AppDetailRatingLatestValue],
        ratingSnapshots: [AppDetailRatingSnapshotValue]
    ) -> [String: AppDetailRatingSnapshotValue] {
        Dictionary(uniqueKeysWithValues: latestByStorefront.compactMap { storefront, latest in
            let previousSnapshot = ratingSnapshots
                .filter { snapshot in
                    snapshot.appStoreID == appStoreID
                        && snapshot.storefront == storefront
                        && (snapshot.ratingDate != latest.ratingDate || snapshot.observedAt < latest.observedAt)
                }
                .sorted {
                    if $0.ratingDate == $1.ratingDate {
                        return $0.observedAt > $1.observedAt
                    }
                    return $0.ratingDate > $1.ratingDate
                }
                .first

            guard let previousSnapshot else { return nil }
            return (storefront, previousSnapshot)
        })
    }

    private static func ratingCountChangeText(
        latest: AppDetailRatingLatestValue,
        previousSnapshot: AppDetailRatingSnapshotValue?
    ) -> String {
        guard
            let latestCount = latest.ratingCount,
            let previousCount = previousSnapshot?.ratingCount
        else {
            return ""
        }

        return String(latestCount - previousCount)
    }

    private static func averageRatingChangeText(
        latest: AppDetailRatingLatestValue,
        previousSnapshot: AppDetailRatingSnapshotValue?
    ) -> String {
        guard
            let latestRating = latest.averageRating,
            let previousRating = previousSnapshot?.averageRating
        else {
            return ""
        }

        return ratingDecimalString(latestRating - previousRating)
    }

    private static func starRatingCountChangeText(current: Int?, previous: Int?) -> String {
        guard let current, let previous else { return "" }
        let delta = current - previous
        guard delta != 0 else { return "0" }
        return delta > 0 ? "+\(delta)" : String(delta)
    }

    /// Other programs read the file, so it has a decimal point in every country.
    private static func ratingDecimalString(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...4)).grouping(.never).locale(Locale(identifier: "en_US")))
    }
}
