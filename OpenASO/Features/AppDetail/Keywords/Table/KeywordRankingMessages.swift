import SwiftUI

/// Tells above the list when it does not show the newest results, and why.
struct KeywordRankingCheckMessages: View {
    let model: KeywordRankingSheetModel

    var body: some View {
        if let check = model.checks.olderCheck {
            MessageRow(
                .info, KeywordRankingOlderCheckText(check: check, appCount: savedAppCount(of: check)).text,
                action: .init("Show Newest Check", perform: model.checks.showNewest)
            )
        }
        // Without any check the list says itself what went wrong.
        if let error = model.checks.error, model.checks.shown != nil {
            MessageRow(
                .failed, "This keyword could not be checked. \(error.message)", details: error.details,
                action: .tryAgain(model.checkAgain), close: model.checks.closeError
            )
        }
        if let error = model.list.error, !model.apps.apps.isEmpty {
            MessageRow(
                .failed, "The list could not be loaded again. \(error.message)", details: error.details,
                action: .tryAgain(model.loadListAgain)
            )
        }
    }

    /// Nil until the list of this check is loaded.
    private func savedAppCount(of check: KeywordRankingCrawlSummary) -> Int? {
        model.list.snapshot?.crawlKey == check.id ? model.list.snapshot?.items.count : nil
    }
}

/// What people have to know when they look at an older check.
struct KeywordRankingOlderCheckText {
    let check: KeywordRankingCrawlSummary
    /// Old versions of OpenASO did not save every app of a check.
    let appCount: Int?

    var text: String {
        let ranks = "These are the ranks of \(DisplayText.moment(check.searchedAt))."
        let values = "Ratings, prices and screenshots are the newest saved ones."
        guard let appCount, appCount > 0, appCount < check.resultCount else { return "\(ranks) \(values)" }
        return "\(ranks) Only \(appCount) of \(DisplayText.count(check.resultCount, "app")) were saved. \(values)"
    }
}

/// Tells below the list how things go that a person has started, and what came of them.
struct KeywordRankingActivityMessages: View {
    let model: KeywordRankingSheetModel
    /// "Prices" tells itself what went wrong with its prices.
    let showsPrices: Bool
    let downloads: ScreenshotDownloadProgressStore
    let showApp: (Int64) -> Void

    var body: some View {
        if let error = model.prices.error, !showsPrices {
            MessageRow(
                .failed, "The prices could not be loaded. \(error.message)", details: error.details,
                action: .tryAgain(model.loadPricesAgain)
            )
        }
        if let error = model.preview.error {
            MessageRow(error: error, close: model.preview.closeError)
        }
        trackingMessage
        refreshMessage
        ScreenshotDownloadStatusView(progressStore: downloads, placement: .sheet, listTitle: model.listTitle)
    }

    @ViewBuilder
    private var trackingMessage: some View {
        if let error = model.trackingError {
            MessageRow(
                .failed, "The app could not be added to the sidebar. \(error.message)", details: error.details,
                close: model.closeTrackingMessage
            )
        } else if let app = model.newlyTracked.first {
            MessageRow(
                .done,
                model.newlyTracked.count == 1
                    ? "\(app.name) is now in the sidebar."
                    : "\(model.newlyTracked.count) apps are now in the sidebar.",
                action: model.newlyTracked.count == 1 ? .init("Show App") { showApp(app.id) } : nil,
                close: model.closeTrackingMessage
            )
        }
    }

    @ViewBuilder
    private var refreshMessage: some View {
        let refresh = model.infoRefresh
        if let text = refresh.progressText {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).frame(width: 16)
                Text(text).lineLimit(1)
                Spacer(minLength: 0)
                Button("Stop", action: refresh.stop)
                    .controlSize(.small)
                    .help("Stop refreshing App Store info")
            }
        } else if !refresh.isRunning, let message = refresh.result.message {
            if refresh.result.failed.isEmpty {
                MessageRow(.done, message, close: refresh.closeResult)
            } else {
                MessageRow(
                    .failed, message, details: refresh.result.error?.details,
                    action: .tryAgain(refresh.tryAgain), close: refresh.closeResult
                )
            }
        }
    }
}
