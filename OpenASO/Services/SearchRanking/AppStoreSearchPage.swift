import Foundation

/// What the App Store's search page shows for one keyword, in the order a
/// person sees it.
enum AppStoreSearchPage {
    /// All results.
    case complete([SearchRankingItem])
    /// The first 10 to 12 apps. The page does not tell which apps follow.
    case firstApps([SearchRankingItem])
    /// All results, most of them named only by their IDs.
    case appStoreIDs([Int64])

    static func parse(
        _ data: Data,
        request: ValidatedSearchRankingRequest
    ) throws -> AppStoreSearchPage {
        let page = try payload(in: data, for: request)
        let apps = try apps(on: page, platform: request.platform)
        if apps.count >= request.limit {
            return .complete(Array(apps.prefix(request.limit)))
        }

        switch page.nextPage {
        case .nothing:
            return .complete(apps)
        case .results(let references):
            let shownIDs = apps.map(\.appStoreID)
            // The apps on the page are right even if the list of the others
            // can't be used.
            guard let allIDs = appStoreIDs(shown: shownIDs, references: references) else {
                return .firstApps(apps)
            }
            return allIDs.count == shownIDs.count
                ? .complete(apps)
                : .appStoreIDs(Array(allIDs.prefix(request.limit)))
        case .unknown:
            return .firstApps(apps)
        }
    }

    private static func payload(
        in data: Data,
        for request: ValidatedSearchRankingRequest
    ) throws -> SearchResultsPagePayload {
        guard let html = String(data: data, encoding: .utf8) else {
            throw SearchRankingProviderError.responseFailure(.decodingFailed)
        }

        let serializedMatches = serializedServerDataMatches(in: html)
        guard !serializedMatches.isEmpty else {
            throw SearchRankingProviderError.responseFailure(.serializedServerDataMissing)
        }
        guard serializedMatches.count == 1 else {
            throw SearchRankingProviderError.responseFailure(.pageShapeChanged)
        }

        let jsonData = Data(htmlDecoded(serializedMatches[0]).utf8)
        let envelope: SearchResultsEnvelope
        do {
            envelope = try JSONDecoder().decode(SearchResultsEnvelope.self, from: jsonData)
        } catch {
            throw SearchRankingProviderError.responseFailure(.decodingFailed)
        }

        let matchingEntries = envelope.data.filter { entry in
            entry.intent?.kind == "SearchResultsPageIntent"
                && entry.intent?.term == request.keyword
                && entry.intent?.storefront.lowercased() == request.storefrontCode
                && entry.intent?.platform == request.platform.appStorePathComponent
        }
        guard !matchingEntries.isEmpty else {
            throw SearchRankingProviderError.responseFailure(.requestIntentMissing)
        }
        guard matchingEntries.count == 1 else {
            throw SearchRankingProviderError.responseFailure(.requestIntentAmbiguous)
        }
        return matchingEntries[0].page
    }

    private static func apps(
        on page: SearchResultsPagePayload,
        platform: AppPlatform
    ) throws -> [SearchRankingItem] {
        guard page.kind == "SearchResultsPage", let shelves = page.shelves else {
            throw SearchRankingProviderError.responseFailure(.pageShapeChanged)
        }

        let authoritativeShelves = shelves.filter { shelf in
            shelf.id == "SearchResults.shelfId"
                && shelf.kind == "Shelf"
                && shelf.contentType == "searchResult"
        }
        guard !authoritativeShelves.isEmpty else {
            throw SearchRankingProviderError.responseFailure(.authoritativeShelfMissing)
        }
        guard authoritativeShelves.count == 1 else {
            throw SearchRankingProviderError.responseFailure(.authoritativeShelfAmbiguous)
        }
        guard let results = authoritativeShelves[0].items else {
            throw SearchRankingProviderError.responseFailure(.pageShapeChanged)
        }

        var seenAppStoreIDs = Set<Int64>()
        var items: [SearchRankingItem] = []
        for result in results {
            switch result.kind {
            case "AppSearchResult":
                guard result.resultType == "content" else {
                    if result.resultType == "ad" { continue }
                    throw SearchRankingProviderError.responseFailure(.malformedSearchResult)
                }
                fallthrough
            case "AppEventSearchResult":
                if result.kind == "AppEventSearchResult", result.resultType != "appEvent" {
                    throw SearchRankingProviderError.responseFailure(.malformedSearchResult)
                }
                guard let lockup = result.lockup,
                      let appStoreID = lockup.appStoreID,
                      appStoreID > 0 else {
                    throw SearchRankingProviderError.responseFailure(.malformedSearchResult)
                }
                guard seenAppStoreIDs.insert(appStoreID).inserted else { continue }
                guard let name = nonEmpty(lockup.title) else {
                    throw SearchRankingProviderError.responseFailure(.malformedSearchResult)
                }

                let screenshots = screenshotURLs(from: lockup.screenshots)
                items.append(SearchRankingItem(
                    position: items.count + 1,
                    appStoreID: appStoreID,
                    bundleID: nonEmpty(lockup.bundleID),
                    name: name,
                    subtitle: nonEmpty(lockup.developerTagline),
                    sellerName: nonEmpty(lockup.developerName),
                    iconURLString: artworkURLString(from: lockup.icon, width: 100, height: 100),
                    screenshotURLs: screenshots.iphone,
                    ipadScreenshotURLs: screenshots.ipad,
                    ratingCount: ratingCount(from: lockup.ratingCount),
                    averageRating: lockup.rating,
                    platform: platform,
                    hasFullDetails: false
                ))
            case "EditorialSearchResult",
                 "DeveloperSearchResult",
                 "AppBundleSearchResult",
                 "InAppSearchResult",
                 "GroupingSearchResult":
                continue
            default:
                throw SearchRankingProviderError.responseFailure(.malformedSearchResult)
            }
        }
        return items
    }

