import SwiftUI

/// Everything besides search, country and period that limits the list of keywords.
struct KeywordFilterPopover: View {
    @Binding var state: KeywordWorkspaceState
    let matchCount: Int
    let keywordCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) {
                row("Device") {
                    Picker("Device", selection: $state.selectedPlatformFilter) {
                        ForEach(PlatformFilter.allCases) { filter in
                            Label(filter.title, systemImage: filter.systemImage).tag(filter)
                        }
                    }
                    .labelsHidden()
                }
                row("Show") {
                    KeywordShowPicker(show: $state.show, period: state.period)
                }
                row("Popularity") {
                    NumberRangeFields(title: "Popularity", range: $state.popularity, bounds: 1...100)
                }
                row("Rank") {
                    VStack(alignment: .leading, spacing: 8) {
                        NumberRangeFields(title: "Rank", range: $state.rank.numbers, bounds: RankFilter.bounds)
                        RankGroupButtons(rank: $state.rank)
                    }
                }
            }

            Divider()

            HStack {
                Text("\(matchCount.formatted()) of \(DisplayText.count(keywordCount, "keyword"))")
                    .monospacedDigit()
                    .captionText()
                Spacer()
                Button("Reset") { state.resetFilters() }
                    .disabled(!state.hasActiveFilters)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        GridRow {
            Text(title)
                .gridColumnAlignment(.trailing)
                .accessibilityHidden(true)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct KeywordShowPicker: View {
    @Binding var show: KeywordWorkspaceState.Show
    let period: Period

    var body: some View {
        Picker("Show", selection: $show) {
            Text("All Keywords").tag(KeywordWorkspaceState.Show.all)
            Divider()
            changes(since: .period)
            Divider()
            changes(since: .lastCheck)
            Divider()
            Text("Not Ranked").tag(KeywordWorkspaceState.Show.notRanked)
            Text("Not Checked Yet").tag(KeywordWorkspaceState.Show.notChecked)
            Text("Not Updated").tag(KeywordWorkspaceState.Show.failedChecks)
        }
        .labelsHidden()
    }

    private func changes(since start: KeywordChangeFilter.Start) -> some View {
        ForEach(KeywordChange.allCases, id: \.self) { change in
            let filter = KeywordChangeFilter(change: change, since: start)
            // This one is only of use after a click on its number.
            if change != .unknown || show == .change(filter) {
                Text(filter.title(in: period)).tag(KeywordWorkspaceState.Show.change(filter))
            }
        }
    }
}

/// The ranks that people look for most, in one click.
private struct RankGroupButtons: View {
    @Binding var rank: RankFilter

    var body: some View {
        HStack(spacing: 6) {
            ForEach(RankFilter.groups, id: \.self) { group in
                let filter = RankFilter.range(NumberRange(group))
                Toggle(filter.label, isOn: Binding {
                    rank.numbers.inOrder == NumberRange(group)
                } set: { isOn in
                    rank = isOn ? filter : .any
                })
                .accessibilityLabel(filter.text)
            }
        }
        .toggleStyle(.button)
        .controlSize(.small)
        .fixedSize()
    }
}

/// Two fields that limit a number. An empty one means no limit.
private struct NumberRangeFields: View {
    private enum Side {
        case from
        case to
    }

    let title: String
    @Binding var range: NumberRange
    let bounds: ClosedRange<Int>

    @FocusState private var focus: Side?

    var body: some View {
        HStack(spacing: 8) {
            Text("From").accessibilityHidden(true)
            NumberField("\(title) from", number: $range.from, in: bounds, startingAt: bounds.lowerBound)
                .focused($focus, equals: .from)
                .frame(width: 56)
            Text("To").accessibilityHidden(true)
            NumberField("\(title) to", number: $range.to, in: bounds, startingAt: bounds.upperBound)
                .focused($focus, equals: .to)
                .frame(width: 56)
        }
        .onChange(of: focus) {
            if focus == nil { putInOrder() }
        }
        .onSubmit(putInOrder)
        .onDisappear(perform: putInOrder)
    }

    /// The smaller number belongs into the first field, whatever was typed.
    private func putInOrder() {
        if range != range.inOrder { range = range.inOrder }
    }
}

#Preview("Filters") {
    @Previewable @State var state = KeywordWorkspaceState()
    KeywordFilterPopover(state: $state, matchCount: 36, keywordCount: 36)
}
