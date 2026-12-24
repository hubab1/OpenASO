import SwiftData
import SwiftUI

/// Every cell of the sample keywords.
struct KeywordTableCellsPreview: View {
    private let preview = KeywordTablePreview()

    var body: some View {
        let columns = KeywordTableColumn.allCases
        let state = KeywordTableCellState(
            columns: columns,
            period: .last7Days,
            popularityAccess: .connected,
            freshPopularityDate: .now.addingTimeInterval(-7 * 86_400),
            checkingIDs: [],
            isRefreshing: false
        )

        Grid(alignment: .leading, horizontalSpacing: KeywordTableColumn.spacing, verticalSpacing: 8) {
            ForEach(Array(preview.rows.enumerated()), id: \.element.id) { index, row in
                GridRow {
                    ForEach(columns, id: \.self) { column in
                        KeywordTableCell(
                            column: column,
                            tableRow: KeywordTablePresentationRow(row: row, chartPlace: index.isMultiple(of: 2) ? index : nil),
                            state: state,
                            services: preview.services,
                            modelContext: preview.previewContainer.modelContainer.mainContext
                        ) { _ in }
                        .frame(width: column.tableColumn.minWidth)
                    }
                }
            }
        }
        .padding(24)
        .openASOPreviewEnvironment(preview.previewContainer)
    }
}

struct KeywordTableNotesPreview: View {
    private let preview = KeywordTablePreview()

    var body: some View {
        if let row = preview.rows.first {
            KeywordNotesSheet(row: row) { _ in }
        }
    }
}

struct KeywordTableSupportPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                RankingPositionBadge(rank: 1, hasSnapshot: true)
                RankingPositionBadge(rank: 2, hasSnapshot: true)
                RankingPositionBadge(rank: 3, hasSnapshot: true)
                RankingPositionBadge(rank: 12, hasSnapshot: true)
            }

            Text("flight tracker".highlightingMatches(of: "flight"))
                .font(.headline)
        }
        .padding(24)
        .frame(width: 380, alignment: .leading)
    }
}

enum KeywordRankingListPreviewFixtures {
    static func seed(in modelContext: ModelContext) -> (row: KeywordWorkspaceRow, trackedAppStoreID: Int64) {
        makeSeed(in: modelContext, includesRankingApps: true)
    }

    static func seedEmptyRanking(in modelContext: ModelContext) -> (row: KeywordWorkspaceRow, trackedAppStoreID: Int64) {
        makeSeed(in: modelContext, includesRankingApps: false)
    }

