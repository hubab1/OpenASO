import SwiftUI

/// Takes the place of the list while there are no apps to show, and says why.
struct KeywordRankingEmptyState: View {
    let model: KeywordRankingSheetModel

    var body: some View {
        if let check = model.checks.shown {
            NoApps(model: model, check: check)
        } else if model.checks.isChecking {
            VStack(spacing: 14) {
                ProgressView()
                Text("Checking “\(model.keyword.term)” in \(model.countryInSentence)")
                Button("Stop", action: model.checks.stopChecking)
            }
        } else if let error = model.checks.error {
            ContentUnavailableView {
                Label("This Keyword Could Not Be Checked", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                Button("Try Again", action: model.checkAgain)
            }
        } else if model.checks.checks == nil {
            DelayedProgressView(title: "Loading")
        } else {
            ContentUnavailableView {
                Label("Not Checked Yet", systemImage: "list.number")
            } description: {
                Text("Check “\(model.keyword.term)” to see which apps rank for it in \(model.countryInSentence).")
            } actions: {
                Button("Check Now", action: model.checkAgain)
            }
        }
    }
}

/// Covers the apps of the check that was open before, when those of another one take long to read.
struct KeywordRankingLoadingCover: View {
    @State private var isVisible = false

    var body: some View {
        ProgressView("Loading apps")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.85))
            .opacity(isVisible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(300))
                isVisible = !Task.isCancelled
            }
    }
}

/// For a check whose list has no apps.
private struct NoApps: View {
    let model: KeywordRankingSheetModel
    let check: KeywordRankingCrawlSummary

    var body: some View {
        if let error = model.list.error {
            ContentUnavailableView {
                Label("The Apps Could Not Be Loaded", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error.message)
            } actions: {
                Button("Try Again", action: model.loadListAgain)
            }
        } else if model.list.isLoading || model.list.snapshot?.crawlKey != check.id {
            DelayedProgressView(title: "Loading apps")
        } else {
            ContentUnavailableView {
                Label(title, systemImage: "list.number")
            } description: {
                Text(explanation)
            } actions: {
                Button("Check Again", action: model.checkAgain)
                    .disabled(model.checks.isChecking)
            }
        }
    }

    private var title: String {
        check.resultCount == 0 ? "No Ranking Apps" : "Apps Not Saved"
    }

    private var explanation: String {
        let keyword = "“\(model.keyword.term)”"
        guard check.resultCount > 0 else {
            return "The App Store found no \(model.keyword.platform.displayName) apps for \(keyword)"
                + " in \(model.countryInSentence)."
        }
        return "This check found \(DisplayText.count(check.resultCount, "app")) for \(keyword),"
            + " but only their number was saved."
    }
}
