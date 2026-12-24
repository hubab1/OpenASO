import Foundation

/// Where the screenshots of a ranking list are saved: one folder for the list, in it one for each app, and in that one
/// for each device. The file "manifest.json" lists all of them for other programs.
struct KeywordRankingScreenshotExport: Sendable {
    struct App: Sendable {
        let rank: Int
        let appStoreID: Int64
        let name: String
        let screenshots: [AppStoreScreenshotDisplayValue]

        init(_ row: KeywordRankingCatalogRow) {
            rank = row.position
            appStoreID = row.appStoreID
            name = row.appName
            screenshots = row.screenshots
        }
    }

    let keyword: RankedKeyword
    let folder: URL

    init(keyword: RankedKeyword, parentFolder: URL, date: Date) {
        self.keyword = keyword
        let name = [
            "OpenASO Screenshots", keyword.term, keyword.storefrontCode.uppercased(),
            Self.folderDateFormatter.string(from: date),
        ].joined(separator: " - ")
        folder = parentFolder.appending(
            path: ScreenshotDownloadService.sanitizedPathComponent(name, fallback: "OpenASO Screenshots"),
            directoryHint: .isDirectory
        )
    }

    /// Makes the folder only when there is something to save.
    func save(
        _ apps: [App],
        with downloader: ScreenshotDownloadService,
        progress: @escaping ScreenshotDownloadService.ProgressHandler
    ) async throws -> ScreenshotDownloadResult {
        let jobs = apps.flatMap { self.jobs(for: $0) }
        guard !jobs.isEmpty else { return ScreenshotDownloadResult(completed: [], failed: []) }

        // Another try in the same minute saves into the same folder, which can have screenshots already.
        let isNewFolder = !FileManager.default.fileExists(atPath: folder.path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let result = await downloader.download(jobs: jobs, to: folder, progress: progress)
        guard !result.completed.isEmpty else {
            if isNewFolder { try? FileManager.default.removeItem(at: folder) }
            return result
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(Manifest(keyword: keyword, folder: folder, apps: apps, result: result))
            .write(to: folder.appending(path: "manifest.json"), options: .atomic)
        return result
    }

    private func jobs(for app: App) -> [ScreenshotDownloadJob] {
        let appFolder = "\(Self.twoDigits(app.rank)) - \(app.name) - id\(app.appStoreID)"
        return ScreenshotDeviceGroup.groups(from: app.screenshots, startingWith: keyword.platform).flatMap { group in
            group.screenshots.map { screenshot in
                let size = screenshot.width.flatMap { width in screenshot.height.map { "\(width)x\($0)" } }
                let name = [Self.twoDigits(screenshot.sortOrder + 1), screenshot.displayTypeRaw, size]
                return ScreenshotDownloadJob(
                    id: screenshot.id,
                    urlString: screenshot.urlString,
                    relativeDirectoryComponents: [appFolder, group.platformRaw],
                    filenameStem: name.compactMap { $0 }.joined(separator: " - ")
                )
            }
        }
    }

    private static func twoDigits(_ value: Int) -> String {
        String(format: "%02d", value)
    }

    private static var folderDateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        return formatter
    }
}

private extension KeywordRankingScreenshotExport {
    struct Manifest: Encodable {
        let keyword: String
        let storefront: String
        let platform: String
        let exportedAt: Date
        let rootPath: String
        let apps: [ManifestApp]

        init(keyword: RankedKeyword, folder: URL, apps: [App], result: ScreenshotDownloadResult) {
            let paths = Dictionary(uniqueKeysWithValues: result.completed.map { ($0.jobID, $0.relativePath) })
            let errors = Dictionary(uniqueKeysWithValues: result.failed.map { ($0.jobID, $0.errorDescription) })
            self.keyword = keyword.term
            storefront = keyword.storefrontCode
            platform = keyword.platform.rawValue
            exportedAt = .now
            rootPath = folder.path
            self.apps = apps.map { app in
                ManifestApp(
                    rank: app.rank,
                    appStoreID: app.appStoreID,
                    name: app.name,
                    status: app.screenshots.isEmpty ? "no_screenshots" : "exported",
                    screenshots: app.screenshots.map { screenshot in
                        ManifestScreenshot(
                            platform: screenshot.platformRaw,
                            displayType: screenshot.displayTypeRaw,
                            sortOrder: screenshot.sortOrder,
                            sourceURL: screenshot.urlString,
                            localPath: paths[screenshot.id],
                            width: screenshot.width,
                            height: screenshot.height,
                            status: paths[screenshot.id] == nil ? "failed" : "downloaded",
                            error: errors[screenshot.id]
                        )
                    }
                )
            }
        }
    }

    struct ManifestApp: Encodable {
        let rank: Int
        let appStoreID: Int64
        let name: String
        let status: String
        let screenshots: [ManifestScreenshot]
    }

    struct ManifestScreenshot: Encodable {
        let platform: String
        let displayType: String
        let sortOrder: Int
        let sourceURL: String
        let localPath: String?
        let width: Int?
        let height: Int?
        let status: String
        let error: String?
    }
}