    private static func makeSeed(
        in modelContext: ModelContext,
        includesRankingApps: Bool
    ) -> (row: KeywordWorkspaceRow, trackedAppStoreID: Int64) {
        let trackedApp = TrackedApp(
            appStoreID: 1358823008,
            bundleID: "com.flightyapp.flighty",
            name: "Flighty - Live Flight Tracker",
            subtitle: "World's Fastest Delay Alerts",
            sellerName: "Flighty LLC",
            defaultPlatform: .iphone
        )
        let storefront = Storefront(code: "us", name: "United States", flagEmoji: "US", languageCode: "en")
        let query = try! KeywordQuery.fetchOrInsert(
            term: "flight tracker",
            storefront: storefront.code,
            platform: .iphone,
            in: modelContext
        )
        let track = TrackedAppKeyword(
            term: "flight tracker",
            storefront: storefront.code,
            platform: .iphone,
            trackedApp: trackedApp,
            query: query
        )
        track.notes = "High intent keyword from the Flighty import."
        track.rankingAppCount = includesRankingApps ? 164 : 0

        let metrics = KeywordDailyMetric(
            queryKey: track.queryKey,
            keyword: track.term,
            storefront: track.storefront,
            platform: track.platform,
            popularityScore: 82,
            difficultyScore: 79,
            source: .appleAdsPopularity
        )
        let trendSnapshots = [
            TrackedKeywordDailyRanking(rank: 12, searchedAt: Calendar.current.date(byAdding: .day, value: -6, to: .now) ?? .now, source: .iTunesFallback, resultCount: 151, keywordTrack: track),
            TrackedKeywordDailyRanking(rank: 8, searchedAt: Calendar.current.date(byAdding: .day, value: -4, to: .now) ?? .now, source: .iTunesFallback, resultCount: 158, keywordTrack: track),
            TrackedKeywordDailyRanking(
                rank: includesRankingApps ? 5 : nil,
                searchedAt: Calendar.current.date(byAdding: .hour, value: -2, to: .now) ?? .now,
                source: .iTunesFallback,
                resultCount: includesRankingApps ? 164 : 0,
                keywordTrack: track
            )
        ]
        let snapshot = trendSnapshots[2]

        modelContext.insert(trackedApp)
        modelContext.insert(storefront)
        modelContext.insert(track)
        modelContext.insert(metrics)
        trackedApp.keywordTracks.append(track)
        trendSnapshots.forEach {
            modelContext.insert($0)
            track.snapshots.append($0)
        }

        let calendar = Calendar.current

        if includesRankingApps {
            flightTrackerApps.forEach { app in
                let releaseDate = calendar.date(byAdding: .day, value: -(4_200 - app.position * 145), to: .now)
                let currentVersionReleaseDate = calendar.date(byAdding: .day, value: -app.position * 4, to: .now)
                let storeApp = StoreApp(
                    appStoreID: app.appStoreID,
                    bundleID: app.bundleID,
                    name: app.name,
                    subtitle: app.subtitle,
                    sellerName: app.sellerName,
                    iconURLString: app.iconURLString,
                    releaseDate: releaseDate,
                    currentVersionReleaseDate: currentVersionReleaseDate,
                    version: "8.\(app.position).0",
                    defaultPlatform: .iphone
                )
                let result = TrackedKeywordRankedResult(
                    position: app.position,
                    appStoreID: app.appStoreID,
                    bundleID: app.bundleID,
                    name: app.name,
                    subtitle: app.subtitle,
                    sellerName: app.sellerName,
                    snapshot: snapshot
                )
                modelContext.insert(storeApp)
                modelContext.insert(result)
                seedRatingsHistory(
                    for: storeApp,
                    storefront: storefront.code,
                    position: app.position,
                    state: ratingHistoryState(for: app.position),
                    in: modelContext
                )
                snapshot.topResults.append(result)
            }
        }

        try? modelContext.save()

        let storefrontDefinition = StorefrontDefinition(
            code: storefront.code,
            name: storefront.name,
            flagEmoji: storefront.flagEmoji,
            title: storefront.title
        )
        let row = KeywordWorkspaceRow(
            track: track,
            storefront: storefrontDefinition,
            metrics: metrics,
            latestSnapshot: snapshot,
            trendSnapshots: trendSnapshots,
            rankingApps: snapshot.sortedTopResults
        )
        return (row, trackedApp.appStoreID)
    }

    private static func ratingHistoryState(for position: Int) -> RatingHistoryPreviewState {
        switch position {
        case 2:
            return .none
        case 4:
            return .partial
        default:
            return .full
        }
    }

    private enum RatingHistoryPreviewState {
        case full
        case partial
        case none
    }

