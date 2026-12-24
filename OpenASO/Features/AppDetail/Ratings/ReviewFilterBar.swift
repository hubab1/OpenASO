import SwiftUI

/// Everything that limits the list of reviews, with the number of those that
/// are left. `country` goes between the search field and the menus.
struct ReviewFilterBar<Country: View>: View {
    @Environment(AppDetailOptions.self) private var options

    let list: ReviewListModel
    @ViewBuilder let country: Country

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var options = options

        HStack(spacing: 8) {
            SearchField("Search reviews", text: $options.reviewSearchText, isFocused: $isSearchFocused)
                .frame(minWidth: 120, maxWidth: 230)

            country

            Picker("Stars", selection: $options.reviewFilters.rating) {
                ForEach(ReviewRatingFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Choose Stars")

            PeriodPicker(period: $options.reviewFilters.period)

            Spacer(minLength: 8)

            Text(DisplayText.count(list.totalCount, "review"))
                .captionText()
                .fixedSize()
        }
        .onChange(of: options.reviewSearchRequest) {
            isSearchFocused = true
        }
    }
}

extension ReviewFilterBar where Country == EmptyView {
    init(list: ReviewListModel) {
        self.init(list: list) {}
    }
}
