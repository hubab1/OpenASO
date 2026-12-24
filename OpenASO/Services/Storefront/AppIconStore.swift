import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

/// Loads app icons and keeps them in memory and on disk, one for each size.
actor AppIconStore {
    private nonisolated let directoryURL: URL
    private nonisolated let allowsNetworkFetches: Bool
    /// `NSCache` can be used from any thread.
    private nonisolated(unsafe) let images = NSCache<AppIconKey, CGImage>()
    private var keysInMemory: [Int64: Set<AppIconKey>] = [:]
    private var loadsInProgress: [AppIconKey: Task<CGImage?, Error>] = [:]

    init(namespace: AppNamespace = .current, allowsNetworkFetches: Bool = true) {
        let cachesURL = (try? namespace.cachesDirectoryURL()) ?? FileManager.default.temporaryDirectory
        directoryURL = cachesURL.appendingPathComponent("AppIconCache", isDirectory: true)
        self.allowsNetworkFetches = allowsNetworkFetches
        images.countLimit = 4_000
        images.totalCostLimit = 48 * 1024 * 1024
    }

    /// The icon if it is in memory, so that a view can show it in its first frame.
    nonisolated func cachedImage(
        for appStoreID: Int64, iconURLString: String?, pointSize: CGFloat, displayScale: CGFloat
    ) -> CGImage? {
        AppIconKey(appStoreID, iconURLString, pointSize: pointSize, displayScale: displayScale)
            .flatMap(images.object(forKey:))
    }

    func image(
        for appStoreID: Int64, iconURLString: String?, pointSize: CGFloat, displayScale: CGFloat
    ) async throws -> CGImage? {
        guard let key = AppIconKey(appStoreID, iconURLString, pointSize: pointSize, displayScale: displayScale) else { return nil }
        if let image = images.object(forKey: key) { return image }
        if let load = loadsInProgress[key] { return try await load.value }

        let load = Task { try await loadImage(for: key) }
        loadsInProgress[key] = load
        defer { loadsInProgress[key] = nil }
        guard let image = try await load.value else { return nil }
        images.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        keysInMemory[appStoreID, default: []].insert(key)
        return image
    }

    func invalidate(appStoreID: Int64) {
        for key in keysInMemory.removeValue(forKey: appStoreID) ?? [] { images.removeObject(forKey: key) }
        let earlierFiles = filesOfEarlierVersion(for: appStoreID)
        for url in [directoryURL(for: appStoreID), earlierFiles.image, earlierFiles.address] {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Files

    /// Runs outside the actor, so icons are read and decoded side by side.
    private nonisolated func loadImage(for key: AppIconKey) async throws -> CGImage? {
        let urlString = Self.sizedArtworkURLString(key.iconURLString, pixelSize: key.pixelSize) ?? key.iconURLString
        // Another icon has another URL, so the file never shows an old one.
        let urlHash = SHA256.hash(data: Data(urlString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let fileURL = directoryURL(for: key.appStoreID)
            .appendingPathComponent("\(key.pixelSize)-\(urlHash).img", isDirectory: false)
        if let data = (try? Data(contentsOf: fileURL)) ?? dataFromEarlierVersion(for: key.appStoreID, urlString: urlString),
           let image = Self.downsampleImage(data: data, pixelSize: key.pixelSize) {
            return image
        }

        guard allowsNetworkFetches, let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, 200 ..< 300 ~= response.statusCode,
              let image = Self.downsampleImage(data: data, pixelSize: key.pixelSize)
        else { return nil }
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? data.write(to: fileURL, options: .atomic)
        return image
    }

    private nonisolated func directoryURL(for appStoreID: Int64) -> URL {
        directoryURL.appendingPathComponent(String(appStoreID), isDirectory: true)
    }

    private nonisolated func dataFromEarlierVersion(for appStoreID: Int64, urlString: String) -> Data? {
        let files = filesOfEarlierVersion(for: appStoreID)
        guard (try? String(contentsOf: files.address, encoding: .utf8)) == urlString else { return nil }
        return try? Data(contentsOf: files.image)
    }

    /// Versions up to 0.4.6 kept one size of each icon next to its URL.
    private nonisolated func filesOfEarlierVersion(for appStoreID: Int64) -> (image: URL, address: URL) {
        let url = directoryURL.appendingPathComponent(String(appStoreID), isDirectory: false)
        return (url.appendingPathExtension("img"), url.appendingPathExtension("txt"))
    }

    nonisolated static func sizedArtworkURLString(_ iconURLString: String?, pixelSize: Int) -> String? {
        guard let iconURLString,
              pixelSize > 0,
              var components = URLComponents(string: iconURLString),
              components.host?.lowercased().hasSuffix("mzstatic.com") == true,
              components.path.contains("/image/thumb/")
        else {
            return iconURLString
        }

        let pathParts = components.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let lastPathPart = pathParts.last,
              lastPathPart.range(
                of: #"^\d+x\d+[A-Za-z]*\.[A-Za-z0-9]+$"#,
                options: .regularExpression
              ) != nil
        else {
            return iconURLString
        }

        let suffix = lastPathPart.replacingOccurrences(
            of: #"^\d+x\d+"#,
            with: "",
            options: .regularExpression
        )
        guard !suffix.isEmpty else {
            return iconURLString
        }

        components.path = pathParts.dropLast().joined(separator: "/") + "/\(pixelSize)x\(pixelSize)\(suffix)"
        return components.url?.absoluteString ?? iconURLString
    }

    private static func downsampleImage(data: Data, pixelSize: Int) -> CGImage? {
        let options = [
            kCGImageSourceShouldCache: false
        ] as CFDictionary

        guard let source = CGImageSourceCreateWithData(data as CFData, options) else {
            return nil
        }

        let downsampleOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize
        ] as CFDictionary

        return CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions)
    }
}

/// One icon in one size.
private final class AppIconKey: NSObject, Sendable {
    let appStoreID: Int64
    let iconURLString: String
    let pixelSize: Int

    init?(_ appStoreID: Int64, _ iconURLString: String?, pointSize: CGFloat, displayScale: CGFloat) {
        guard let iconURLString, !iconURLString.isEmpty else { return nil }
        self.appStoreID = appStoreID
        self.iconURLString = iconURLString
        pixelSize = max(1, Int((pointSize * displayScale).rounded(.up)))
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(appStoreID)
        hasher.combine(pixelSize)
        return hasher.finalize()
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? AppIconKey else { return false }
        return appStoreID == other.appStoreID && pixelSize == other.pixelSize && iconURLString == other.iconURLString
    }
}
