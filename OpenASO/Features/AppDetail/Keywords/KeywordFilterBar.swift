import SwiftUI

/// The row above the keywords: what is listed, and how old it is.
struct KeywordFilterBar: View {
    @Environment(AppDetailOptions.self) private var options

    let workspace: KeywordWorkspaceModel

    @FocusState private var isSearchFocused: Bool

    var body: some View {
        @Bindable var options = options

        HStack(spacing: 8) {
            SearchField("Search keywords", text: $options.searchText, isFocused: $isSearchFocused)
                .frame(minWidth: 140, maxWidth: 230)

            KeywordCountryPicker(workspace: workspace, code: $options.storefrontCode)

            PeriodPicker(period: $options.keywordState.period)

            KeywordFilterButton(state: $options.keywordState)

            Spacer(minLength: 8)

            if let checkedAt = workspace.lastCheckedAt {
                CheckedAgeText(date: checkedAt)
                    .captionText()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .onChange(of: options.searchRequest) {
            isSearchFocused = true
        }
    }
}

/// The countries with the most keywords come first.
private struct KeywordCountryPicker: View {
    let workspace: KeywordWorkspaceModel
    @Binding var code: String?

    var body: some View {
        let counts = (workspace.rows ?? []).reduce(into: [:]) { $0[$1.track.storefront, default: 0] += 1 }
        CountryPicker(selectionOrAll: $code, counts: CountryCounts(title: "Keywords", values: counts))
    }
}

private struct KeywordFilterButton: View {
    @Binding var state: KeywordWorkspaceState

    @State private var isShowingFilters = false

    var body: some View {
        Button("Filters", systemImage: "line.3.horizontal.decrease") { isShowingFilters.toggle() }
            .tint(state.hasActiveFilters ? .accentColor : nil)
            .help("Choose Filters")
            .popover(isPresented: $isShowingFilters, arrowEdge: .bottom) {
                KeywordFilterPopover(state: $state)
            }
    }
}
