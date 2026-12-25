import SwiftUI

enum KeywordRankingViewMode: String, CaseIterable, Identifiable {
    case table = "Table"
    case screenshots = "Screenshots"
    case prices = "Prices"

    var id: Self { self }
}

/// The top of the sheet: the keyword and its check, the rank of the open app, the search and the switch of the views.
struct KeywordRankingHeader: View {
    let model: KeywordRankingSheetModel
    /// The name of the open app, for the case that it is not in the list.
    let ownAppName: String?
    @Binding var mode: KeywordRankingViewMode
    let isSearchFocused: FocusState<Bool>.Binding

    var body: some View {
        KeywordRankingHeaderLayout {
            HStack(spacing: 20) {
                KeywordRankingTitle(model: model)
                if let check = model.checks.shown {
                    Divider().frame(height: 44)
                    KeywordRankingResult(
                        text: KeywordRankingRankText(check: check, isTracked: model.isTracked), model: model,
                        ownAppName: ownAppName
                    )
                }
            }
            modePicker
            KeywordRankingSearch(apps: model.apps, isFocused: isSearchFocused)
                .shown(mode != .prices && !model.apps.apps.isEmpty)
        }
    }

    private var modePicker: some View {
        Picker("View", selection: $mode) {
            ForEach(KeywordRankingViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        // Grey, because the selected row has the accent colour already.
        .tint(Color(white: 0.45))
        .labelsHidden()
        .fixedSize()
    }
}

/// Puts the title, the search and the switch of the views on one line when they fit, or else the last two below the
/// title. The views stay the same then, so the search field keeps the keyboard while the sheet changes its size.
private struct KeywordRankingHeaderLayout: Layout {
    private static let spacing: CGFloat = 20
    private static let lineSpacing: CGFloat = 14

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let oneLineWidth = oneLineWidth(of: subviews)
        let width = proposal.width ?? oneLineWidth
        let title = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil))
        let controlHeight = controlHeight(of: subviews)
        return CGSize(
            width: width,
            height: oneLineWidth <= width
                ? max(title.height, controlHeight)
                : title.height + Self.lineSpacing + controlHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (title, picker, search) = (subviews[0], subviews[1], subviews[2])
        let pickerWidth = picker.sizeThatFits(.unspecified).width
        if oneLineWidth(of: subviews) <= bounds.width {
            title.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: .unspecified)
            picker.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: .unspecified)
            let searchEnd = bounds.maxX - pickerWidth - Self.spacing
            let searchStart = bounds.minX + title.sizeThatFits(.unspecified).width + Self.spacing
            search.place(
                at: CGPoint(x: searchEnd, y: bounds.midY), anchor: .trailing,
                proposal: ProposedViewSize(width: searchEnd - searchStart, height: nil)
            )
        } else {
            title.place(
                at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: nil)
            )
            let y = bounds.maxY - controlHeight(of: subviews) / 2
            picker.place(at: CGPoint(x: bounds.minX, y: y), anchor: .leading, proposal: .unspecified)
            search.place(
                at: CGPoint(x: bounds.maxX, y: y), anchor: .trailing,
                proposal: ProposedViewSize(width: bounds.width - pickerWidth - Self.spacing, height: nil)
            )
        }
    }

    private func controlHeight(of subviews: Subviews) -> CGFloat {
        subviews.dropFirst().map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
    }

    /// The search field may shrink, the others may not.
    private func oneLineWidth(of subviews: Subviews) -> CGFloat {
        let searchWidth = subviews[2].sizeThatFits(.zero).width
        return subviews.prefix(2).map { $0.sizeThatFits(.unspecified).width }.reduce(searchWidth, +)
            + 2 * Self.spacing
    }
}

private struct KeywordRankingTitle: View {
    let model: KeywordRankingSheetModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Apps in Ranking")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                Text(model.keyword.term)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .help(model.keyword.term)
                    .textSelection(.enabled)
                Group {
                    CountryLabel(code: model.keyword.storefrontCode)
                    Label(model.keyword.platform.displayName, systemImage: model.keyword.platform.systemImage)
                    KeywordRankingCheckControl(
                        checks: model.checks, isTracked: model.isTracked, checkAgain: model.checkAgain
                    )
                }
                .fixedSize()
            }
        }
    }
}

private struct KeywordRankingSearch: View {
    @Bindable var apps: KeywordRankingAppsModel
    let isFocused: FocusState<Bool>.Binding

    var body: some View {
        SearchField("Search apps", text: $apps.searchText, isFocused: isFocused)
            .frame(minWidth: 160, idealWidth: 200, maxWidth: 200)
            .background {
                Button("Find") { isFocused.wrappedValue = true }
                    .keyboardShortcut("f")
                    .hidden()
            }
    }
}

private extension View {
    /// Keeps the place of a view that is not needed, so that nothing next to it moves.
    func shown(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .disabled(!isShown)
            .hiddenFromVoiceOver(!isShown)
    }
}

/// The icon and the rank of the open app, or just the number of apps.
private struct KeywordRankingResult: View {
    let text: KeywordRankingRankText
    let model: KeywordRankingSheetModel
    let ownAppName: String?

    var body: some View {
        HStack(spacing: 12) {
            if let id = shownAppID {
                AppIconView(
                    appStoreID: id, storefrontCode: model.keyword.storefrontCode,
                    preferredIconURLString: model.apps.ownApp?.iconURLString, size: 48, cornerRadius: 11
                )
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(text.main).font(.title.weight(.semibold).monospacedDigit())
                    Text(text.addition).font(.title3).foregroundStyle(.secondary)
                }
                .fixedSize()
                if let name = shownName {
                    Text(name)
                        .captionText()
                        .lineLimit(1)
                        .help(name)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([shownName, text.full].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isStaticText)
        .help(sourceNote ?? "")
    }

    private var sourceNote: String? {
        text.isFromSearchService ? RankText.searchServiceNote(for: [model.keyword.platform]) : nil
    }

    /// Nil when only the number of apps is shown.
    private var shownAppID: Int64? {
        if case .apps = text { nil } else { model.apps.ownAppStoreID }
    }

    private var shownName: String? {
        shownAppID == nil ? nil : model.apps.ownApp?.appName ?? ownAppName
    }
}
