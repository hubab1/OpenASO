import Foundation
import Observation

/// A download of App Store screenshots, as the sheet that started it and the sidebar show it.
struct ScreenshotDownloadProgress: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case running(ScreenshotDownloadStep)
        case finished(ScreenshotDownloadSummary)
    }

    /// Whose screenshots these are, such as "ai notetaker, United States".
    let title: String
    var phase: Phase
}

enum ScreenshotDownloadStep: Equatable, Sendable {
    case preparing
    case loadingPage(appName: String, number: Int, total: Int)
    case saving(Int, of: Int)

    var text: String {
        switch self {
        case .preparing: "Looking for the screenshots"
        case .loadingPage(let appName, let number, let total):
            "Loading the App Store page of \(appName)" + (total > 1 ? " (\(number) of \(total))" : "")
        case .saving(let count, let total): "\(count) of \(DisplayText.count(total, "screenshot")) saved"
        }
    }

    /// Nil while nobody knows how much there is to do.
    var fraction: Double? {
        if case .saving(let count, let total) = self, total > 0 { Double(count) / Double(total) } else { nil }
    }
}

/// Runs one download of screenshots at a time. It goes on when the sheet closes that started it. The result stays there
/// until a person closes it. The card in the sidebar disappears earlier when everything worked.
@MainActor
@Observable
final class ScreenshotDownloadProgressStore {
    typealias Operation = @MainActor (
        _ report: @escaping @Sendable (ScreenshotDownloadStep) async -> Void
    ) async -> ScreenshotDownloadSummary

    private(set) var activeDownload: ScreenshotDownloadProgress?
    /// Whether the sidebar shows it.
    private(set) var isCardVisible = false
    private(set) var isStopping = false

    @ObservationIgnored private var operation: Operation?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let resultTimer = ResultTimer()

    var isDownloading: Bool {
        if case .running = activeDownload?.phase { true } else { false }
    }

    func start(title: String, operation: @escaping Operation) {
        guard !isDownloading else { return }
        self.operation = operation
        resultTimer.stop()
        isCardVisible = true
        activeDownload = ScreenshotDownloadProgress(title: title, phase: .running(.preparing))
        task = Task {
            let summary = await operation { step in await self.show(step) }
            isStopping = false
            activeDownload?.phase = .finished(summary)
            if !summary.isIncomplete, summary.outcome != .nothingToSave {
                resultTimer.start { self.isCardVisible = false }
            }
        }
    }

    func stop() {
        guard isDownloading else { return }
        isStopping = true
        task?.cancel()
    }

    func tryAgain() {
        guard let activeDownload, let operation else { return }
        start(title: activeDownload.title, operation: operation)
    }

    func close() {
        guard !isDownloading else { return }
        resultTimer.stop()
        isCardVisible = false
        activeDownload = nil
        operation = nil
    }

    /// Keeps the card as long as the pointer is over it.
    func holdResult(_ isHeld: Bool) {
        resultTimer.hold(isHeld)
    }

    private func show(_ step: ScreenshotDownloadStep) {
        guard isDownloading else { return }
        activeDownload?.phase = .running(step)
    }
}
