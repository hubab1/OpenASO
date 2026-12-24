import AppKit
import Foundation
import os
import Testing
@testable import OpenASO

struct AppIconStoreTests {
    private let namespace: AppNamespace
    private let store: AppIconStore
    private let directory: URL
    private let url = "https://is1-ssl.mzstatic.com/image/thumb/Purple/icon.png/100x100bb.png"
    private let sizedURL = "https://is1-ssl.mzstatic.com/image/thumb/Purple/icon.png/48x48bb.png"

    init() throws {
        namespace = AppNamespace(bundleIdentifier: "com.thirdtech.openaso.tests.cleanup.icons.\(UUID().uuidString)")
        store = AppIconStore(namespace: namespace, allowsNetworkFetches: false)
        directory = try namespace.cachesDirectoryURL().appendingPathComponent("AppIconCache", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Icons of version 0.4.6 are used, so that an update does not fetch all of them again.
    @Test
    func iconsOfEarlierVersionsAreFoundAndStayInMemory() async throws {
        defer { removeFiles() }
        try makePNG(size: 48).write(to: directory.appendingPathComponent("7.img"))
        try sizedURL.write(to: directory.appendingPathComponent("7.txt"), atomically: true, encoding: .utf8)

        #expect(store.cachedImage(for: 7, iconURLString: url, pointSize: 24, displayScale: 2) == nil)
        let icon = try #require(try await load(7))
        #expect(icon.width == 48)
        #expect(store.cachedImage(for: 7, iconURLString: url, pointSize: 24, displayScale: 2) === icon)

        // The file belongs to this size and URL only.
        #expect(store.cachedImage(for: 7, iconURLString: url, pointSize: 32, displayScale: 2) == nil)
        #expect(try await store.image(for: 7, iconURLString: url, pointSize: 32, displayScale: 2) == nil)
        #expect(try await store.image(for: 7, iconURLString: "https://example.com/new.png", pointSize: 24, displayScale: 2) == nil)
    }

    @Test
    func anInvalidatedIconIsForgotten() async throws {
        defer { removeFiles() }
        try makePNG(size: 48).write(to: directory.appendingPathComponent("7.img"))
        try sizedURL.write(to: directory.appendingPathComponent("7.txt"), atomically: true, encoding: .utf8)
        _ = try await load(7)

        await store.invalidate(appStoreID: 7)
        #expect(store.cachedImage(for: 7, iconURLString: url, pointSize: 24, displayScale: 2) == nil)
        #expect(try await load(7) == nil)
    }

    @Test
    func aDownloadOfAnInvalidatedIconIsNotKept() async throws {
        defer { removeFiles() }
        URLProtocol.registerClass(HeldDownload.self)
        defer { URLProtocol.unregisterClass(HeldDownload.self) }
        let store = AppIconStore(namespace: namespace)
        let url = "https://\(HeldDownload.host)/icon.png"
        func load(from store: AppIconStore) async throws -> CGImage? {
            try await store.image(for: 7, iconURLString: url, pointSize: 24, displayScale: 2)
        }

        for isInvalidated in [true, false] {
            let icon = Task { try await load(from: store) }
            try await eventually { HeldDownload.waiting.withLock { !$0.isEmpty } }
            if isInvalidated { await store.invalidate(appStoreID: 7) }
            HeldDownload.finishAll(with: try makePNG(size: 48))
            #expect(try await icon.value != nil)

            let isKept = !isInvalidated
            #expect((store.cachedImage(for: 7, iconURLString: url, pointSize: 24, displayScale: 2) != nil) == isKept)
            #expect((try await load(from: self.store) != nil) == isKept)
        }
    }

    @Test
    func iconsWithoutAddressAreMissing() async throws {
        defer { removeFiles() }
        #expect(store.cachedImage(for: 7, iconURLString: nil, pointSize: 24, displayScale: 2) == nil)
        #expect(try await store.image(for: 7, iconURLString: "", pointSize: 24, displayScale: 2) == nil)
        #expect(try await load(8) == nil)
    }

    private func load(_ appStoreID: Int64) async throws -> CGImage? {
        try await store.image(for: appStoreID, iconURLString: url, pointSize: 24, displayScale: 2)
    }

    private func removeFiles() {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent().deletingLastPathComponent())
    }

    private func makePNG(size: Int) throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}

/// Downloads from its host wait until the test finishes them.
private final class HeldDownload: URLProtocol, @unchecked Sendable {
    static let host = "held-icon.example.com"
    static let waiting = OSAllocatedUnfairLock(initialState: [HeldDownload]())

    static func finishAll(with data: Data) {
        let downloads = waiting.withLock { downloads in
            defer { downloads = [] }
            return downloads
        }
        for download in downloads {
            guard let client = download.client, let url = download.request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
            else { continue }
            client.urlProtocol(download, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(download, didLoad: data)
            client.urlProtocolDidFinishLoading(download)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host() == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.waiting.withLock { $0.append(self) } }
    override func stopLoading() {}
}
