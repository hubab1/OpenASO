import SwiftUI

/// Keywords to pick for an app, below the box where people type them.
struct KeywordSuggestionsView: View {
    static let height: CGFloat = 156

    @Environment(AppServices.self) private var services
    @State private var model = KeywordSuggestionsModel()

    let app: AppDetailRefreshAppSnapshot
    /// The ticked countries. The suggestions are for the first one.
    let countries: [String]
    let platform: AppPlatform
    /// Whether the person has the keyword already, for example in the box.
    let isListed: (KeywordSuggestion, KeywordMarket) -> Bool
    let add: (String) -> Void

    private struct Choice: Equatable {
        let countries: [String]
        let platform: AppPlatform
    }

    private struct Source: Equatable {
        let market: KeywordMarket?
        let isAppleConnected: Bool
    }

    var body: some View {
        let appName = DisplayText.shortAppName(app.name)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Suggestions for \(appName)")
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(app.name)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if let country = model.market?.country {
                    CountryLabel(code: country, isCompact: true)
                        .captionText()
                }
            }

            KeywordSuggestionList(
                suggestions: model.suggestions(without: isListed), isLooking: model.isLooking,
                country: model.market?.country, add: add
            )
            .frame(maxHeight: .infinity, alignment: .topLeading)

            if !services.hasAppleAdsPopularityConnection {
                ConnectAppleAdsLink()
            }
        }
        .frame(height: Self.height)
        .onChange(of: Choice(countries: countries, platform: platform), initial: true) {
            model.choose(from: countries, appStoreID: app.appStoreID, platform: platform)
        }
        .onChange(of: services.keywordWorkspaces.workspace(for: app.appStoreID).rows, initial: true) { _, rows in
            model.update(rows: rows)
        }
        .task(id: Source(
            market: model.market, isAppleConnected: services.appleAdsCredentialStore.hasCompleteAPICredentials
        )) {
            await model.load(stored: loadStored, askApple: askApple)
        }
        .onDisappear { model.stop() }
    }

    private var loadStored: KeywordSuggestionsModel.Load {
        { [service = services.keywordSuggestionService, modelStore = services.backgroundModelStore] market in
            guard let modelStore else { return [] }
            return try await service.storedSuggestions(for: market, using: modelStore)
        }
    }

    private var askApple: KeywordSuggestionsModel.Load? {
        guard services.appleAdsCredentialStore.hasCompleteAPICredentials else { return nil }
        let suggester = AppleAdsKeywordSuggester(
            api: services.appleAdsPlatformAPI,
            credentials: services.appleAdsCredentialStore.apiCredentials,
            metricsService: services.keywordMetricsService
        )
        return { try await suggester.suggestions(forApp: $0.appStoreID, country: $0.country) }
    }
}

private struct KeywordSuggestionList: View {
    let suggestions: [KeywordSuggestion]
    let isLooking: Bool
    let country: String?
    let add: (String) -> Void

    var body: some View {
        if let country {
            ScrollView {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(suggestions) { suggestion in
                        KeywordSuggestionButton(suggestion: suggestion) { add(suggestion.keyword) }
                    }
                    if isLooking {
                        Text("Looking for suggestions…")
                            .captionText()
                            .padding(.vertical, 4)
                    } else if suggestions.isEmpty {
                        Text("No more suggestions for \(CountryNames.inSentence(country)).")
                            .captionText()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityLabel("Suggestions")
        } else {
            Text("Choose a country to see suggestions.")
                .captionText()
        }
    }
}

private struct KeywordSuggestionButton: View {
    let suggestion: KeywordSuggestion
    let add: () -> Void

    var body: some View {
        Button(action: add) {
            HStack(spacing: 4) {
                Image(systemName: "plus")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                Text(suggestion.keyword)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !figures.isEmpty {
                    Text(figures)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(helpText)
        .accessibilityLabel(accessibilityText)
    }

    /// "ranks #12 · 79"
    private var figures: String {
        [suggestion.rank.map { "ranks #\($0.formatted())" }, suggestion.popularity?.formatted()]
            .compactMap { $0 }
            .joined(separator: " · ")
    }

    private var helpText: String {
        var lines = [suggestion.keyword]
        if let popularity = suggestion.popularity { lines.append("Popularity \(popularity) of 100") }
        if let rank = suggestion.rank { lines.append("Rank \(rank.formatted()) in the last check") }
        return lines.joined(separator: "\n")
    }

    private var accessibilityText: String {
        var parts = ["Add “\(suggestion.keyword)”"]
        if let rank = suggestion.rank { parts.append("ranks number \(rank.formatted())") }
        if let popularity = suggestion.popularity { parts.append("popularity \(popularity)") }
        return parts.joined(separator: ", ")
    }
}

private struct ConnectAppleAdsLink: View {
    @Environment(AppServices.self) private var services
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Connect Apple Ads to see popularity") {
            services.settingsStore.requestSettingsFocus(.appleAds)
            openSettings()
        }
        .buttonStyle(.link)
        .controlSize(.small)
    }
}
