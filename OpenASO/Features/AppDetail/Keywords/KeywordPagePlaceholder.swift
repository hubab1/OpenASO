import SwiftUI

/// Covers the table when it has nothing to show, and says why.
struct KeywordPagePlaceholder: View {
    @Environment(AppDetailOptions.self) private var options

    let content: KeywordPageContent
    let app: AppDetailRefreshAppSnapshot
    let country: StorefrontFilter
    let keywordCount: Int
    let readAgain: () -> Void

    var body: some View {
        Group {
            switch content {
            case .loading:
                DelayedProgressView(title: "Loading keywords…")
            case .unreadable(let error):
                ContentUnavailableView {
                    Label(error.message, systemImage: "exclamationmark.triangle")
                } description: {
                    if let details = error.details { Text(details) }
                } actions: {
                    Button("Try Again", action: readAgain)
                }
            case .noKeywords:
                FirstStepsView(app: app) { options.isAddingKeywords = true }
            case .noneInCountry(let otherCount):
                ContentUnavailableView {
                    Label("No Keywords in \(CountryNames.inSentence(country.id))", systemImage: "globe")
                } description: {
                    Text(KeywordPageContent.noneInCountryText(
                        appName: app.name, country: CountryNames.inSentence(country.id), otherCount: otherCount
                    ))
                } actions: {
                    Button("Show All Countries") { options.storefrontCode = nil }
                }
            case .noMatches:
                ContentUnavailableView {
                    Label("No Matching Keywords", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Your search or filters hide all \(DisplayText.count(keywordCount, "keyword")).")
                } actions: {
                    Button("Clear Search and Filters") { options.clearKeywordFilters() }
                }
            case .table:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
