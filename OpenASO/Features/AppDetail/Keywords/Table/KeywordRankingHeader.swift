import SwiftUI

enum KeywordRankingViewMode: String, CaseIterable, Identifiable {
    case table = "Table"
    case screenshots = "Screenshots"
    case prices = "Prices"

    var id: Self { self }
}

/// The top of the sheet: the keyword and its check, the rank of the open app, the search and the switch of the views.
struct KeywordRankingHeader: View {
    /// Narrower sheets get a second line.
    private static let oneLineWidth: CGFloat = 1_260

    let model: KeywordRankingSheetModel
    /// The name of the open app, for the case that it is not in the list.
    let ownAppName: String?
    @Binding var mode: KeywordRankingViewMode
    let width: CGFloat
    let isSearchFocused: FocusState<Bool>.Binding

    var body: some View {
        let isOneLine = width >= Self.oneLineWidth
        // The search field is the same view in both layouts, so it keeps the keyboard while the sheet changes its size.
        let layout = isOneLine
            ? AnyLayout(HStackLayout(spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        layout {
            HStack(spacing: 20) {
                title
                if let check = model.checks.shown {
                    Divider().frame(height: 44)
                    KeywordRankingResult(
                        text: KeywordRankingRankText(check: check, isTracked: model.isTracked), model: model,
                        ownAppName: ownAppName
                    )
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                modePicker
                if !isOneLine { Spacer(minLength: 0) }
                if mode != .prices, !model.apps.apps.isEmpty {
                    KeywordRankingSearch(apps: model.apps, isFocused: isSearchFocused)
                }
            }
        }
    }

    private var title: some View {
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

    private var modePicker: some View {
        Picker("View", selection: $mode) {
            ForEach(KeywordRankingViewMode.allCases) { mode in
                Text(mode.rawValue).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

private struct KeywordRankingSearch: View {
    @Bindable var apps: KeywordRankingAppsModel
    let isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 12) {
            if !apps.searchText.isEmpty {
                Text("\(apps.rows.count.formatted()) of \(DisplayText.count(apps.apps.count, "app"))")
                    .captionText()
                    .fixedSize()
            }
            SearchField("Search apps", text: $apps.searchText, isFocused: isFocused)
                .frame(width: 200)
                .background {
                    Button("Find") { isFocused.wrappedValue = true }
                        .keyboardShortcut("f")
                        .hidden()
                }
        }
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
        .accessibilityLabel([shownName, "\(text.main) \(text.addition)"].compactMap { $0 }.joined(separator: ", "))
    }

    /// Nil when only the number of apps is shown.
    private var shownAppID: Int64? {
        if case .apps = text { nil } else { model.apps.ownAppStoreID }
    }

    private var shownName: String? {
        shownAppID == nil ? nil : model.apps.ownApp?.appName ?? ownAppName
    }
}
