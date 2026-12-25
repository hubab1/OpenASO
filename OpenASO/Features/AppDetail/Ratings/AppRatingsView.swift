import SwiftData
import SwiftUI

/// The ratings page. One instance shows every app and only takes over their
/// values, because building the lists anew takes much longer.
struct AppRatingsView: View {
    private static let minReviewsWidth: CGFloat = 420
    /// Next to a scroll bar that is always visible, the countries need its width in addition.
    private static var minOverviewWidth: CGFloat {
        let hasScrollBar = NSScroller.preferredScrollerStyle == .legacy
        return 459 + (hasScrollBar ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0)
    }

    @Environment(AppServices.self) private var services
    @Environment(AppDetailOptions.self) private var options
    @Environment(\.isCovered) private var isCovered

    let model: AppRatingsModel
    let bundleID: String?
    let storefront: StorefrontFilter
    let finishedRefreshCount: Int

    @State private var reviews: ReviewListModel
    @State private var showsBoth = false
    /// Whether there is room for more than the narrowest overview next to the reviews.
    @State private var isRoomy = false

    init(
        model: AppRatingsModel, bundleID: String?, storefront: StorefrontFilter,
        finishedRefreshCount: Int, modelStore: BackgroundModelStore?
    ) {
        self.model = model
        self.bundleID = bundleID
        self.storefront = storefront
        self.finishedRefreshCount = finishedRefreshCount
        _reviews = State(initialValue: ReviewListModel(modelStore: modelStore))
    }

