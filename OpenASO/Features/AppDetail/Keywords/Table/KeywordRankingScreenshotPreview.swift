import Foundation
import Observation
import Quartz

/// Opens the screenshots of an app in Quick Look, where the arrow keys go from one to the next.
@MainActor
@Observable
final class KeywordRankingScreenshotPreview {
    /// The open picture.
    var file: URL?
    private(set) var files: [URL] = []
    private(set) var error: ErrorText?

    @ObservationIgnored private let store: AppStoreScreenshotStore
    @ObservationIgnored private var task: Task<Void, Never>?

    init(store: AppStoreScreenshotStore = .shared) {
        self.store = store
    }

    func open(_ screenshot: AppStoreScreenshotDisplayValue, of row: KeywordRankingTableRow, platform: AppPlatform) {
        task?.cancel()
        task = Task { await load(screenshot, of: row, platform: platform) }
    }

    /// Closes the picture together with the sheet. Quick Look would leave its window open.
    func close() {
        task?.cancel()
        guard file != nil else { return }
        file = nil
        if QLPreviewPanel.sharedPreviewPanelExists() {
            QLPreviewPanel.shared().orderOut(nil)
        }
    }

    func closeError() {
        error = nil
    }

    private func load(
        _ screenshot: AppStoreScreenshotDisplayValue, of row: KeywordRankingTableRow, platform: AppPlatform
    ) async {
        let pictures = ScreenshotDeviceGroup.groups(from: row.screenshots ?? [], startingWith: platform)
            .flatMap { group in
                group.screenshots.enumerated().map { index, screenshot in
                    Picture(screenshot: screenshot, name: ScreenshotName(row.name, group: group, index: index).fileName)
                }
            }
        guard let clicked = pictures.first(where: { $0.screenshot == screenshot }) else { return }
        error = nil

        // The list shows this one, so it is loaded already.
        let openFile = await loadedFile(for: clicked)
        guard !Task.isCancelled else { return }
        guard let openFile else {
            error = ErrorText("The screenshot could not be loaded. Check your connection and try again.")
            return
        }
        files = [openFile]
        file = openFile

        // Those further right may still be missing. The arrow keys reach them as soon as they are there.
        let store = store
        let filesByID = await withTaskGroup(of: (String, URL?).self) { group in
            for picture in pictures {
                group.addTask {
                    (picture.screenshot.id, try? await store.file(for: picture.screenshot, named: picture.name))
                }
            }
            var filesByID: [String: URL] = [:]
            for await (id, file) in group { filesByID[id] = file }
            return filesByID
        }
        guard !Task.isCancelled, file != nil else { return }
        files = pictures.compactMap { filesByID[$0.screenshot.id] }
    }

    private func loadedFile(for picture: Picture) async -> URL? {
        try? await store.file(for: picture.screenshot, named: picture.name)
    }
}

private struct Picture: Sendable {
    let screenshot: AppStoreScreenshotDisplayValue
    let name: String
}
