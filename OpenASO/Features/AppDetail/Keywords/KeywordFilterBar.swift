import SwiftUI

/// The row above the keywords: what is listed, and how old it is.
struct KeywordFilterBar: View {
    @Environment(AppDetailOptions.self) private var options

    /// How many keywords the app has in each country.
    let countryCounts: [String: Int]
    let page: KeywordWorkspacePage

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var options = options

        // Less room first makes the search shorter, then the age, then the country.
        HStack(spacing: 8) {
            SearchField("Search keywords", text: $options.searchText, isFocused: $isSearchFocused)
                .frame(minWidth: 140, maxWidth: 230)
                .layoutPriority(1)

            CountryPicker(
                selectionOrAll: $options.storefrontCode,
                counts: CountryCounts(title: "Keywords", values: countryCounts)
            )
            .layoutPriority(3)

            PeriodPicker(period: $options.keywordState.period)

            KeywordFilterButton(
                state: $options.keywordState, matchCount: page.rows.count, keywordCount: page.keywordCount
            )
            .fixedSize()
            // It takes the free room, because a spacer would add another gap.
            .frame(maxWidth: .infinity, alignment: .leading)

            if let checkedAt = page.lastCheckedAt {
                ViewThatFits(in: .horizontal) {
                    CheckedAgeText(date: checkedAt)
                    CheckedAgeText(date: checkedAt, prefix: nil)
                }
                .lineLimit(1)
                .captionText()
                .layoutPriority(2)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .onChange(of: options.keywordSearchRequest) {
            isSearchFocused = true
        }
    }
}

private struct KeywordFilterButton: View {
    @Binding var state: KeywordWorkspaceState
    let matchCount: Int
    let keywordCount: Int

    @State private var isShowingFilters = false

    var body: some View {
        Button { isShowingFilters.toggle() } label: {
            Label {
                Text("Filters")
            } icon: {
                Image(systemName: state.hasActiveFilters
                    ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                    .foregroundStyle(state.hasActiveFilters ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    // Both icons take the same room.
                    .frame(width: 16)
            }
        }
        .help("Choose Filters")
        .accessibilityValue(state.hasActiveFilters ? "On" : "Off")
        .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
            KeywordFilterPopover(state: $state, matchCount: matchCount, keywordCount: keywordCount)
        }
    }
}
