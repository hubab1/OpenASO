import Foundation
import SwiftData
import Testing
@testable import OpenASO

struct KeywordRankingScreenshotDownloadTests {
    private typealias Download = KeywordRankingScreenshotDownload

    private let parentFolder = URL.temporaryDirectory
        .appending(path: "OpenASO-ScreenshotDownloadTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let keyword = RankedKeyword(term: "notes: fast/easy", storefrontCode: "us", platform: .iphone)

    /// The apps as the store knows them. Loading a page adds its screenshots.
    private actor Catalog {
        var apps: [Download.App]
        let pages: [Int64: [String]]
        private(set) var loadedPages: [Int64] = []

        init(_ apps: [Download.App], pages: [Int64: [String]] = [:]) {
            self.apps = apps
            self.pages = pages
        }

        func loadPage(_ id: Int64) throws {
            loadedPages.append(id)
            guard let screenshots = pages[id] else { throw OpenASOError.networkUnavailable }
            apps = apps.map { app in
                app.row.id == id
                    ? Download.App(row: .sample(id, rank: app.row.position, screenshots: screenshots), needsPage: false)
                    : app
            }
        }
    }

    private actor Steps {
        private(set) var texts: [String] = []

        func add(_ step: ScreenshotDownloadStep) { texts.append(step.text) }
    }

    private func app(_ id: Int64, rank: Int, screenshots: [String] = [], needsPage: Bool = false) -> Download.App {
        Download.App(row: .sample(id, rank: rank, screenshots: screenshots), needsPage: needsPage)
    }

    private func download(from catalog: Catalog) -> Download {
        Download(
            source: Download.Source(loadApps: { await catalog.apps }, loadPage: { try await catalog.loadPage($0) }),
            export: KeywordRankingScreenshotExport(
                keyword: keyword, parentFolder: parentFolder, date: Date(timeIntervalSince1970: 0)
            ),
            downloader: ScreenshotDownloadService { url in
                if url.path.contains("broken") { throw URLError(.badServerResponse) }
                return (Data("picture".utf8), try #require(HTTPURLResponse(
                    url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/png"]
                )))
            }
        )
    }

    private func files(in folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false))
            .filter { $0.hasSuffix(".png") || $0.hasSuffix(".json") }
            .sorted()
    }

    @Test
    func missingPagesAreLoadedFirstAndOnlyAppsThatReallyHaveNoneAreNamed() async throws {
        defer { try? FileManager.default.removeItem(at: parentFolder) }
        let catalog = Catalog(
            [
                app(1, rank: 1, screenshots: ["https://example.com/1a.png", "https://example.com/1b.png"]),
                app(2, rank: 2, needsPage: true),
                app(3, rank: 3, needsPage: true),
                app(4, rank: 4),
            ],
            pages: [2: ["https://example.com/2a.png"], 3: []]
        )
        let steps = Steps()

        let summary = await download(from: catalog).run { await steps.add($0) }

        #expect(await catalog.loadedPages == [2, 3])
        #expect(summary.outcome == .complete)
        #expect(summary.savedCount == 3)
        #expect(summary.message == "3 screenshots saved. App 3 and App 4 have no screenshots in this country.")
        #expect(await steps.texts.prefix(2) == [
            "Loading the App Store page of App 2 (1 of 2)", "Loading the App Store page of App 3 (2 of 2)",
        ])
        #expect(await steps.texts.last == "3 of 3 screenshots saved")

        let folder = try #require(summary.folder)
        #expect(folder.lastPathComponent.hasPrefix("OpenASO Screenshots - notes- fast-easy - US - 1970-01-01"))
        let files = try files(in: folder)
        #expect(files.count == 4)
        #expect(files.filter { $0.hasPrefix("01 - App 1 - id1/iphone/") }.count == 2)
        #expect(files.filter { $0.hasPrefix("02 - App 2 - id2/iphone/") }.count == 1)
        #expect(files.last == "manifest.json")
    }

    @Test
    func aPageThatCannotBeLoadedIsNotTheSameAsNoScreenshots() async throws {
        defer { try? FileManager.default.removeItem(at: parentFolder) }
        let catalog = Catalog([
            app(1, rank: 1, screenshots: ["https://example.com/1.png"]),
            app(2, rank: 2, needsPage: true),
        ])

        let summary = await download(from: catalog).run { _ in }

        #expect(summary.outcome == .incomplete)
        #expect(summary.failedApps == ["App 2"])
        #expect(summary.appsWithoutScreenshots.isEmpty)
        #expect(summary.message == "1 screenshot saved. The App Store page of App 2 could not be loaded."
            + " \(ErrorText(OpenASOError.networkUnavailable).message)")
        #expect(summary.folder != nil)
    }

    @Test
    func picturesThatFailAreCountedAndTheOthersStay() async throws {
        defer { try? FileManager.default.removeItem(at: parentFolder) }
        let catalog = Catalog([
            app(1, rank: 1, screenshots: ["https://example.com/1.png", "https://example.com/broken.png"]),
        ])

        let summary = await download(from: catalog).run { _ in }

        #expect(summary.outcome == .incomplete)
        #expect(summary.message == "1 screenshot saved. 1 could not be loaded. Check your connection and try again.")
        #expect(summary.error?.details != nil)
        let manifest = try Data(contentsOf: #require(summary.folder).appending(path: "manifest.json"))
        #expect(String(decoding: manifest, as: UTF8.self).contains("\"status\" : \"failed\""))
    }

    @Test
    func noFolderIsLeftBehindWhenThereIsNothingInIt() async throws {
        defer { try? FileManager.default.removeItem(at: parentFolder) }

        let nothing = await download(from: Catalog([app(1, rank: 1)])).run { _ in }
        #expect(nothing.outcome == .nothingToSave)
        #expect(nothing.message == "No screenshots saved. App 1 has no screenshots in this country.")
        #expect(nothing.folder == nil)

        let broken = Catalog([app(1, rank: 1, screenshots: ["https://example.com/broken.png"])])
        let failed = await download(from: broken).run { _ in }
        #expect(failed.outcome == .failed)
        #expect(failed.folder == nil)
        #expect((try? files(in: parentFolder)) ?? [] == [])
        #expect((try? FileManager.default.contentsOfDirectory(atPath: parentFolder.path)) ?? [] == [])
    }

    @Test
    func anotherTryThatFailsKeepsWhatWasSaved() async throws {
        defer { try? FileManager.default.removeItem(at: parentFolder) }
        let first = await download(from: Catalog([app(1, rank: 1, screenshots: ["https://example.com/1.png"])])).run { _ in }
        let folder = try #require(first.folder)
        let savedFiles = try files(in: folder)
        #expect(savedFiles.count == 2)

        // It saves into the same folder.
        let broken = Catalog([app(1, rank: 1, screenshots: ["https://example.com/broken.png"])])
        let second = await download(from: broken).run { _ in }
        #expect(second.outcome == .failed)
        #expect(try files(in: folder) == savedFiles)
    }

    @Test
    func aStoppedDownloadLoadsNoMorePagesAndSaysThatItWasStopped() async {
        defer { try? FileManager.default.removeItem(at: parentFolder) }
        let catalog = Catalog(
            [app(1, rank: 1, needsPage: true), app(2, rank: 2, needsPage: true)],
            pages: [1: ["https://example.com/1.png"], 2: ["https://example.com/2.png"]]
        )
        let download = download(from: catalog)

        let summary = await Task {
            await download.run { step in
                if case .loadingPage = step { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }.value

        #expect(await catalog.loadedPages == [1])
        #expect(summary.outcome == .stopped)
        #expect(summary.message == "Stopped. No screenshots saved.")
        #expect(summary.folder == nil)
    }

    @Test
    func theSourceReadsTheFirstTenAppsAndAsksForPagesThatWereNeverRead() async throws {
        let container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        let check = try context.insertRankingCheck((1 ... 12).map { (Int64($0), "App \($0)") })
        for id in [Int64(1), 2] {
            let storeApp = StoreApp(
                appStoreID: id, bundleID: nil, name: "App \(id)", sellerName: nil, iconURLString: nil,
                supportedLanguageCodes: ["EN"], supportedLanguageCodesFetchedAt: .now, defaultPlatform: .iphone
            )
            // The page of the first app was read a moment ago and shows no screenshots.
            context.insert(storeApp)
            context.insert(AppStorefrontMetadata(
                appStoreID: id, storefront: "us", defaultPlatform: .iphone, name: "App \(id)", subtitle: "Notes",
                source: id == 1 ? .appStoreWeb : .appStoreWebSearch, lastFetchedAt: .now, storeApp: storeApp
            ))
        }
        try context.save()

        let services = await AppServices.mocked(
            httpClient: MockHTTPClient { _ in throw OpenASOError.networkUnavailable }, modelContainer: container
        )
        let source = try await Download.Source(
            keyword: RankedKeyword(term: "meeting notes", storefrontCode: "us", platform: .iphone),
            checkID: check.observationKey,
            store: BackgroundModelStore(modelContainer: container),
            catalogService: services.appCatalogService,
            refreshService: #require(services.appMetadataRefreshService)
        )
        let apps = try await source.loadApps()

        #expect(apps.map(\.row.appStoreID) == Array(1 ... 10))
        #expect(apps.map(\.needsPage) == [false] + Array(repeating: true, count: 9))
        await #expect(throws: OpenASOError.networkUnavailable) { try await source.loadPage(2) }
    }
}

@MainActor
struct ScreenshotDownloadProgressStoreTests {
    @Test
    func theResultStaysUntilItIsClosed() async throws {
        let store = ScreenshotDownloadProgressStore()
        var runs = 0
        func start() {
            store.start(title: "meeting notes, United States") { report in
                runs += 1
                await report(.saving(1, of: 2))
                return ScreenshotDownloadSummary(savedCount: 2)
            }
        }

        start()
        // A second press does not start another download.
        start()
        #expect(store.isDownloading)
        store.close()
        #expect(store.activeDownload != nil)
        try await eventually { !store.isDownloading }
        #expect(runs == 1)
        #expect(store.activeDownload?.phase == .finished(ScreenshotDownloadSummary(savedCount: 2)))
        #expect(store.isCardVisible)

        store.tryAgain()
        #expect(store.isDownloading)
        try await eventually { !store.isDownloading }
        #expect(runs == 2)
        store.close()
        #expect(store.activeDownload == nil)
        #expect(!store.isCardVisible)
        store.tryAgain()
        #expect(!store.isDownloading)
    }

    @Test
    func aStoppedDownloadEndsWithWhatItHas() async throws {
        let store = ScreenshotDownloadProgressStore()
        store.start(title: "meeting notes, United States") { _ in
            try? await Task.sleep(for: .seconds(60))
            return ScreenshotDownloadSummary(savedCount: 1, wasStopped: Task.isCancelled)
        }

        store.stop()
        #expect(store.isStopping)
        try await eventually { !store.isDownloading }

        #expect(store.activeDownload?.phase == .finished(ScreenshotDownloadSummary(savedCount: 1, wasStopped: true)))
    }
}
