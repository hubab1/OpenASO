import SwiftUI

/// The row at the top: what is listed, and how old it is.
struct AllAppsFilterBar: View {
    @Bindable var model: AllAppsModel
    let page: AllAppsPage
    let checkedAt: Date?
    var isSearchFocused: FocusState<Bool>.Binding

    /// In a small window the names of the filters matter more than the word "Checked".
    @State private var isNarrow = false

    var body: some View {
        HStack(spacing: 8) {
            SearchField("Search keywords", text: $model.options.searchText, isFocused: isSearchFocused)
                .frame(minWidth: 120, maxWidth: 230)
                .layoutPriority(1)

            CountryPicker(
                selectionOrAll: $model.options.storefrontCode,
                counts: CountryCounts(title: "Changes", values: page.countryCounts)
            )
            .layoutPriority(2)

            if !page.apps.isEmpty || model.options.appStoreID != nil {
                Picker("App", selection: $model.options.appStoreID) {
                    Text("All Apps").tag(Int64?.none)
                    Divider()
                    ForEach(page.apps) { app in
                        Text(app.name).tag(Optional(app.id))
                    }
                }
                .labelsHidden()
                .frame(minWidth: 90, idealWidth: 120, maxWidth: 170)
                .fixedSize(horizontal: false, vertical: true)
                .help(page.apps.first { $0.id == model.options.appStoreID }?.name ?? "Choose App")
            }

            AllAppsPeriodPicker(period: $model.options.period)

            Spacer(minLength: 0)

            if let checkedAt {
                CheckedMomentText(date: checkedAt, isShort: isNarrow)
                    .lineLimit(1)
                    .captionText()
                    .layoutPriority(3)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .onGeometryChange(for: Bool.self) { $0.size.width < 760 } action: { isNarrow = $0 }
    }
}

/// The periods of all pages, and before them the time since the last check.
private struct AllAppsPeriodPicker: View {
    @Binding var period: Period?

    var body: some View {
        Picker("Period", selection: $period) {
            Text("Since Last Check").tag(Period?.none)
            Divider()
            ForEach(Period.allCases) { period in
                Text(period.title).tag(Optional(period))
            }
        }
        .labelsHidden()
        .fixedSize()
        .help("Choose Period")
    }
}

/// "Checked today at 05:12", or without its first word.
struct CheckedMomentText: View {
    let date: Date
    var isShort = false

    var body: some View {
        TimelineView(.everyDay) { timeline in
            let moment = DisplayText.dayAndTime(date, now: timeline.date)
            Text(isShort ? moment.prefix(1).localizedUppercase + moment.dropFirst() : "Checked \(moment)")
                .monospacedDigit()
                .help("The newest check in any app: \(DisplayText.moment(date))")
                .accessibilityLabel("Checked \(moment)")
        }
    }
}
