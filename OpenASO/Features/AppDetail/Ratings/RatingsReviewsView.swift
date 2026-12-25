import SwiftUI

/// The reviews of an app: filters, notices and the list.
struct RatingsReviewsView: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailOptions.self) private var options

    let list: ReviewListModel
    let appStoreID: Int64
    /// Nil for all countries.
    let storefrontCode: String?
    let appStoreConnectStatus: RatingsAppStoreConnectStatus
    /// False when the row at the top of the page has the filters.
    let showsFilters: Bool
    let checkAppStoreConnect: () -> Void

    @State private var reviewToAnswer: AppStoreReviewValue?
    @State private var answeredTitle: String?

    var body: some View {
        let filter = ReviewFilter(
            appStoreID: appStoreID, storefrontCode: storefrontCode, options: options,
            canReply: appStoreConnectStatus.mayBeOwnApp
        )

        VStack(alignment: .leading, spacing: 10) {
            if showsFilters {
                ReviewFilterBar(list: list, appStoreConnectStatus: appStoreConnectStatus)
                    .padding(.horizontal, 20)
            }

            ReviewNotices(
                list: list,
                appStoreID: appStoreID,
                storefrontCode: storefrontCode,
                appStoreConnectStatus: appStoreConnectStatus,
                checkAppStoreConnect: checkAppStoreConnect,
                translateShownReviews: { list.translator.translateAll(list.reviews, with: translate, update: list.update) },
                answeredTitle: $answeredTitle
            )

            ReviewList(
                list: list,
                filter: filter,
                appStoreConnectStatus: appStoreConnectStatus,
                translate: { review in
                    Task { await list.translator.translate(review, with: translate, update: list.update) }
                },
                reply: { reviewToAnswer = $0 }
            )
        }
        .padding(.top, 10)
        .followDatabase(filter, every: .seconds(2)) { filter in
            await list.show(filter)
        }
        .onChange(of: filter) { answeredTitle = nil }
        .onAppear {
            list.translator.isAvailable = services.reviewTranslationService.canTranslateReviews
        }
        .sheet(item: $reviewToAnswer) { review in
            let showsTranslation = list.translator.state(of: review) == .translated
            ReviewReplySheet(review: review, showsTranslation: showsTranslation) { text in
                try await send(text, to: review)
                if filter.needsReply { answeredTitle = review.title(showsTranslation: showsTranslation) }
            }
        }
    }

    private func send(_ text: String, to review: AppStoreReviewValue) async throws {
        do {
            guard let modelStore = services.backgroundModelStore else { throw Self.unavailable }
            if let answered = try await services.appStoreConnectReviewService.reply(to: review, body: text, in: modelStore) {
                list.update(answered)
            }
            services.analyticsService.capture(.reviewReplySent(result: "success"))
        } catch {
            services.analyticsService.capture(.reviewReplySent(result: "failure"))
            throw error
        }
    }

    private func translate(_ review: AppStoreReviewValue, into language: String) async throws -> AppStoreReviewValue {
        func capture(_ result: String) {
            services.analyticsService.capture(.reviewTranslated(
                sourceLanguageKnown: review.languageCode != nil, result: result
            ))
        }
        do {
            guard let modelStore = services.backgroundModelStore else { throw Self.unavailable }
            let translated = try await services.reviewTranslationService.translate(review, to: language, in: modelStore)
            capture("success")
            return translated
        } catch {
            capture("failure")
            throw error
        }
    }

    private static var unavailable: OpenASOError {
        .providerUnavailable("The background model store is unavailable.")
    }
}

private struct ReviewList: View {
    let list: ReviewListModel
    let filter: ReviewFilter
    let appStoreConnectStatus: RatingsAppStoreConnectStatus
    let translate: (AppStoreReviewValue) -> Void
    let reply: (AppStoreReviewValue) -> Void

