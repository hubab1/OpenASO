import Foundation
import Synchronization

/// How far the ratings and reviews of one app are loaded.
struct RatingsDownload: Codable, Equatable, Sendable {
    /// The countries whose ratings were looked up at least once, also those
    /// where the app has none or is not sold.
    var checkedCountries: Set<String> = []
    /// The countries whose reviews were loaded, or wait for that.
    var reviews: [String: ReviewDownload] = [:]

    private enum CodingKeys: String, CodingKey {
        case checkedCountries = "c"
        case reviews = "r"
    }
}

extension RatingsDownload {
    /// What is loaded of an app that has stored ratings, but nothing written down.
    ///
    /// Earlier versions looked up every country of a new app. The ratings of a
    /// few countries can also come from the ranking of a keyword, without reviews.
    /// - Parameter ratingCounts: The stored number of ratings of each country.
    init(assumedFrom ratingCounts: [String: Int], allCountries: Set<String>) {
        if ratingCounts.count > allCountries.count / 2 {
            checkedCountries = allCountries
            reviews = ratingCounts.mapValues { ReviewDownload(ratingCount: $0, isUnverified: true) }
        } else {
            checkedCountries = Set(ratingCounts.keys)
        }
    }
}

/// How far the public reviews of an app in one country are loaded.
struct ReviewDownload: Equatable, Sendable {
    static let notStarted = ReviewDownload(nextPage: 1)

    /// How many ratings the app had when its reviews were last loaded. More of
    /// them mean that there can be new reviews.
    var ratingCount = 0
    /// Where the download goes on. Nil when it has reached the last page.
    var nextPage: Int?
    /// Loaded by a version of OpenASO that did not write down whether it reached the last page.
    var isUnverified = false
    /// Whether a refresh left it out, because too many countries had new ratings.
    var isWaiting = false

    /// Whether the newest reviews are there and older ones are not.
    var lacksOlderReviews: Bool { (nextPage ?? 1) > 1 }
}

extension ReviewDownload: Codable {
    private enum CodingKeys: String, CodingKey {
        case ratingCount = "n"
        case nextPage = "p"
        case isUnverified = "u"
        case isWaiting = "w"
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        ratingCount = try values.decode(Int.self, forKey: .ratingCount)
        nextPage = try values.decodeIfPresent(Int.self, forKey: .nextPage)
        isUnverified = try values.decodeIfPresent(Bool.self, forKey: .isUnverified) ?? false
        isWaiting = try values.decodeIfPresent(Bool.self, forKey: .isWaiting) ?? false
    }

    /// Leaves out what is not the case, because an app can have 174 countries.
    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(ratingCount, forKey: .ratingCount)
        try values.encodeIfPresent(nextPage, forKey: .nextPage)
        if isUnverified { try values.encode(true, forKey: .isUnverified) }
        if isWaiting { try values.encode(true, forKey: .isWaiting) }
    }
}

/// Keeps the downloads of all apps in the settings, a few kilobytes for each app.
final class RatingsDownloadLog: Sendable {
    /// The settings are safe to use on any thread. The lock keeps two changes apart.
    private nonisolated(unsafe) let defaults: UserDefaults
    private let listeners = Mutex<[UUID: AsyncStream<Void>.Continuation]>([:])

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Yields after a change of any app. Changes that nobody took yet count as one.
    func changes() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let id = UUID()
            listeners.withLock { $0[id] = continuation }
            continuation.onTermination = { [weak self] _ in self?.listeners.withLock { $0[id] = nil } }
        }
    }

    /// Nil for an app that no refresh has written down yet.
    func download(of appStoreID: Int64) -> RatingsDownload? {
        defaults.data(forKey: Self.key(appStoreID)).flatMap { try? JSONDecoder().decode(RatingsDownload.self, from: $0) }
    }

    /// The same for the user interface, which must not wait for it.
    @concurrent
    func readDownload(of appStoreID: Int64) async -> RatingsDownload? {
        download(of: appStoreID)
    }

    /// Reads the newest value first, because the background refresh is a process of its own.
    func update(_ appStoreID: Int64, _ change: (inout RatingsDownload) -> Void) {
        listeners.withLock { listeners in
            let before = download(of: appStoreID)
            var download = before ?? RatingsDownload()
            change(&download)
            guard download != before, let data = try? JSONEncoder().encode(download) else { return }
            defaults.set(data, forKey: Self.key(appStoreID))
            listeners.values.forEach { $0.yield() }
        }
    }

    func updateReviews(_ appStoreID: Int64, in storefront: String, _ change: (inout ReviewDownload) -> Void) {
        update(appStoreID) { change(&$0.reviews[storefront, default: .notStarted]) }
    }

    /// Writes down what was stored without a log.
    /// - Parameter ratingCounts: The stored number of ratings of each country, by app.
    func prepare(_ appStoreIDs: [Int64], ratingCounts: [Int64: [String: Int]], allCountries: Set<String>) {
        for appStoreID in appStoreIDs {
            let counts = ratingCounts[appStoreID] ?? [:]
            let download = download(of: appStoreID)
            if download == nil {
                update(appStoreID) { $0 = RatingsDownload(assumedFrom: counts, allCountries: allCountries) }
            } else if counts.isEmpty, download?.reviews.isEmpty == false {
                // The app was deleted and added again.
                update(appStoreID) { $0 = RatingsDownload() }
            }
        }
    }

    private static func key(_ appStoreID: Int64) -> String { "ratingsDownload.\(appStoreID)" }
}
