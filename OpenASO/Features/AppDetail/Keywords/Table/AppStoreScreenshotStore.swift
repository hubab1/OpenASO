import CryptoKit
import Foundation
import ImageIO

/// Downloads the pictures of App Store pages. Each one stays as a file, because Quick Look opens files, and so that
/// scrolling back does not load it again.
actor AppStoreScreenshotStore {
    typealias DataProvider = @Sendable (URL) async throws -> (Data, URLResponse)

    static let shared = AppStoreScreenshotStore(
        folder: .temporaryDirectory.appending(path: "App Store Screenshots", directoryHint: .isDirectory)
    )

    private let folder: URL
    private let fileLimit: Int
    private let dataProvider: DataProvider
    private var downloads: [String: Task<URL, any Error>] = [:]
    /// The addresses of the saved pictures, the oldest first.
    private var savedAddresses: [String] = []
    private var isPrepared = false
    private let thumbnails = NSCache<NSString, CGImage>()

    init(
        folder: URL,
        fileLimit: Int = 500,
        dataProvider: @escaping DataProvider = { try await URLSession.shared.data(from: $0) }
    ) {
        self.folder = folder
        self.fileLimit = fileLimit
        self.dataProvider = dataProvider
        thumbnails.totalCostLimit = 64 * 1_024 * 1_024
    }

    /// The picture in full size.
    /// - Parameter name: Becomes the name of the file, which Quick Look shows as its title.
    func file(for screenshot: AppStoreScreenshotDisplayValue, named name: String) async throws -> URL {
        let address = screenshot.urlString
        if let download = downloads[address] { return try await download.value }

        prepareFolder()
        let download = Task { try await self.download(address, named: name) }
        downloads[address] = download
        do {
            let file = try await download.value
            savedAddresses.append(address)
            await removeOldestFiles()
            return file
        } catch {
            // The next try starts again.
            downloads[address] = nil
            throw error
        }
    }

    func thumbnail(
        for screenshot: AppStoreScreenshotDisplayValue, named name: String, pixelHeight: Int
    ) async throws -> CGImage {
        let key = "\(pixelHeight) \(screenshot.urlString)" as NSString
        if let thumbnail = thumbnails.object(forKey: key) { return thumbnail }
        let file = try await file(for: screenshot, named: name)
        let longestSide = CGFloat(pixelHeight) * max(1, screenshot.aspectRatio)
        guard let thumbnail = Self.thumbnail(of: file, longestSide: Int(longestSide.rounded(.up))) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        thumbnails.setObject(thumbnail, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
        return thumbnail
    }

    private func download(_ address: String, named name: String) async throws -> URL {
        guard let url = URL(string: address) else { throw URLError(.badURL) }
        let (data, response) = try await dataProvider(url)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200 ..< 300).contains(status) {
            throw URLError(.badServerResponse)
        }
        // Two apps can have the same name, so every picture gets its own folder.
        let hash = SHA256.hash(data: Data(address.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        let pictureFolder = folder.appending(path: hash, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: pictureFolder, withIntermediateDirectories: true)
        let fileName = ScreenshotDownloadService.sanitizedPathComponent(name, fallback: "Screenshot")
        let fileExtension = url.pathExtension.isEmpty ? "png" : url.pathExtension
        let file = pictureFolder.appending(path: "\(fileName).\(fileExtension)")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Removes what was left when OpenASO ran the last time.
    private func prepareFolder() {
        guard !isPrepared else { return }
        isPrepared = true
        try? FileManager.default.removeItem(at: folder)
    }

    private func removeOldestFiles() async {
        while savedAddresses.count > fileLimit {
            let download = downloads.removeValue(forKey: savedAddresses.removeFirst())
            if let file = try? await download?.value {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
        }
    }

    private static func thumbnail(of file: URL, longestSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ] as CFDictionary)
    }
}
