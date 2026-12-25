import SwiftUI

/// The new keywords with tick boxes, and below them the ones the app has already.
/// With the keyboard, the arrow keys select rows and Space ticks the selected ones.
struct KeywordResearchCopyKeywordList: View {
    let model: KeywordResearchProjectCopyModel
    let appName: String

    @State private var selectedRows = Set<KeywordResearchProjectCopyItem.ID>()
    /// Rows are narrower than the list when macOS always shows scroll bars.
    @State private var rowWidth: CGFloat?
    @FocusState private var isFocused: Bool

    private var showsPopularity: Bool {
        model.preview?.items.contains { $0.popularity != nil } ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .frame(width: rowWidth)
                // Without the 0, the header would widen the list, and the wider rows the header, without end.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .frame(height: 28)
            Divider()
            List(selection: $selectedRows) {
                ForEach(model.newKeywords) { item in
                    Toggle(isOn: Binding {
                        model.isTicked(item)
                    } set: { isTicked in
                        model.setTicked(isTicked, for: [item])
                    }) {
                        CopyKeywordRow(item: item, showsPopularity: showsPopularity)
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                }
                if !model.existingKeywords.isEmpty {
                    Text("Already in \(appName)")
                        .fontWeight(.medium)
                        .padding(.top, 12)
                        .accessibilityAddTraits(.isHeader)
                        .listRowSeparator(.hidden, edges: .top)
                        .selectionDisabled()
                    ForEach(model.existingKeywords) { item in
                        HStack(alignment: .firstTextBaseline, spacing: CopyKeywordRow.tickBoxSpacing) {
                            // Takes the place of a tick box. Its width depends on the version of macOS.
                            Toggle("", isOn: .constant(false)).labelsHidden().hidden()
                            CopyKeywordRow(item: item, showsPopularity: showsPopularity)
                        }
                        .accessibilityElement(children: .combine)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                    }
                    .selectionDisabled()
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .accessibilityLabel("Keywords")
            .focused($isFocused)
            .onKeyPress(.space, action: tickSelectedRows)
            .onAppear { isFocused = true }
        }
        .inputBox()
    }

    private var header: some View {
        HStack(spacing: CopyKeywordRow.tickBoxSpacing) {
            // Both are on when all have a tick, one when some have: the box then shows a line.
            Toggle(sources: [
                tickAll(when: model.tickedCount > 0),
                tickAll(when: model.tickedCount == model.newKeywords.count),
            ], isOn: \.self) {
                Text("All Keywords")
            }
            .labelsHidden()
            .help("Select All Keywords or None")

            HStack(spacing: CopyKeywordRow.spacing) {
                Text("Keyword")
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsPopularity {
                    Text("Popularity")
                        .frame(width: CopyKeywordRow.popularityWidth, alignment: .leading)
                }
                Text("Country")
                    .frame(width: CopyKeywordRow.countryWidth, alignment: .leading)
                Text("Device")
                    .frame(width: CopyKeywordRow.deviceWidth, alignment: .leading)
            }
            .captionText()
            .accessibilityHidden(true)
        }
    }

    private func tickAll(when isOn: Bool) -> Binding<Bool> {
        Binding { isOn } set: { model.setTicked($0, for: model.newKeywords) }
    }

    private func tickSelectedRows() -> KeyPress.Result {
        let items = model.newKeywords.filter { selectedRows.contains($0.id) }
        guard !items.isEmpty else { return .ignored }
        model.setTicked(!items.allSatisfy(model.isTicked), for: items)
        return .handled
    }
}

private struct CopyKeywordRow: View {
    static let tickBoxSpacing: CGFloat = 5
    static let spacing: CGFloat = 12
    static let popularityWidth: CGFloat = 84
    static let countryWidth: CGFloat = 176
    static let deviceWidth: CGFloat = 52

    let item: KeywordResearchProjectCopyItem
    let showsPopularity: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.keyword.term)
                    .lineLimit(2)
                    .help(item.keyword.term)
                if !item.keyword.notes.isEmpty {
                    Text(item.keyword.notes)
                        .captionText()
                        .lineLimit(1)
                        .help(item.keyword.notes)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showsPopularity {
                PopularityBar(value: item.popularity)
                    .frame(width: Self.popularityWidth, alignment: .leading)
            }
            // A few countries have a longer name.
            ViewThatFits(in: .horizontal) {
                CountryLabel(code: item.keyword.storefront)
                CountryLabel(code: item.keyword.storefront, isCompact: true)
            }
            .frame(width: Self.countryWidth, alignment: .leading)
            Text(item.keyword.platform.displayName)
                .frame(width: Self.deviceWidth, alignment: .leading)
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
    }
}
