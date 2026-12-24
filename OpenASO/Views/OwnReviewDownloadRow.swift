import SwiftUI

/// Shows how far the download of the own reviews is, and how it ended.
struct OwnReviewDownloadRow: View {
    let download: OwnReviewDownload

    var body: some View {
        switch download.state {
        case .idle:
            EmptyView()
        case .findingApps, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(download.state.progressText).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
        case .finished(let appNames):
            MessageRow(.done, OwnReviewDownload.State.finishedText(appNames: appNames), close: download.close)
        case .noOwnApps:
            MessageRow(
                .info, "None of the apps in your sidebar belong to this App Store Connect account. "
                    + "Add your app to answer its reviews.",
                action: .init("Check Again", perform: download.start), close: download.close
            )
        case .failed(let error):
            MessageRow(error: error, action: .tryAgain(download.start), close: download.close)
        }
    }
}

extension OwnReviewDownload.State {
    /// Empty when nothing is running.
    var progressText: String {
        switch self {
        case .findingApps: "Looking for your apps in App Store Connect…"
        case .loading(_, count: 1): "Loading your reviews…"
        case .loading(let number, let count): "Loading your reviews: \(number.formatted()) of \(DisplayText.count(count, "app"))"
        case .idle, .finished, .noOwnApps, .failed: ""
        }
    }

    static func finishedText(appNames: [String]) -> String {
        if appNames.count == 1, let name = appNames.first {
            return "The reviews of \(name) are loaded. You can answer them on its Ratings page."
        }
        return "The reviews of \(DisplayText.count(appNames.count, "app")) are loaded. You can answer them on the Ratings page of each app."
    }
}
