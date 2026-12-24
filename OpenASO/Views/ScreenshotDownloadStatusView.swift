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
            case .sidebar: ScreenshotDownloadCard(download: download, store: progressStore)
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
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Screenshots")
                        .fontWeight(.semibold)
                    Text(download.title)
                        .captionText()
                        .lineLimit(1)
                        .help(download.title)
                }
                Spacer(minLength: 0)
                if case .finished = download.phase {
                    Button("Close", systemImage: "xmark", action: store.close)
                        .labelStyle(.iconOnly)
                        .imageScale(.small)
                        .foregroundStyle(.secondary)
                        .iconHitArea()
                        .buttonStyle(.plain)
                        .help("Close")
                }
            }

            switch download.phase {
            case .running(let step):
                ProgressView(value: step.fraction)
                    .accessibilityHidden(true)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(step.text)
                        .monospacedDigit()
                        .captionText()
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Stop", action: store.stop)
                        .help("Stop saving screenshots")
                }
            case .finished(let summary):
                MessageRow(summary.outcome.messageKind, summary.message)
                    .font(.subheadline)
                HStack(spacing: 8) {
                    ForEach(summary.actions(tryAgain: store.tryAgain), id: \.title) { action in
                        Button(action.title, action: action.perform)
                    }
                }
            }
        }
        .controlSize(.small)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12).strokeBorder(.separator)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Screenshots of \(download.title)")
    }
}

private extension ScreenshotDownloadSummary {
    func actions(tryAgain: @escaping () -> Void) -> [MessageRow.Action] {
        let showInFinder = folder.map { folder in
            MessageRow.Action("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        }
        let isIncomplete = outcome == .incomplete || outcome == .failed
        return [showInFinder, isIncomplete ? .tryAgain(tryAgain) : nil].compactMap { $0 }
    }
}

private extension ScreenshotDownloadSummary.Outcome {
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
