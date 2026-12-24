import SwiftUI

struct KeywordResearchTickCell: View {
    let term: String
    let isTicked: Bool
    let toggle: () -> Void

    var body: some View {
        Toggle("Select \(term)", isOn: Binding { isTicked } set: { _ in toggle() })
            .toggleStyle(.checkbox)
            .labelsHidden()
    }
}

struct KeywordResearchKeywordCell: View {
    let keyword: KeywordResearchKeywordSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(keyword.term)
            if !keyword.notes.isEmpty {
                Text(keyword.notes)
                    .captionText()
            }
        }
        .lineLimit(1)
        .help(keyword.notes.isEmpty ? keyword.term : "\(keyword.term)\n\(keyword.notes)")
    }
}

struct KeywordResearchCountryCell: View {
    let keyword: KeywordResearchKeywordSnapshot
    /// Shows the codes of all countries, because most names do not fit.
    let isNarrow: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isNarrow {
                CountryLabel(code: keyword.storefront, isCompact: true)
            } else {
                // A smaller window can leave the column narrow while the others keep their width.
                ViewThatFits(in: .horizontal) {
                    CountryLabel(code: keyword.storefront)
                    CountryLabel(code: keyword.storefront, isCompact: true)
                }
            }
            Text(keyword.platform.displayName)
                .captionText()
        }
        .help("\(StorefrontCatalog.country(keyword.storefront).name), \(keyword.platform.displayName)")
    }
}

struct KeywordResearchPopularityCell: View {
    let row: KeywordResearchKeywordRow
    /// Why Apple Ads can't be asked at the moment.
    let connectionProblem: String?

    var body: some View {
        if let popularity = row.results.popularity {
            PopularityBar(value: popularity, source: source)
        } else if row.isLoadingPopularity {
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Loading popularity")
        } else {
            PopularityBar(value: nil)
                .help(connectionProblem ?? row.popularityNote ?? "No popularity yet")
        }
    }

    private var source: String {
        guard let date = row.results.popularityUpdatedAt else { return "Apple Ads" }
        return "Apple Ads, \(DisplayText.age(of: date))"
    }
}

struct KeywordResearchTopAppsCell: View {
    let row: KeywordResearchKeywordRow
    let showRankingApps: () -> Void

    var body: some View {
        if !row.results.topApps.isEmpty {
            Button(action: showRankingApps) {
                HStack(spacing: 6) {
                    ForEach(row.results.topApps) { app in
                        AppIconView(
                            appStoreID: app.appStoreID,
                            storefrontCode: row.keyword.storefront,
                            preferredIconURLString: app.iconURLString,
                            size: 24,
                            cornerRadius: 5.5
                        )
                        .help(app.name)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Show ranking apps")
            .accessibilityValue(row.results.topApps.map(\.name).joined(separator: ", "))
        } else if row.results.checkedAt != nil {
            Text("No apps found")
                .foregroundStyle(.secondary)
        } else {
            Text(DisplayText.missing)
                .foregroundStyle(.secondary)
                .accessibilityLabel("No apps yet")
        }
    }
}

struct KeywordResearchCheckedCell: View {
    let row: KeywordResearchKeywordRow
    let checkAgain: () -> Void

    var body: some View {
        switch row.checkState {
        case nil:
            CheckedAgeText(date: row.results.checkedAt, prefix: nil)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .waiting:
            lines { Text("Waiting…").foregroundStyle(.secondary) }
        case .checking:
            lines {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).accessibilityHidden(true)
                    Text("Checking…").foregroundStyle(.secondary)
                }
            }
        case .failed(let reason):
            lines {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.negative)
                        .accessibilityLabel("Failed")
                    Button("Try Again", action: checkAgain)
                        .buttonStyle(.link)
                }
                .help(reason)
            }
        }
    }

    /// The state with the age of the last saved check below it.
    private func lines(@ViewBuilder state: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            state()
            if row.results.checkedAt != nil {
                CheckedAgeText(date: row.results.checkedAt, prefix: nil)
                    .captionText()
            }
        }
        .lineLimit(1)
    }
}
