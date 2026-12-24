import SwiftUI

/// Everything besides search, country and period that limits the list of keywords.
struct KeywordFilterPopover: View {
    @Binding var state: KeywordWorkspaceState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Filters")
                .font(.headline)

            Picker("Device", selection: $state.selectedPlatformFilter) {
                ForEach(PlatformFilter.allCases) { filter in
                    Label(filter.title, systemImage: filter.systemImage)
                        .tag(filter)
                }
            }
            .pickerStyle(.menu)

            Divider()
            FilterRangeSlider(range: $state.popularityFilterRange, configuration: .popularity)
            Divider()
            FilterRangeSlider(range: $state.positionFilterRange, configuration: .position)
            Divider()
            Toggle("Changed only", isOn: $state.showsOnlyChangedKeywords)
                .toggleStyle(.checkbox)
            Divider()
            FilterRangeSlider(range: $state.changeFilterRange, configuration: .change)
            Divider()

            HStack {
                Spacer()
                Button("Reset") { state.resetFilters() }
                    .controlSize(.small)
                Spacer()
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}
