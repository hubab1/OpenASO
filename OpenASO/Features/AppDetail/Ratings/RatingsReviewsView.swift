import SwiftData
import SwiftUI

struct RatingsReviewsView: View {
    @Environment(AppServices.self) private var services

    let appStoreID: Int64
    let storefront: StorefrontFilter
    let appStoreConnectStatus: RatingsAppStoreConnectStatus

    @State private var list: ReviewListModel
    @State private var timeFrame = ReviewTimeFrame.all
    @State private var ratingFilter = ReviewRatingFilter.all
    @State private var translations: [AppStoreReviewValue.ID: ReviewTranslationState] = [:]
    @State private var replyDraft: ReviewReplyDraft?
    @State private var replyErrorMessage: String?
    @State private var isSendingReply = false

    init(
        appStoreID: Int64,
        storefront: StorefrontFilter,
        appStoreConnectStatus: RatingsAppStoreConnectStatus,
        modelStore: BackgroundModelStore?
    ) {
        self.appStoreID = appStoreID
        self.storefront = storefront
        self.appStoreConnectStatus = appStoreConnectStatus
        _list = State(initialValue: ReviewListModel(modelStore: modelStore))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AppStoreConnectIndicator(status: appStoreConnectStatus)
                .padding(.top, 14)
                .padding(.horizontal, 18)

            HStack(spacing: 10) {
                Text("Time Period")
                    .font(.callout.weight(.semibold))

                Picker("Time Period", selection: $timeFrame) {
                    ForEach(ReviewTimeFrame.allCases) { option in
                        Text(option.title)
                            .tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 150)

                Text("Rating")
                    .font(.callout.weight(.semibold))

                Picker("Rating", selection: $ratingFilter) {
                    ForEach(ReviewRatingFilter.allCases) { option in
                        Text(option.title)
                            .tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 130)

                Spacer()

                ReviewCountLabel(list: list)
            }
            .padding(.top, 14)
            .padding(.horizontal, 18)

            ReviewList(
                list: list,
                emptyState: timeFrame == .all && ratingFilter == .all ? .noReviews : .noMatchingReviews,
                canReply: appStoreConnectStatus.usesAppStoreConnectReviews,
                translations: translations,
                translate: translate,
                reply: { review in
                    replyErrorMessage = nil
                    replyDraft = ReviewReplyDraft(review: review)
                }
            )
        }
        .followDatabase(ReviewFilter(
            appStoreID: appStoreID,
            storefrontCode: storefront.storefrontCode,
            timeFrame: timeFrame,
            rating: ratingFilter,
            source: appStoreConnectStatus.usesAppStoreConnectReviews ? .appStoreConnect : nil
        )) { filter in
            await list.show(filter)
        }
        .sheet(item: $replyDraft) { draft in
            ReviewReplySheet(
                review: draft.review,
                errorMessage: replyErrorMessage,
                isSending: isSendingReply,
                send: { body in
                    sendReply(body, for: draft.review)
                }
            )
            .frame(width: 520)
            .frame(minHeight: 360)
        }
    }

    private func sendReply(_ body: String, for review: AppStoreReviewValue) {
        guard !isSendingReply, let modelStore = services.backgroundModelStore else { return }

        isSendingReply = true
        replyErrorMessage = nil
        Task {
            do {
                if let review = try await services.appStoreConnectReviewService.reply(to: review, body: body, in: modelStore) {
                    list.update(review)
                }
                replyDraft = nil
                services.analyticsService.capture(.reviewReplySent(result: "success"))
            } catch {
                services.analyticsService.capture(.reviewReplySent(result: "failure"))
                replyErrorMessage = OpenASOError.map(error).localizedDescription
            }
            isSendingReply = false
        }
    }

    private func translate(_ review: AppStoreReviewValue) {
        guard translations[review.id] != .running, let modelStore = services.backgroundModelStore else { return }

        translations[review.id] = .running
        Task {
            let result: String
            do {
                list.update(try await services.reviewTranslationService.translate(review, to: "English", in: modelStore))
                translations[review.id] = nil
                result = "success"
            } catch {
                translations[review.id] = .failed(OpenASOError.map(error).localizedDescription)
                result = "failure"
            }
            services.analyticsService.capture(.reviewTranslated(
                sourceLanguageKnown: review.assumedLanguageCode?.isEmpty == false,
                result: result
            ))
        }
    }
}

enum ReviewTranslationState: Equatable {
    case running
    case failed(String)
}

private struct ReviewCountLabel: View {
    let list: ReviewListModel

    var body: some View {
        Text("\(list.reviews.count.formatted())/\(list.totalCount.formatted()) Reviews")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

private struct ReviewList: View {
    @Environment(AppServices.self) private var services

    let list: ReviewListModel
    let emptyState: ReviewEmptyState
    let canReply: Bool
    let translations: [AppStoreReviewValue.ID: ReviewTranslationState]
    let translate: (AppStoreReviewValue) -> Void
    let reply: (AppStoreReviewValue) -> Void

    @State private var canTranslate = false

    var body: some View {
        ZStack {
            if !list.reviews.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(list.reviews) { review in
                            ReviewCard(
                                review: review,
                                canReply: canReply && review.ascReviewID != nil,
                                canTranslate: canTranslate,
                                translation: translations[review.id],
                                translateAction: { translate(review) },
                                replyAction: { reply(review) }
                            )
                            .onAppear {
                                Task { await list.didShow(review) }
                            }
                        }

                        ReviewListFooter(list: list)
                    }
                    .padding(EdgeInsets(top: 0, leading: 18, bottom: 18, trailing: 18))
                }
                // Other reviews begin at the top.
                .id(list.listID)
            } else {
                switch list.state {
                case .loading:
                    DelayedProgressView()
                case .loaded:
                    ReviewEmptyContent(state: emptyState)
                case .failed:
                    ReviewListRetryView(list: list)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            canTranslate = services.reviewTranslationService.canTranslateReviews
        }
    }
}

private struct ReviewListFooter: View {
    let list: ReviewListModel

