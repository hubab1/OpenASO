import SwiftUI

/// What the last refresh could not do, or that the page could not be read again.
struct AllAppsProblemRow: View {
    @Environment(AppServices.self) private var services
    @Environment(MainNavigation.self) private var navigation
    @Environment(AppDetailRefreshModel.self) private var refresh

    /// Set while older content stays on screen.
    let loadError: ErrorText?
    let load: () -> Void

    var body: some View {
        Group {
            if let loadError {
                MessageRow(error: loadError, action: .tryAgain(load))
            } else if !navigation.showsSidebar, !refresh.isRefreshing, let card = problemCard {
                // The card in the sidebar says the same while the sidebar is open.
                MessageRow(error: Self.message(for: card), action: .tryAgain {
                    refresh.tryAgain(card.appStoreIDs, services: services)
                }, close: {
                    card.appStoreIDs.forEach(refresh.closeProblem)
                })
                .environment(\.announcesFailures, false)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var problemCard: RefreshProblemCard? {
        RefreshProblemCard(
            // A deleted app has nothing to refresh any more.
            problems: refresh.problems.filter { services.keywordWorkspaces.keywordCounts[$0.key] != nil },
            lastRun: refresh.problemStore.lastRun
        )
    }

    /// The words of the card in one line: "10 apps updated, 2 failed. Otter and Fireflies: Apple is limiting requests."
    static func message(for card: RefreshProblemCard) -> ErrorText {
        let title = card.text.map { "\(card.title): \($0.prefix(1).lowercased())\($0.dropFirst())" } ?? card.title
        return ErrorText(([title] + card.reasons).joinedSentences, details: card.details)
    }
}
