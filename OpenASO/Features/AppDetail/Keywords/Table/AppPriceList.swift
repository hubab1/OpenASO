import AppKit
import SwiftUI

/// The columns of the prices. Rank, icon and name stand where the table of the ranking has them, so that they don't jump
/// when people go from one to the other. The countries share what the names leave free. All of them always fit, so the
/// list only scrolls up and down.
struct PriceColumns: Equatable {
    static let margin: CGFloat = 20
    /// Distances from the margin.
    static let rankEnd: CGFloat = 89
    static let iconStart: CGFloat = 106
    static let nameStart: CGFloat = 154
    static let nameWidth: CGFloat = 276

    let countryWidth: CGFloat
    /// Whether the titles are codes, because the name of one of the countries is too long.
    let hasCompactTitles: Bool

    init(width: CGFloat, countries: [String]) {
        let free = width - 2 * Self.margin - Self.nameStart - Self.nameWidth
        countryWidth = min(200, max(94, (free / CGFloat(max(countries.count, 1))).rounded(.down)))
        let font = NSFont.preferredFont(forTextStyle: .subheadline)
        let widestTitle = countries.map { code in
            let country = StorefrontCatalog.country(code)
            return NSAttributedString(string: country.flagEmoji + country.name, attributes: [.font: font]).size().width
        }.max() ?? 0
        // Leaves room for the space between flag and name, and for the sign in front of the title.
        hasCompactTitles = widestTitle + 30 > countryWidth
    }
}

/// One row for each app, with its prices next to each other and its purchases below.
struct AppPriceList: View {
    let apps: [KeywordPricingComparisonApp]
    let countries: [String]
    let thisAppID: Int64?
    let trackedIDs: Set<Int64>
    let model: AppPricesModel

    /// The row that the keys act on: the one they reached or the one that was clicked last.
    @State private var currentID: Int64?
    /// Only people who use the keyboard need to see which row that is.
    @State private var showsCurrentRow = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let columns = PriceColumns(width: geometry.size.width, countries: countries)

            VStack(spacing: 0) {
                PriceColumnTitles(countries: countries, columns: columns, model: model)
                Divider()
                ScrollViewReader { scrollView in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(apps) { app in
                                row(for: app, columns: columns)
                                Divider()
                            }
                        }
                        .accessibilityLabel("Prices")
                        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: model.openIDs)
                        // As wide as the titles, so that the prices keep their place when a scroll bar takes room.
                        // It then stands in the margin.
                        .frame(width: geometry.size.width)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: currentID) {
                        if showsCurrentRow, let currentID { scrollView.scrollTo(currentID) }
                    }
                }
            }
        }
        .background(Color(nsColor: .textBackgroundColor))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(.downArrow) { move(by: 1) }
        .onKeyPress(.upArrow) { move(by: -1) }
        .onKeyPress(.rightArrow) { act(model.open) }
        .onKeyPress(.leftArrow) { act(model.close) }
        .onKeyPress(keys: [.space, .return]) { _ in act(model.toggle) }
        .onChange(of: isFocused) {
            // A click or an opening sheet gives the list the focus, too.
            let event = NSApp.currentEvent?.type
            showsCurrentRow = isFocused && (event == .keyDown || event == .keyUp)
            if showsCurrentRow, currentApp == nil { currentID = apps.first?.id }
        }
    }

    private func row(for app: KeywordPricingComparisonApp, columns: PriceColumns) -> some View {
        AppPriceRow(
            app: app,
            tag: app.id == thisAppID ? .thisApp : trackedIDs.contains(app.id) ? .tracked : nil,
            prices: countries.map { AppPriceRow.CountryPrice(country: $0, price: model.price(of: app.id, in: $0)) },
            countryWidth: columns.countryWidth,
            isOpen: model.openIDs.contains(app.id),
            isHighlighted: showsCurrentRow && currentID == app.id,
            model: model,
            toggle: {
                model.toggle(app.id)
                currentID = app.id
                showsCurrentRow = false
                isFocused = true
            }
        )
        .id(app.id)
    }

    private var currentApp: KeywordPricingComparisonApp? {
        apps.first { $0.id == currentID }
    }

    private func move(by offset: Int) -> KeyPress.Result {
        guard !apps.isEmpty else { return .ignored }
        let index = apps.firstIndex { $0.id == currentID }.map { $0 + offset } ?? 0
        showsCurrentRow = true
        currentID = apps[min(max(index, 0), apps.count - 1)].id
        return .handled
    }

    private func act(_ action: (Int64) -> Void) -> KeyPress.Result {
        guard let currentApp else { return .ignored }
        showsCurrentRow = true
        action(currentApp.id)
        return .handled
    }
}

/// VoiceOver skips the titles, because each row names the countries of its prices.
private struct PriceColumnTitles: View {
    let countries: [String]
    let columns: PriceColumns
    let model: AppPricesModel

    var body: some View {
        HStack(spacing: 0) {
            Text("Rank")
                .frame(width: PriceColumns.rankEnd, alignment: .trailing)
                .accessibilityHidden(true)
            Text("App")
                .padding(.leading, PriceColumns.iconStart - PriceColumns.rankEnd)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
            ForEach(countries, id: \.self) { code in
                CountryLabel(code: code, isCompact: columns.hasCompactTitles)
                    .fixedSize()
                    .accessibilityHidden(true)
                    .overlay(alignment: .leading) {
                        status(of: code)
                            .offset(x: -24)
                    }
                    .frame(width: columns.countryWidth, alignment: .trailing)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, PriceColumns.margin)
        .frame(height: 27)
    }

    /// Stands in front of the country, so that the title keeps its place.
    private func status(of code: String) -> some View {
        ZStack {
            switch model.missingPrice(in: code) {
            case .loading:
                DelayedProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Loading prices")
            // Until it is closed, the message above the list has the button.
            case .failed where model.problem == nil:
                let title = "Load Prices in \(CountryNames.inSentence(code)) Again"
                Button(title, systemImage: "arrow.clockwise") { model.tryAgain(in: code) }
                    .labelStyle(.iconOnly)
                    .iconHitArea()
                    .buttonStyle(.plain)
                    .foregroundStyle(.caption)
                    .help(title)
            case .failed, .loaded, nil:
                EmptyView()
            }
        }
        .frame(width: 24)
    }
}
