import AppKit
import SwiftUI

/// A running download of screenshots with a way to stop it, or what it has saved with a way to the files.
struct ScreenshotDownloadStatusView: View {
    enum Placement {
        /// A narrow card.
        case sidebar
        /// One line at the bottom of a sheet.
        case sheet
    }

    let progressStore: ScreenshotDownloadProgressStore
    let placement: Placement
    /// The list that is open in the sheet. Only the download of another list has to say its name.
    var listTitle: String?

    var body: some View {
        if let download = progressStore.activeDownload {
            switch placement {
            case .sidebar:
                if progressStore.isCardVisible {
                    ScreenshotDownloadCard(download: download, store: progressStore)
                }
            case .sheet: ScreenshotDownloadLine(download: download, store: progressStore, listTitle: listTitle)
            }
        }
    }
}

private struct ScreenshotDownloadLine: View {
    let download: ScreenshotDownloadProgress
    let store: ScreenshotDownloadProgressStore
    let listTitle: String?

    var body: some View {
        switch download.phase {
        case .running(let step):
            HStack(spacing: 12) {
                ProgressView(value: step.fraction)
                    .frame(width: 140)
                    .accessibilityHidden(true)
                Text(named(step.text))
                    .monospacedDigit()
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button("Stop", action: store.stop)
                    .controlSize(.small)
                    .help("Stop saving screenshots")
            }
        case .finished(let summary):
            let actions = summary.actions(tryAgain: store.tryAgain)
            MessageRow(
                summary.outcome.messageKind, named(summary.message), details: summary.error?.details,
                action: actions.first, otherAction: actions.dropFirst().first, close: store.close
            )
        }
    }

    private func named(_ text: String) -> String {
        download.title == listTitle ? text : "\(download.title): \(text)"
    }
}

private struct ScreenshotDownloadCard: View {
    let download: ScreenshotDownloadProgress
    let store: ScreenshotDownloadProgressStore

    var body: some View {
        switch download.phase {
        case .running(let step):
            RunningActivityCard(
                title: "Saving Screenshots", fraction: step.fraction, detail: step.text, waiting: download.title,
                isStopping: store.isStopping, stop: store.stop
            )
        case .finished(let summary):
            FinishedActivityCard(
                kind: summary.outcome.cardKind, title: "Screenshots", text: download.title,
                reasons: summary.sentences, details: summary.error?.details,
                actions: summary.actions(tryAgain: store.tryAgain).map { .init(title: $0.title, perform: $0.perform) },
                close: store.close
            )
            .onHover(perform: store.holdResult)
        }
    }
}

private extension ScreenshotDownloadSummary {
    func actions(tryAgain: @escaping () -> Void) -> [MessageRow.Action] {
        let showInFinder = folder.map { folder in
            MessageRow.Action("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        }
        return [showInFinder, isIncomplete ? .tryAgain(tryAgain) : nil].compactMap { $0 }
    }
}

private extension ScreenshotDownloadSummary.Outcome {
    var cardKind: ActivityCardKind {
        switch self {
        case .complete: .done
        case .incomplete, .failed: .problem
        case .nothingToSave, .stopped: .stopped
        }
    }

    var messageKind: MessageRow.Kind {
        switch self {
        case .complete: .done
        case .incomplete: .needsYou
        case .failed: .failed
        case .nothingToSave, .stopped: .info
        }
    }
}

#Preview("Screenshot Download") {
    @Previewable @State var store = ScreenshotDownloadProgressStore()

    VStack(spacing: 24) {
        ScreenshotDownloadStatusView(progressStore: store, placement: .sidebar)
            .frame(width: 240)
        ScreenshotDownloadStatusView(progressStore: store, placement: .sheet)
    }
    .padding()
    .frame(width: 720)
    .task {
        store.start(title: "ai notetaker, United States") { report in
            await report(.saving(12, of: 38))
            try? await Task.sleep(for: .seconds(3))
            return ScreenshotDownloadSummary(savedCount: 38, appsWithoutScreenshots: ["Otter"])
        }
    }
}