    var body: some View {
        ZStack {
            if !list.reviews.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(list.reviews) { review in
                            card(review)
                                .onAppear {
                                    Task { await list.didShow(review) }
                                }
                        }
                        ReviewListFooter(list: list)
                    }
                    .accessibilityLabel("Reviews")
                    .padding(EdgeInsets(top: 2, leading: 20, bottom: 20, trailing: 20))
                }
                // Other reviews begin at the top.
                .id(list.listID)
                .modifier(DimmedWhileOutdated(isOutdated: list.isOutdated))
            } else if case .failed(let error) = list.state {
                MessageRow(error: error, action: .tryAgain { Task { await list.retry() } })
                    .padding(.horizontal, 20)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else if list.state == .loaded {
                ReviewEmptyView(
                    state: ReviewEmptyState(filter: filter, summary: list.summary),
                    filter: filter,
                    isOwnApp: appStoreConnectStatus == .owned
                )
            } else {
                DelayedProgressView(title: "Loading reviews…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ review: AppStoreReviewValue) -> some View {
        ReviewCard(
            review: review,
            translation: list.translator.state(of: review),
            appStoreConnectStatus: appStoreConnectStatus,
            actions: ReviewCardActions(
                translate: { translate(review) },
                showOriginal: { list.translator.showOriginal($0, of: review) },
                reply: { reply(review) }
            )
        )
    }
}

/// Reviews that don't match the new filter turn pale until the others are there.
private struct DimmedWhileOutdated: ViewModifier {
    let isOutdated: Bool
    @State private var isDimmed = false

    func body(content: Content) -> some View {
        content
            .opacity(isDimmed ? 0.4 : 1)
            .task(id: isOutdated) {
                // Most of the time they are there at once.
                if isOutdated { try? await Task.sleep(for: .milliseconds(300)) }
                if !Task.isCancelled { isDimmed = isOutdated }
            }
    }
}

private struct ReviewListFooter: View {
    let list: ReviewListModel

    var body: some View {
        if case .failed(let error) = list.state {
            MessageRow(error: error, action: .tryAgain { Task { await list.retry() } })
        } else if list.hasMore {
            ProgressView()
                .controlSize(.small)
                .padding(.vertical, 10)
                .task(id: list.reviews.count) { await list.loadMore() }
        }
    }
}

/// Says why there are no reviews, with the button that helps.
private struct ReviewEmptyView: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailOptions.self) private var options
    @Environment(AppDetailRefreshModel.self) private var refresh

    let state: ReviewEmptyState
    let filter: ReviewFilter
    let isOwnApp: Bool

    var body: some View {
        // It changes many times during a refresh, so nothing else reads it.
        let activeRefresh = state.actions == [.refresh] ? services.refreshProgressStore.activeRefresh : nil

        if let loading = ReviewLoading(activeRefresh, appStoreID: filter.appStoreID) {
            ProgressView(loading.text)
                .monospacedDigit()
        } else {
            ContentUnavailableView {
                Label(state.title, systemImage: state.systemImage)
            } description: {
                if let activeRefresh, activeRefresh.phase.isRunning {
                    Text("\(activeRefresh.appName) is being refreshed at the moment.")
                } else if let text = state.text {
                    Text(text)
                }
            } actions: {
                HStack {
                    ForEach(state.actions, id: \.self) { action in
                        Button(action.rawValue) { perform(action) }
                            .disabled(action == .refresh && refresh.isBusy(services))
                    }
                }
            }
        }
    }

    private func perform(_ action: ReviewEmptyState.Action) {
        switch action {
        case .refresh:
            // App Store Connect sends the reviews of all countries at once.
            let scope: AppDetailManualRefreshScope = isOwnApp
                ? .app : filter.storefrontCode.map { .countries([$0]) } ?? .ratingsOfAllCountries
            refresh.start(scope, appStoreID: filter.appStoreID, workspace: .ratings, services: services)
        case .showAllCountries:
            options.storefrontCode = nil
        case .clearSearch:
            options.reviewSearchText = ""
        case .showAllReviews:
            options.reviewSearchText = ""
            options.reviewFilters = ReviewFilterState()
        }
    }
}

#if DEBUG
#Preview("Reviews") {
    @Previewable @State var services = AppServices.mocked(httpClient: PreviewHTTPClient())
    let reviews = [
        ("us", "Reliable every day", "The app opens quickly and the notes are useful.", 5, String?.none),
        ("gb", "Sync issues", "My notes sometimes lag between devices.", 3, "Thanks for the feedback. The next version fixes this."),
        ("de", "Hilfreich im Alltag", "Die Zusammenfassungen sind sehr gut, aber der Abgleich dauert lange.", 4, nil)
    ].enumerated().map { index, values in
        let review = AppStorefrontReview(
            appStoreID: 1, storefront: values.0, reviewID: "\(index)", reviewerName: "App Store customer",
            title: values.1, content: values.2, rating: values.3, reviewedAt: .now, version: "1.2", source: .appStoreConnect
        )
        review.ascReviewID = review.reviewID
        review.developerResponseBody = values.4
        review.developerResponseState = "PUBLISHED"
        return AppStoreReviewValue(review)
    }
    let summary = ReviewSummary(
        matchingCount: reviews.count, totalCount: reviews.count, countryHasReviews: true, hasAppStoreConnectReviews: true
    )

    RatingsReviewsView(
        list: ReviewListModel { _, _ in ReviewPage(reviews: reviews, summary: summary) },
        appStoreID: 1, storefrontCode: nil, appStoreConnectStatus: .owned, showsFilters: true, checkAppStoreConnect: {}
    )
    .environment(services)
    .environment(AppDetailOptions())
    .environment(AppDetailRefreshModel())
    .frame(width: 760, height: 640)
}
#endif