    var body: some View {
        if list.state == .failed {
            ReviewListRetryView(list: list)
                .padding(.vertical, 10)
        } else if list.hasMore {
            ProgressView()
                .padding(.vertical, 10)
                .task(id: list.reviews.count) { await list.loadMore() }
        }
    }
}

private struct ReviewListRetryView: View {
    let list: ReviewListModel

    var body: some View {
        VStack(spacing: 10) {
            Text("Could not load more results.")
                .font(.callout)
                .foregroundStyle(.secondary)

            Button("Retry") {
                Task { await list.retry() }
            }
        }
    }
}

private struct AppStoreConnectIndicator: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    let status: RatingsAppStoreConnectStatus

    var body: some View {
        switch status {
        case .notConnected:
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect App Store Connect to reply")
                        .font(.callout.weight(.semibold))
                    Text("Owned apps can show developer responses and send replies from this reviews view.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Connect", action: openAppStoreConnectSettings)
            }
            .padding(12)
            .background(Color.accentColor.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .checking:
            Label("Checking App Store Connect…", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        case .owned:
            Label("App Store Connect reviews enabled", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.green)
        case .publicOnly(let message):
            Label("Public reviews only. \(message)", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .error(let message):
            HStack(spacing: 8) {
                Label("App Store Connect issue: \(message)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Spacer()
                Button("Settings", action: openAppStoreConnectSettings)
            }
        }
    }

    private func openAppStoreConnectSettings() {
        services.settingsStore.requestSettingsFocus(.appStoreConnect)
        openSettings()
    }
}

#if DEBUG
#Preview("Ratings Reviews") {
    RatingsReviewsPreview()
}

@MainActor
private struct RatingsReviewsPreview: View {
    private let previewContainer: OpenASOPreviewContainer<Void>
    @State private var services: AppServices

    init() {
        let previewContainer = OpenASOPreviewContainer(seed: Self.seed)
        self.previewContainer = previewContainer
        _services = State(initialValue: AppServices.mocked(
            httpClient: PreviewHTTPClient(),
            modelContainer: previewContainer.modelContainer
        ))
    }

    var body: some View {
        RatingsReviewsView(
            appStoreID: 6448311069,
            storefront: .all,
            appStoreConnectStatus: .owned,
            modelStore: services.backgroundModelStore
        )
        .modelContainer(previewContainer.modelContainer)
        .environment(services)
        .frame(width: 760, height: 640)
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

        let reviews: [(storefront: String, reviewID: String, reviewer: String, title: String, content: String, rating: Int, daysAgo: Int, response: String?)] = [
            ("us", "asc-11001", "Maya", "Reliable every day", "The app opens quickly and the answers are useful for drafting, research, and checking tone before I send notes.", 5, 1, nil),
            ("us", "asc-11002", "Jordan", "Good but expensive", "The product is excellent, but I would like clearer limits before I hit them during focused work.", 4, 5, "Thanks for the thoughtful feedback. We are working on making plan limits easier to understand."),
            ("gb", "asc-11003", "Priya", "Sync issues", "My chats sometimes lag between devices. The answer quality is good when everything catches up.", 3, 12, nil),
            ("ca", "asc-11004", "Noah", "Best assistant app", "It has become the main place I outline docs, summarize long emails, and check code snippets.", 5, 35, nil),
            ("de", "asc-11005", "Klara", "Hilfreich im Alltag", "Die Antworten sind sehr gut, aber ich wunsche mir schnellere Ubersetzungen in langen Chats.", 4, 46, nil)
        ]

        for review in reviews {
            let appReview = AppStorefrontReview(
                appStoreID: storeApp.appStoreID,
                storefront: review.storefront,
                reviewID: review.reviewID,
                reviewerName: review.reviewer,
                title: review.title,
                content: review.content,
                rating: review.rating,
                reviewedAt: date(daysAgo: review.daysAgo),
                version: "1.2026.120",
                source: .appStoreConnect,
                storeApp: storeApp
            )
            appReview.ascReviewID = review.reviewID
            appReview.assumedLanguageCode = review.storefront == "de" ? "de" : "en"
            if let response = review.response {
                appReview.developerResponseID = "\(review.reviewID)-response"
                appReview.developerResponseBody = response
                appReview.developerResponseState = "PUBLISHED"
                appReview.developerResponseModifiedAt = date(daysAgo: max(0, review.daysAgo - 1))
            }
            modelContext.insert(appReview)
        }

        try? modelContext.save()
    }

    private static func date(daysAgo: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
    }
}
#endif
