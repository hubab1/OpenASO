import SwiftUI

/// Covers the table when it has nothing to show, and says why.
struct AllAppsEmptyState: View {
    @Environment(MainNavigation.self) private var navigation

    let model: AllAppsModel
    let checkedAt: Date?
    let tryAgain: () -> Void

    var body: some View {
        Group {
            if let content = model.content {
                if content.keywordCount == 0 {
                    noKeywords
                } else if content.comparedCount == 0 {
                    nothingToCompare
                } else if content.rows.isEmpty {
                    nothingMoved
                } else {
                    noMatches
                }
            } else if let error = model.loadError {
                ContentUnavailableView {
                    Label(error.message, systemImage: "exclamationmark.triangle")
                } description: {
                    if let details = error.details { Text(details) }
                } actions: {
                    Button("Try Again", action: tryAgain)
                }
            } else {
                DelayedProgressView(title: "Loading keywords…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    private var noKeywords: some View {
        ContentUnavailableView {
            Label("No Keywords Yet", systemImage: "text.magnifyingglass")
        } description: {
            Text("Add words people type to find your apps. This page then shows which ranks moved in any of them.")
        } actions: {
            if let app = navigation.selectedApp {
                Button("Add Keywords to \(DisplayText.shortAppName(app.name))…") {
                    navigation.addKeywords([], in: nil, to: app)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }

    @ViewBuilder
    private var nothingToCompare: some View {
        if model.contentPeriod == nil {
            ContentUnavailableView {
                Label("Nothing to Compare Yet", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("This page shows what moved as soon as your keywords were checked twice.")
            } actions: {
                AllAppsRefreshButton()
            }
        } else {
            ContentUnavailableView {
                Label("Nothing to Compare", systemImage: "clock.arrow.circlepath")
            } description: {
                Text("No keyword was checked twice in this period.")
            } actions: {
                Button("Show Changes Since Last Check") { model.options.period = nil }
            }
        }
    }

    private var nothingMoved: some View {
        ContentUnavailableView {
            Label(nothingMovedTitle, systemImage: "equal.circle")
        } description: {
            if let checkedAt { CheckedMomentText(date: checkedAt) }
        } actions: {
            if model.contentPeriod == nil {
                Button("Show Last 7 Days") { model.options.period = .last7Days }
            }
        }
    }

    private var nothingMovedTitle: String {
        switch model.contentPeriod {
        case nil: "No keyword moved since the last check."
        case .allTime: "No keyword moved since the first check."
        case let period?: "No keyword moved in the \(period.title.lowercased())."
        }
    }

    private var noMatches: some View {
        ContentUnavailableView {
            Label("No Matching Keywords", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("Your search or filters hide all \(DisplayText.count(model.content?.rows.count ?? 0, "keyword")) that moved.")
        } actions: {
            Button("Clear Search and Filters") { model.options.clearFilters() }
        }
    }
}