    private static let flightTrackerApps: [PreviewRankingApp] = [
        PreviewRankingApp(position: 1, appStoreID: 382233851, bundleID: "com.flightradar24free", name: "Flightradar24 | Flight Tracker", subtitle: "Live plane tracking and flight status", sellerName: "Flightradar24 AB", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/17/b6/1a/17b61adf-2c94-6ba0-e6bb-cc4f3dd14a10/AppIcon-0-0-1x_U007epad-0-1-0-85-220.png/100x100bb.jpg"),
        PreviewRankingApp(position: 2, appStoreID: 533365777, bundleID: "com.impalastudios.flighttracker", name: "Flight Tracker +", subtitle: "Flight delays, gates and airport boards", sellerName: "Impala Studios B.V.", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/0e/ce/7b/0ece7b19-c792-442f-c56b-e68aad277ac2/tft_appicon_2025-0-0-1x_U007epad-0-1-0-0-sRGB-0-0-85-220.png/100x100bb.jpg"),
        PreviewRankingApp(position: 3, appStoreID: 316793974, bundleID: "com.flightaware.flightaware-free", name: "FlightAware Flight Tracker", subtitle: "Real-time flight status and maps", sellerName: "FlightAware", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/68/28/a7/6828a705-344b-01c3-2aeb-13d940c1a24f/AppIcon-0-0-1x_U007emarketing-0-11-0-85-220.png/100x100bb.jpg"),
        PreviewRankingApp(position: 4, appStoreID: 399057337, bundleID: "com.flightview.flightview", name: "Flightview - Flight Tracker", subtitle: "Real-time flight information", sellerName: "FlightView Inc.", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/bd/10/97/bd109740-028f-f064-a33f-cd3db97072f9/AppIcon-0-0-1x_U007epad-0-1-85-220.png/100x100bb.jpg"),
        PreviewRankingApp(position: 5, appStoreID: 1358823008, bundleID: "com.flightyapp.flighty", name: "Flighty - Live Flight Tracker", subtitle: "World's Fastest Delay Alerts", sellerName: "Flighty LLC", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/af/2c/83/af2c83ad-92c0-7ab7-9e47-80e71479bd96/AppIcon-0-1x_U007epad-0-1-0-sRGB-85-220-0.png/100x100bb.jpg"),
        PreviewRankingApp(position: 6, appStoreID: 572700574, bundleID: "com.conducivetech.flightstats", name: "FlightStats", subtitle: "Flight status and airport tracking", sellerName: "LNRS Data Services Limited", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/cc/c9/76/ccc976ef-5581-2d2a-947a-840fe8c11845/AppIcon-0-0-1x_U007emarketing-0-7-0-0-85-220.png/100x100bb.jpg"),
        PreviewRankingApp(position: 7, appStoreID: 361273585, bundleID: "com.pinkfroot.planefinderfree", name: "Plane Finder - Flight Tracker", subtitle: "Live air traffic in a map view", sellerName: "pinkfroot limited", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple221/v4/7d/24/12/7d24120c-3f6c-d5df-adda-1c6a9d15271e/AppLiveIcon-0-1x_U007epad-0-1-0-0-sRGB-GLES2_U002c0-512MB-85-220-0.png/100x100bb.jpg"),
        PreviewRankingApp(position: 8, appStoreID: 1097815000, bundleID: "com.apalonapps.radarfree", name: "Planes Live - Flight Tracker", subtitle: "Worldwide plane tracking and alerts", sellerName: "Mosaic S.r.l.", iconURLString: "https://is1-ssl.mzstatic.com/image/thumb/Purple211/v4/b2/30/cc/b230cc6a-7ce9-338a-d65e-c0c05ee0b76b/AppIcon-0-0-1x_U007emarketing-0-8-0-0-85-220.png/100x100bb.jpg")
    ]

    private struct PreviewRankingApp {
        let position: Int
        let appStoreID: Int64
        let bundleID: String
        let name: String
        let subtitle: String
        let sellerName: String
        let iconURLString: String
    }

    private static func seedRatingsHistory(
        for storeApp: StoreApp,
        storefront: String,
        position: Int,
        state: RatingHistoryPreviewState,
        in modelContext: ModelContext
    ) {
        let calendar = Calendar.current
        let baseRatingCount = 620_000 - (position * 41_000)
        let averageRating = max(3.8, 4.82 - (Double(position) * 0.05))
        var ratingCount = baseRatingCount

        let startingDayOffset: Int
        switch state {
        case .full:
            startingDayOffset = 31
        case .partial:
            startingDayOffset = 8
        case .none:
            startingDayOffset = -1
        }

        guard startingDayOffset >= 0 else {
            let latest = LatestAppRating(
                appStoreID: storeApp.appStoreID,
                storefront: storefront,
                ratingCount: ratingCount,
                averageRating: averageRating,
                observedAt: .now,
                source: .iTunesSearch,
                storeApp: storeApp
            )
            modelContext.insert(latest)
            return
        }

        let observations = stride(from: startingDayOffset, through: 0, by: -1).map { dayOffset in
            let date = calendar.date(byAdding: .day, value: -dayOffset, to: .now) ?? .now
            ratingCount += previewRatingGrowth(position: position, dayIndex: startingDayOffset - dayOffset)
            return RatingHistoryStore.Observation(
                AppStorefrontRatingResult(
                    appStoreID: storeApp.appStoreID,
                    storefront: storefront,
                    ratingCount: ratingCount,
                    averageRating: averageRating,
                    ratingCounts: nil,
                    observedAt: date,
                    source: .iTunesSearch
                ),
                ratingDate: LatestAppRating.utcDayString(for: date)
            )
        }
        try? RatingHistoryStore.ingest(observations, storeApps: [storeApp.appStoreID: storeApp], in: modelContext)
    }

    private static func previewRatingGrowth(position: Int, dayIndex: Int) -> Int {
        let bucketIndex = min(4, dayIndex / 6)
        let dayInBucket = dayIndex % 6
        let baseline = 36 + (position * 7)

        switch position % 5 {
        case 1:
            let ramp = [18, 28, 44, 72, 108][bucketIndex]
            return baseline + ramp + (dayInBucket * 5)
        case 2:
            let surge = bucketIndex == 2 ? 185 : 42 + (bucketIndex * 11)
            return baseline + surge + ((dayInBucket % 2) * 18)
        case 3:
            let taper = [128, 104, 74, 48, 30][bucketIndex]
            return baseline + taper - min(18, dayInBucket * 3)
        case 4:
            let pulse = [54, 142, 46, 166, 58][bucketIndex]
            return baseline + pulse + ((dayInBucket == 1 || dayInBucket == 4) ? 34 : 0)
        default:
            let steady = [78, 82, 76, 88, 80][bucketIndex]
            return baseline + steady + ((position + dayInBucket) % 4 * 9)
        }
    }
}
