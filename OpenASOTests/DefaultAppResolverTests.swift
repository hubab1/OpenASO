import Foundation
import Testing
@testable import OpenASO

@MainActor
struct DefaultAppResolverTests {
    @Test
    func resolvesAppStoreIDViaLookup() async throws {
        let client = MockHTTPClient { request in
            let payload = """
            {
              "results": [
                {
                  "trackId": 361309726,
                  "bundleId": "com.apple.Pages",
                  "trackName": "Pages: Create Documents",
                  "subtitle": "Documents that stand apart",
                  "sellerName": "Apple",
                  "artworkUrl100": "https://example.com/pages-100.png",
                  "languageCodesISO2A": ["EN", "DE"],
                  "screenshotUrls": ["https://example.com/pages-iphone-1.png"],
                  "ipadScreenshotUrls": ["https://example.com/pages-ipad-1.png"]
                }
              ]
            }
            """
            return (
                Data(payload.utf8),
                makeHTTPURLResponse(url: try #require(request.url), statusCode: 200)
            )
        }

        let resolver = DefaultAppResolver(httpClient: client)
        let resolved = try await resolver.resolve(appStoreID: 361309726, storefrontCode: "us")

        #expect(resolved.appStoreID == 361309726)
        #expect(resolved.bundleID == "com.apple.Pages")
        #expect(resolved.name == "Pages: Create Documents")
        #expect(resolved.subtitle == "Documents that stand apart")
        #expect(resolved.iconURLString == "https://example.com/pages-100.png")
        #expect(resolved.supportedLanguageCodes == ["EN", "DE"])
        #expect(resolved.screenshotURLs == ["https://example.com/pages-iphone-1.png"])
        #expect(resolved.ipadScreenshotURLs == ["https://example.com/pages-ipad-1.png"])
    }

    @Test
    func aPlusIsPartOfTheSearch() async throws {
        let client = MockHTTPClient { request in
            let url = try #require(request.url)
            // Apple reads a plain "+" as a space.
            #expect(url.query(percentEncoded: true)?.contains("term=notepad%2B%2B&") == true)
            return (Data(#"{"results": []}"#.utf8), makeHTTPURLResponse(url: url, statusCode: 200))
        }

        let apps = try await DefaultAppResolver(httpClient: client).searchApps(named: "notepad++", storefrontCode: "us")

        #expect(apps.isEmpty)
    }

    @Test
    func searchesAppsByName() async throws {
        let client = MockHTTPClient { request in
            let payload = """
            {
              "results": [
                {
                  "trackId": 361309726,
                  "bundleId": "com.apple.Pages",
                  "trackName": "Pages: Create Documents",
                  "subtitle": "Documents that stand apart",
                  "sellerName": "Apple",
                  "artworkUrl100": "https://example.com/pages-100.png"
                },
                {
                  "trackId": 842842640,
                  "bundleId": "com.google.Docs",
                  "trackName": "Google Docs",
                  "sellerName": "Google",
                  "artworkUrl100": "https://example.com/google-docs-100.png"
                }
              ]
            }
            """
            return (
                Data(payload.utf8),
                makeHTTPURLResponse(url: try #require(request.url), statusCode: 200)
            )
        }

        let resolver = DefaultAppResolver(httpClient: client)
        let results = try await resolver.searchApps(named: "pages", storefrontCode: "us", limit: 10)

        #expect(results.count == 2)
        #expect(results.first?.appStoreID == 361309726)
        #expect(results.first?.subtitle == "Documents that stand apart")
        #expect(results.first?.iconURLString == "https://example.com/pages-100.png")
    }

    @Test(arguments: [(AppPlatform.iphone, "software"), (.ipad, "iPadSoftware"), (.mac, "macSoftware")])
    func searchesForOneDevice(platform: AppPlatform, entity: String) async throws {
        var addresses: [String] = []
        let client = MockHTTPClient { request in
            let url = try #require(request.url)
            addresses.append(url.absoluteString)
            return (Data(#"{"results": []}"#.utf8), makeHTTPURLResponse(url: url, statusCode: 200))
        }

        let apps = try await DefaultAppResolver(httpClient: client)
            .searchApps(named: "pages", storefrontCode: "de", platform: platform, limit: 25)

        #expect(apps.isEmpty)
        #expect(addresses == ["https://itunes.apple.com/search?term=pages&entity=\(entity)&country=de&limit=25"])
    }

    @Test(arguments: [("software", AppPlatform.iphone), ("mac-software", .mac)])
    func knowsMacAppsByTheirKind(kind: String, platform: AppPlatform) async throws {
        let resolver = resolver(answer: """
        {"results": [{"wrapperType": "software", "kind": "\(kind)", "trackId": 1289583905, "trackName": "Pixelmator Pro"}]}
        """)

        let app = try await resolver.resolve(appStoreID: 1_289_583_905, storefrontCode: "us")

        #expect(app.defaultPlatform == platform)
    }

    @Test(arguments: [
        #"{"wrapperType": "artist", "artistType": "Software Artist", "artistName": "Apple", "artistId": 284417353}"#,
        #"{"wrapperType": "collection", "collectionType": "Album", "collectionName": "Album", "collectionId": 1440857781}"#,
        #"{"wrapperType": "track", "kind": "song", "trackName": "Song", "trackId": 1440857782}"#,
    ])
    func anIDOfADeveloperOrAnAlbumIsNoApp(record: String) async throws {
        let resolver = resolver(answer: #"{"results": [\#(record)]}"#)

        await #expect(throws: OpenASOError.appNotFound) {
            try await resolver.resolve(appStoreID: 1_440_857_781, storefrontCode: "us")
        }
    }

    private func resolver(answer: String) -> DefaultAppResolver {
        DefaultAppResolver(httpClient: MockHTTPClient { request in
            (Data(answer.utf8), makeHTTPURLResponse(url: try #require(request.url), statusCode: 200))
        })
    }
}