    /// The IDs of all results in their order, nil when they don't fit the apps
    /// on the page.
    private static func appStoreIDs(
        shown: [Int64],
        references: [SearchResultsReference]
    ) -> [Int64]? {
        var seenIDs = Set<Int64>()
        var ids: [Int64] = []
        for reference in references {
            switch reference.type {
            case "apps":
                guard let id = reference.appStoreID, id > 0 else { return nil }
                if seenIDs.insert(id).inserted { ids.append(id) }
            case "editorial-items", "app-bundles", "in-apps":
                continue
            default:
                return nil
            }
        }
        // Apple names either all apps or only those after the shown ones. With
        // a partial overlap nobody can tell the order.
        if ids.starts(with: shown) { return ids }
        return seenIDs.isDisjoint(with: shown) ? shown + ids : nil
    }

    private static func serializedServerDataMatches(in html: String) -> [String] {
        let pattern = #"<script[^>]*id=["']serialized-server-data["'][^>]*>(.*?)</script>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }

        let fullRange = NSRange(html.startIndex ..< html.endIndex, in: html)
        return regex.matches(in: html, range: fullRange).compactMap { match in
            guard match.numberOfRanges > 1,
                  let captureRange = Range(match.range(at: 1), in: html) else {
                return nil
            }
            return String(html[captureRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func htmlDecoded(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#34;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func screenshotURLs(
        from groups: [SearchResultsLockup.Screenshots]?
    ) -> (iphone: [String], ipad: [String]) {
        var iphone: [String] = []
        var ipad: [String] = []

        for group in groups ?? [] {
            let urls = deduplicated(group.artwork.compactMap {
                artworkURLString(from: $0, width: $0.width, height: $0.height)
            })
            switch group.mediaPlatform?.appPlatform {
            case "phone":
                iphone.append(contentsOf: urls)
            case "pad":
                ipad.append(contentsOf: urls)
            default:
                continue
            }
        }

        return (deduplicated(iphone), deduplicated(ipad))
    }

    private static func artworkURLString(
        from artwork: SearchResultsArtwork?,
        width: Int?,
        height: Int?
    ) -> String? {
        guard let artwork else { return nil }
        if let url = nonEmpty(artwork.url) {
            return url
        }
        guard var template = nonEmpty(artwork.template) else { return nil }

        template = template.replacingOccurrences(of: "{w}", with: String(width ?? artwork.width ?? 100))
        template = template.replacingOccurrences(of: "{h}", with: String(height ?? artwork.height ?? 100))
        template = template.replacingOccurrences(of: "{c}", with: "bb")
        template = template.replacingOccurrences(of: "{f}", with: "jpg")
        return template
    }

    private static func ratingCount(from value: SearchResultsScalar?) -> Int? {
        switch value {
        case .integer(let count):
            count >= 0 ? count : nil
        case .double(let count):
            count.isFinite ? ratingCount(count) : nil
        case .string(let text):
            ratingCount(from: text)
        case nil:
            nil
        }
    }

    /// Reads "384", "3,288" and "274.186" as they are. The short forms "2.7k"
    /// and "6.2M" are rounded, which is close enough to compare apps. The text
    /// is empty for an app without ratings.
    private static func ratingCount(from text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let multiplier: Double
        switch text.last {
        case nil: return 0
        case "k", "K": multiplier = 1_000
        case "m", "M": multiplier = 1_000_000
        default: return Int(text.filter { $0 != "," && $0 != "." }).flatMap { $0 >= 0 ? $0 : nil }
        }
        return Double(text.dropLast().replacingOccurrences(of: ",", with: "."))
            .flatMap { ratingCount($0 * multiplier) }
    }

    private static func ratingCount(_ value: Double) -> Int? {
        value >= 0 ? Int(exactly: value.rounded()) : nil
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func deduplicated(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}

private struct SearchResultsEnvelope: Decodable {
    let data: [SearchResultsEntry]
}

private struct SearchResultsEntry: Decodable {
    let intent: SearchResultsIntent?
    let page: SearchResultsPagePayload

    private enum CodingKeys: String, CodingKey {
        case intent
        case page = "data"
    }
}

private struct SearchResultsIntent: Decodable {
    let term: String
    let storefront: String
    let platform: String
    let kind: String

    private enum CodingKeys: String, CodingKey {
        case term
        case storefront
        case platform
        case kind = "$kind"
    }
}

private struct SearchResultsPagePayload: Decodable {
    /// What the page says about the results after its first apps.
    enum NextPage {
        case nothing
        case results([SearchResultsReference])
        case unknown
    }

    private struct NextPagePayload: Decodable {
        let results: [SearchResultsReference]
    }

    let kind: String?
    let shelves: [SearchResultsShelf]?
    let nextPage: NextPage

    private enum CodingKeys: String, CodingKey {
        case kind = "$kind"
        case shelves
        case nextPage
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(String.self, forKey: .kind)
        shelves = try container.decodeIfPresent([SearchResultsShelf].self, forKey: .shelves)
        if (try? container.decodeNil(forKey: .nextPage)) == true {
            nextPage = .nothing
        } else if let payload = try? container.decode(NextPagePayload.self, forKey: .nextPage) {
            nextPage = .results(payload.results)
        } else {
            nextPage = .unknown
        }
    }
}

private struct SearchResultsReference: Decodable {
    let appStoreID: Int64?
    let type: String

    private enum CodingKeys: String, CodingKey {
        case appStoreID = "id"
        case type
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        type = try container.decode(String.self, forKey: .type)
        if let stringID = try? container.decode(String.self, forKey: .appStoreID) {
            appStoreID = Int64(stringID)
        } else {
            appStoreID = try? container.decode(Int64.self, forKey: .appStoreID)
        }
    }
}

private struct SearchResultsShelf: Decodable {
    let id: String?
    let kind: String?
    let contentType: String?
    let items: [SearchResultsItem]?

    private enum CodingKeys: String, CodingKey {
        case id
        case kind = "$kind"
        case contentType
        case items
    }
}

private struct SearchResultsItem: Decodable {
    let kind: String?
    let resultType: String?
    let lockup: SearchResultsLockup?

    private enum CodingKeys: String, CodingKey {
        case kind = "$kind"
        case resultType
        case lockup
    }
}

private struct SearchResultsLockup: Decodable {
    struct Screenshots: Decodable {
        struct MediaPlatform: Decodable {
            let appPlatform: String?
        }

        let artwork: [SearchResultsArtwork]
        let mediaPlatform: MediaPlatform?
    }

    let appStoreID: Int64?
    let bundleID: String?
    let title: String?
    let developerTagline: String?
    let developerName: String?
    let icon: SearchResultsArtwork?
    let screenshots: [Screenshots]?
    let rating: Double?
    let ratingCount: SearchResultsScalar?

    private enum CodingKeys: String, CodingKey {
        case appStoreID = "adamId"
        case bundleID = "bundleId"
        case title
        case developerTagline
        case developerName
        case icon
        case screenshots
        case rating
        case ratingCount
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let stringID = try? container.decode(String.self, forKey: .appStoreID) {
            appStoreID = Int64(stringID)
        } else {
            appStoreID = try? container.decode(Int64.self, forKey: .appStoreID)
        }
        bundleID = try? container.decode(String.self, forKey: .bundleID)
        title = try? container.decode(String.self, forKey: .title)
        developerTagline = try? container.decode(String.self, forKey: .developerTagline)
        developerName = try? container.decode(String.self, forKey: .developerName)
        icon = try? container.decode(SearchResultsArtwork.self, forKey: .icon)
        screenshots = try? container.decode([Screenshots].self, forKey: .screenshots)
        rating = try? container.decode(Double.self, forKey: .rating)
        ratingCount = try? container.decode(SearchResultsScalar.self, forKey: .ratingCount)
    }
}

private struct SearchResultsArtwork: Decodable {
    let url: String?
    let template: String?
    let width: Int?
    let height: Int?
}

private enum SearchResultsScalar: Decodable {
    case integer(Int)
    case double(Double)
    case string(String)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string(try container.decode(String.self))
        }
    }
}

extension AppPlatform {
    /// The name of the device in the addresses and the data of the App Store's
    /// web pages.
    var appStorePathComponent: String {
        switch self {
        case .iphone: "iphone"
        case .ipad: "ipad"
        case .mac: "mac"
        }
    }
}