    var body: some View {
        // Nil when the overview and the reviews are next to each other.
        let section = showsBoth ? nil : options.ratingsSection
        // The line between them and the gap next to the sidebar take one point each.
        let minWidthForBoth = Self.minOverviewWidth + Self.minReviewsWidth + 2

        VStack(spacing: 0) {
            RatingsFilterBar(
                ratings: model.ratings, reviews: reviews, appStoreConnectStatus: appStoreConnectStatus, section: section
            )
            Divider()

            if let loadError = model.loadError {
                MessageRow(.failed, "The saved ratings could not be read.", details: loadError, action: .tryAgain {
                    Task { await model.reload() }
                })
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }

            HSplitView {
                if section != .reviews {
                    RatingsOverviewView(
                        model: model, countryCode: storefront.storefrontCode, period: options.ratingsPeriod
                    ) { code in
                        options.storefrontCode = code
                    }
                    .frame(
                        minWidth: showsBoth && isRoomy ? 540 : Self.minOverviewWidth,
                        maxWidth: showsBoth ? 640 : .infinity, maxHeight: .infinity
                    )
                }
                if section != .overview {
                    RatingsReviewsView(
                        list: reviews,
                        appStoreID: model.appStoreID,
                        storefrontCode: storefront.storefrontCode,
                        appStoreConnectStatus: appStoreConnectStatus,
                        showsFilters: showsBoth,
                        checkAppStoreConnect: { Task { await checkAppStoreConnect() } }
                    )
                    .frame(minWidth: Self.minReviewsWidth, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // Without it the two pages side by side would set the narrowest window.
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // Next to the sidebar, the split view of macOS 26 goes on below it, takes that part for its own
            // and leaves a gap at the right edge. It stays clear of the sidebar when it doesn't touch it.
            .padding(.leading, 1)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= minWidthForBoth } action: { showsBoth = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 1_100 } action: { isRoomy = $0 }
        // Every country of a refresh is stored at once.
        .followDatabase(model.appStoreID, every: .seconds(2)) { _ in
            await model.reload()
        }
        .task(id: ownershipCheck) {
            guard ownershipCheck != nil else { return }
            await checkAppStoreConnect()
        }
        .onChange(of: services.appStoreConnectCredentialStore.lastCheck?.isAccepted) { _, isAccepted in
            // Settings has found out that the key works after all.
            guard isAccepted == true, ownershipCheck != nil, case .failed = appStoreConnectStatus else { return }
            Task { await checkAppStoreConnect() }
        }
    }

    private func checkAppStoreConnect() async {
        await model.checkAppStoreConnect(bundleID: bundleID, using: services.appStoreConnectReviewService)
    }

    private var appStoreConnectStatus: RatingsAppStoreConnectStatus {
        model.appStoreConnectStatus(hasKey: services.appStoreConnectCredentialStore.hasCompleteCredentials)
    }

    private struct OwnershipCheck: Equatable {
        let appStoreID: Int64
        let bundleID: String?
        let credentials: AppStoreConnectCredentials
        let finishedRefreshCount: Int
    }

    /// Nil when there is nothing to ask App Store Connect.
    private var ownershipCheck: OwnershipCheck? {
        let credentials = services.appStoreConnectCredentialStore.credentials
        guard !isCovered, credentials.isComplete else { return nil }
        return OwnershipCheck(
            appStoreID: model.appStoreID,
            bundleID: bundleID,
            credentials: credentials,
            finishedRefreshCount: finishedRefreshCount
        )
    }
}

/// The row above the ratings: what is shown, for which countries and which period.
private struct RatingsFilterBar: View {
    @Environment(AppDetailOptions.self) private var options

    let ratings: AppRatings?
    let reviews: ReviewListModel
    let appStoreConnectStatus: RatingsAppStoreConnectStatus
    /// Nil when the overview and the reviews are next to each other.
    let section: RatingsSection?

    var body: some View {
        @Bindable var options = options

        HStack(spacing: 8) {
            if section != nil {
                Picker("Ratings", selection: $options.ratingsSection) {
                    ForEach(RatingsSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                // Purple is for the line and the chosen country.
                .tint(Color(white: 0.45))
                .labelsHidden()
                .fixedSize()
            }

            if section == .reviews {
                ReviewFilterBar(list: reviews, appStoreConnectStatus: appStoreConnectStatus) { countryPicker }
            } else {
                countryPicker
                    .layoutPriority(1)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        PeriodPicker(period: $options.ratingsPeriod)
                        lastCheck
                            // At the end of the row, unless the filters of the reviews are there.
                            .frame(maxWidth: section == nil ? nil : .infinity, alignment: .trailing)
                    }
                    PeriodPicker(period: $options.ratingsPeriod)
                    PeriodPicker(period: $options.ratingsPeriod, isCompact: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
    }

    private var countryPicker: some View {
        @Bindable var options = options
        return CountryPicker(
            selectionOrAll: $options.storefrontCode,
            counts: CountryCounts(title: "Ratings", values: ratings?.counts ?? [:])
        )
    }

    /// How old the numbers are. Without enough room for it, the table still says it for each country.
    @ViewBuilder
    private var lastCheck: some View {
        if let date = ratings?.checks(in: options.storefrontCode).last?.date {
            CheckedAgeText(date: date)
                .captionText()
                .fixedSize()
        }
    }
}

#Preview("Ratings Dashboard") {
    AppRatingsPreview()
}

private struct AppRatingsPreview: View {
    private let previewContainer: OpenASOPreviewContainer<Void>
    private let model: AppRatingsModel

    init() {
        previewContainer = OpenASOPreviewContainer(seed: Self.seed)
        model = AppRatingsStore(modelStore: BackgroundModelStore(modelContainer: previewContainer.modelContainer))
            .ratings(for: 6448311069)
    }

    var body: some View {
        AppRatingsView(
            model: model,
            bundleID: "com.openai.chat",
            storefront: .all,
            finishedRefreshCount: 0,
            modelStore: BackgroundModelStore(modelContainer: previewContainer.modelContainer)
        )
        .environment(AppDetailOptions())
        .environment(AppDetailRefreshModel())
        .openASOPreviewEnvironment(previewContainer)
        .frame(width: 1180, height: 720)
    }

    private static func seed(in modelContext: ModelContext) {
        let storeApp = StoreApp(
            appStoreID: 6448311069,
            bundleID: "com.openai.chat",
            name: "ChatGPT",
            sellerName: "OpenAI",
            iconURLString: nil,
            defaultPlatform: .iphone
        )
        modelContext.insert(storeApp)

        let rows: [(storefront: String, count: Int, previousCount: Int, rating: Double, previousRating: Double)] = [
            ("us", 1_024_420, 1_024_390, 4.83, 4.81),
            ("gb", 284_210, 284_260, 4.78, 4.79),
            ("ca", 196_440, 196_418, 4.72, 4.70),
            ("de", 152_806, 152_730, 4.64, 4.62),
            ("jp", 118_920, 118_940, 4.51, 4.54),
            ("au", 96_315, 96_270, 4.75, 4.73),
            ("fr", 88_120, 88_110, 4.58, 4.57),
            ("br", 74_890, 74_950, 4.69, 4.70),
            ("it", 68_420, 68_420, 4.20, 4.20),
            ("es", 64_810, 64_810, 4.201, 4.20),
            ("mx", 61_230, 61_230, 4.199, 4.20),
            ("nl", 58_940, 58_940, 4.204, 4.20),
            ("se", 56_770, 56_770, 4.205, 4.20),
            ("in", 54_120, 54_120, 4.195, 4.20)
        ]

        let observations = rows.flatMap { row in
            [
                (row.previousCount - 120, row.previousRating - 0.01, date(daysAgo: 2)),
                (row.previousCount, row.previousRating, date(daysAgo: 1)),
                (row.count, row.rating, date(hoursAgo: 1))
            ].map { count, rating, observedAt in
                RatingHistoryStore.Observation(
                    AppStorefrontRatingResult(
                        appStoreID: storeApp.appStoreID,
                        storefront: row.storefront,
                        ratingCount: count,
                        averageRating: rating,
                        ratingCounts: nil,
                        observedAt: observedAt,
                        source: .appStorePage
                    )
                )
            }
        }
        try? RatingHistoryStore.ingest(observations, storeApps: [storeApp.appStoreID: storeApp], in: modelContext)

        let reviewRows: [(storefront: String, reviewID: String, reviewer: String, title: String, content: String, rating: Int, daysAgo: Int)] = [
            ("us", "11001", "Maya", "Reliable every day", "The app opens quickly and the answers are useful for drafting and research. Voice mode has also been solid.", 5, 1),
            ("us", "11002", "Jordan", "Good but expensive", "The core product is excellent, but I would like clearer limits before I hit them during work.", 4, 8),
            ("gb", "11003", "Priya", "Sync issues", "My chats sometimes lag between devices. The content quality is good when everything catches up.", 3, 18),
            ("ca", "11004", "Noah", "Best assistant app", "It has become the main place I outline docs, summarize long emails, and check code snippets.", 5, 42)
        ]

        for reviewRow in reviewRows {
            modelContext.insert(
                AppStorefrontReview(
                    appStoreID: storeApp.appStoreID,
                    storefront: reviewRow.storefront,
                    reviewID: reviewRow.reviewID,
                    reviewerName: reviewRow.reviewer,
                    title: reviewRow.title,
                    content: reviewRow.content,
                    rating: reviewRow.rating,
                    reviewedAt: date(daysAgo: reviewRow.daysAgo),
                    version: "1.2026.120",
                    storeApp: storeApp
                )
            )
        }

        try? modelContext.save()
    }

    private static func date(daysAgo: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
    }

    private static func date(hoursAgo: Int) -> Date {
        Calendar.current.date(byAdding: .hour, value: -hoursAgo, to: .now) ?? .now
    }
}
