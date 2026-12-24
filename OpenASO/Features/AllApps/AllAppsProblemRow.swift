import SwiftUI

/// What the last refresh could not do, or that the page could not be read again.
struct AllAppsProblemRow: View {
    @Environment(AppServices.self) private var services
    @Environment(AppDetailRefreshModel.self) private var refresh

    /// Set while older content stays on screen.
    let loadError: ErrorText?
    let load: () -> Void

    private var failedApps: [(appStoreID: Int64, reason: ErrorText)] {
        refresh.problems
            // A deleted app has nothing to refresh any more.
            .filter { services.keywordWorkspaces.keywordCounts[$0.key] != nil }
            .compactMap { appStoreID, problem in problem.reason(on: .keywords).map { (appStoreID, $0) } }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        Group {
            if let loadError {
                MessageRow(error: loadError, action: .tryAgain(load))
            } else if !refresh.isRefreshing, let error = Self.message(for: failedApps.map(\.reason)) {
                MessageRow(error: error, action: .tryAgain {
                    refresh.tryAgain(failedApps.map(\.appStoreID), services: services)
                }, close: {
                    failedApps.forEach { refresh.closeProblem(ofApp: $0.appStoreID, on: .keywords) }
                })
                // The card in the sidebar does that.
                .environment(\.announcesFailures, false)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    /// "3 apps could not be refreshed. The App Store could not be reached."
    static func message(for reasons: [ErrorText]) -> ErrorText? {
        guard let reason = reasons.first else { return nil }
        let apps = DisplayText.count(reasons.count, "app")
        return ErrorText("\(apps) could not be refreshed. \(reason.message)", details: reason.details)
    }
}
