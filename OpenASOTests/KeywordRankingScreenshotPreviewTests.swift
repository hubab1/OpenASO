import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingScreenshotPreviewTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "OpenASO-ScreenshotPreviewTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// An app with three screenshots.
    private func row() throws -> KeywordRankingTableRow {
        let model = KeywordRankingAppsModel(ownAppStoreID: nil)
        model.show(.sample(
            [.sample(1, rank: 1, screenshots: (1 ... 3).map { "https://example.com/\($0).png" })],
            includesScreenshots: true
        ))
        return try #require(model.rows.first)
    }

    private func preview(
        _ picture: @escaping @Sendable (_ number: String) async throws -> Void
    ) -> KeywordRankingScreenshotPreview {
        KeywordRankingScreenshotPreview(store: AppStoreScreenshotStore(folder: folder) { url in
            try await picture(url.deletingPathExtension().lastPathComponent)
            return (Data("picture".utf8), URLResponse())
        })
    }

    private func numbers(_ files: [URL]) -> [String] {
        files.map { String($0.deletingPathExtension().lastPathComponent.suffix(1)) }
    }

    @Test
    func thePictureOpensWhileTheOthersAreStillLoading() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let others = ControlledOperation<Void>()
        let preview = preview { number in
            if number != "2" { try await others.call() }
        }
        let row = try row()

        preview.open(try #require(row.screenshots?[1]), of: row, platform: .iphone)
        try await eventually { preview.file != nil }
        #expect(preview.file?.lastPathComponent == "App 1, iPhone 2.png")
        #expect(numbers(preview.files) == ["2"])

        await others.waitForCallCount(2)
        for _ in 1 ... 2 { await others.succeed(at: 0, with: ()) }
        try await eventually { preview.files.count == 3 }
        #expect(numbers(preview.files) == ["1", "2", "3"])
        #expect(preview.file?.lastPathComponent == "App 1, iPhone 2.png")
    }

    @Test
    func aPictureThatFailsSaysSoAndOthersThatFailAreLeftOut() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let preview = preview { number in
            if number == "2" { throw URLError(.notConnectedToInternet) }
        }
        let row = try row()

        preview.open(try #require(row.screenshots?[1]), of: row, platform: .iphone)
        try await eventually { preview.error != nil }
        #expect(preview.file == nil)

        preview.open(try #require(row.screenshots?[0]), of: row, platform: .iphone)
        try await eventually { preview.files.count == 2 }
        #expect(numbers(preview.files) == ["1", "3"])
        #expect(preview.error == nil)
    }
}
