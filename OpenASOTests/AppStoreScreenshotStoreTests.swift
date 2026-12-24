import AppKit
import Testing
@testable import OpenASO

struct AppStoreScreenshotStoreTests {
    private let folder = URL.temporaryDirectory
        .appending(path: "OpenASO-ScreenshotStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private func screenshot(_ address: String) throws -> AppStoreScreenshotDisplayValue {
        try #require(KeywordRankingCatalogRow.sample(1, rank: 1, screenshots: [address]).screenshots.first)
    }

    /// A picture of 40 × 80 pixels.
    @MainActor
    private static func picture() throws -> Data {
        let image = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(image.representation(using: .png, properties: [:]))
    }

    @Test
    func aPictureIsLoadedOnceAndNamedForQuickLook() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let requests = Recorder<URL>()
        let store = AppStoreScreenshotStore(folder: folder) { url in
            await requests.record(url)
            return (Data("picture".utf8), URLResponse())
        }
        let screenshot = try screenshot("https://example.com/1.jpg")

        async let first = store.file(for: screenshot, named: "Notes: AI/Voice, iPhone 1")
        async let second = store.file(for: screenshot, named: "Notes: AI/Voice, iPhone 1")
        let files = try await [first, second, store.file(for: screenshot, named: "Notes: AI/Voice, iPhone 1")]

        #expect(Set(files).count == 1)
        #expect(files[0].lastPathComponent == "Notes- AI-Voice, iPhone 1.jpg")
        #expect(try Data(contentsOf: files[0]) == Data("picture".utf8))
        #expect(await requests.values.count == 1)
    }

    @Test
    func aFailedPictureCanBeLoadedAgain() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let requests = Recorder<URL>()
        let store = AppStoreScreenshotStore(folder: folder) { url in
            await requests.record(url)
            if await requests.values.count == 1 { throw URLError(.notConnectedToInternet) }
            let status = await requests.values.count == 2 ? 404 : 200
            return (Data("picture".utf8), makeHTTPURLResponse(url: url, statusCode: status))
        }
        let screenshot = try screenshot("https://example.com/1.png")

        await #expect(throws: URLError.self) { try await store.file(for: screenshot, named: "Picture") }
        await #expect(throws: URLError.self) { try await store.file(for: screenshot, named: "Picture") }
        #expect(try await store.file(for: screenshot, named: "Picture").pathExtension == "png")
    }

    @Test
    func thumbnailsHaveTheHeightOfTheListAndBrokenPicturesFail() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = try await Self.picture()
        let store = AppStoreScreenshotStore(folder: folder) { url in
            (url.path.contains("broken") ? Data("no picture".utf8) : picture, URLResponse())
        }

        let thumbnail = try await store.thumbnail(
            for: screenshot("https://example.com/1.png"), named: "Picture", pixelHeight: 20
        )
        #expect(thumbnail.height == 20)
        #expect(thumbnail.width == 10)
        await #expect(throws: CocoaError.self) {
            try await store.thumbnail(for: screenshot("https://example.com/broken.png"), named: "Picture", pixelHeight: 20)
        }
    }

    @Test
    func theOldestPicturesMakeRoomAndTheLastRunLeavesNothing() async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let leftover = folder.appending(path: "leftover.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: leftover)
        let store = AppStoreScreenshotStore(folder: folder, fileLimit: 2) { _ in (Data("picture".utf8), URLResponse()) }

        var files: [URL] = []
        for number in 1 ... 3 {
            files.append(try await store.file(for: screenshot("https://example.com/\(number).png"), named: "Picture"))
        }

        func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) }
        #expect(!exists(leftover))
        #expect(files.map(exists) == [false, true, true])
        // It is loaded again when somebody looks at it again.
        #expect(try await exists(store.file(for: screenshot("https://example.com/1.png"), named: "Picture")))
    }

    @Test
    func theScreenshotsOfTheChosenDeviceComeFirst() throws {
        let screenshots = [("watch", 0), ("ipad", 1), ("ipad", 0), ("iphone", 0), ("mac", 0)].map { device, order in
            AppStoreScreenshotDisplayValue(
                makeListingScreenshot(
                    platform: device, sortOrder: order, url: "https://example.com/\(device)-\(order).png"
                ),
                appStoreID: 1, storefront: "us"
            )
        }

        let groups = ScreenshotDeviceGroup.groups(from: screenshots, startingWith: .mac)

        #expect(groups.map(\.displayName) == ["Mac", "iPhone", "iPad", "Apple Watch"])
        #expect(groups[2].screenshots.map(\.sortOrder) == [0, 1])
        let name = ScreenshotName("Notes", group: groups[2], index: 1)
        #expect(name.label == "iPad screenshot 2 of 2")
        #expect(name.fileName == "Notes, iPad 2")
        #expect(ScreenshotDeviceGroup.groups(from: screenshots, startingWith: .ipad).first?.displayName == "iPad")
    }
}
