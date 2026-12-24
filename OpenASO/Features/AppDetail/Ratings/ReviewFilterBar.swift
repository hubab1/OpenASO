import SwiftUI

/// Everything that limits the list of reviews, with the number of those that
/// are left. `country` goes between the search field and the menus.
struct ReviewFilterBar<Country: View>: View {
    @Environment(AppDetailOptions.self) private var options

    let list: ReviewListModel
    let appStoreConnectStatus: RatingsAppStoreConnectStatus
    @ViewBuilder let country: Country

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var options = options

        ReviewFilterBarLayout {
            SearchField("Search reviews", text: $options.reviewSearchText, isFocused: $isSearchFocused)
            country.fixedSize()
            ReviewStarsMenu(
                filter: $options.reviewFilters,
                offersNeedsReply: list.summary.hasAppStoreConnectReviews && appStoreConnectStatus.mayBeOwnApp
            )
            .startsSecondRow()
            PeriodPicker(period: $options.reviewFilters.period)
            ReviewCount(list: list)
        }
        .task(id: options.reviewSearchRequest) {
            // The request can be older than this bar, which goes away with the reviews.
            guard list.answeredSearchRequest != options.reviewSearchRequest else { return }
            list.answeredSearchRequest = options.reviewSearchRequest
            // A field that has just appeared does not take the cursor yet.
            await Task.yield()
            isSearchFocused = true
        }
    }
}

extension ReviewFilterBar where Country == EmptyView {
    init(list: ReviewListModel, appStoreConnectStatus: RatingsAppStoreConnectStatus) {
        self.init(list: list, appStoreConnectStatus: appStoreConnectStatus) {}
    }
}

/// Ticks levels of stars. The closed menu says which ones.
private struct ReviewStarsMenu: View {
    @Binding var filter: ReviewFilterState
    let offersNeedsReply: Bool

    var body: some View {
        let title = filter.menuTitle(offersNeedsReply: offersNeedsReply)

        Menu(title) {
            preset("All Stars", .all)
            preset("1 and 2 Stars", .oneAndTwo)
            Divider()
            ForEach((1...5).reversed(), id: \.self) { level in
                Toggle(ReviewStars([level]).title, isOn: Binding {
                    filter.stars.levels.contains(level)
                } set: { _ in
                    filter.stars = filter.stars.toggling(level)
                })
            }
            if offersNeedsReply {
                Divider()
                Toggle("Needs Reply", isOn: $filter.needsReply)
            }
        }
        .fixedSize()
        .accessibilityLabel("Stars")
        .accessibilityValue(title)
        .help("Choose Stars")
    }

    private func preset(_ title: String, _ stars: ReviewStars) -> some View {
        Toggle(title, isOn: Binding { filter.stars == stars } set: { _ in filter.stars = stars })
    }
}

private struct ReviewCount: View {
    let list: ReviewListModel

    var body: some View {
        // The stack stays when it is empty, which keeps its place in the row.
        HStack(spacing: 6) {
            if list.isOutdated {
                DelayedProgressView()
                    .controlSize(.small)
            }
            if list.shownFilter != nil, list.summary.totalCount > 0 {
                Text(list.summary.countText)
                    .captionText()
                    .monospacedDigit()
            }
        }
        .fixedSize()
    }
}
