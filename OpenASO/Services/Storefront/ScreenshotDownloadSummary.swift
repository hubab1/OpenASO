import Foundation

/// What a download of screenshots has saved, and what is missing.
struct ScreenshotDownloadSummary: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case complete
        /// None of the apps has screenshots.
        case nothingToSave
        case incomplete
        case failed
        case stopped
    }

    var savedCount = 0
    /// Pictures that the App Store did not send.
    var failedCount = 0
    /// Apps without screenshots in the App Store.
    var appsWithoutScreenshots: [String] = []
    /// Apps whose App Store page could not be loaded.
    var failedApps: [String] = []
    /// Why something is missing.
    var error: ErrorText?
    var wasStopped = false
    /// Nil when nothing was saved.
    var folder: URL?

    var outcome: Outcome {
        if wasStopped { return .stopped }
        if error == nil, failedCount == 0, failedApps.isEmpty { return savedCount > 0 ? .complete : .nothingToSave }
        return savedCount > 0 ? .incomplete : .failed
    }

    /// Whether something is missing that another try may load.
    var isIncomplete: Bool { outcome == .incomplete || outcome == .failed }

    var message: String {
        sentences.count == 1 && !wasStopped
            ? String(sentences[0].dropLast()) : sentences.joined(separator: " ")
    }

    /// The parts of `message` as full sentences.
    var sentences: [String] {
        let saved = savedCount > 0 ? "\(DisplayText.count(savedCount, "screenshot")) saved." : "No screenshots saved."
        if wasStopped { return ["Stopped. \(saved)"] }

        var sentences = [saved]
        if failedCount > 0 {
            sentences.append("\(failedCount.formatted()) could not be loaded.")
        }
        if !failedApps.isEmpty {
            let pages = failedApps.count == 1 ? "page" : "pages"
            sentences.append("The App Store \(pages) of \(failedApps.englishList) could not be loaded.")
        }
        if let error {
            sentences.append(error.message.hasSuffix(".") ? error.message : "\(error.message).")
        }
        if !appsWithoutScreenshots.isEmpty {
            let has = appsWithoutScreenshots.count == 1 ? "has" : "have"
            sentences.append("\(appsWithoutScreenshots.englishList) \(has) no screenshots in this country.")
        }
        return sentences
    }
}
