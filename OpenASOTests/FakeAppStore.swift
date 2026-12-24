import Foundation
@testable import OpenASO

/// Answers rating lookups, review feeds and searches like Apple, and counts them.
actor FakeAppStore: HTTPClient {
    /// The number of ratings by country and app. The app is not sold in the other countries.
    private var ratings: [String: [Int64: Int]]
    /// The number of public reviews by country and app. The newest one has the highest number.
    private var reviews: [String: [Int64: Int]]
    private var failingCountries: Set<String> = []
    /// Fails the download of a country at this page.
    private var failingReviewPages: [String: Int] = [:]
    private var isOffline = false
    /// Every lookup from this one on waits for `resume`.
    private var pausesAfterLookups: Int?
    private var paused: [CheckedContinuation<Void, Never>] = []

    /// The country of every lookup, in order.
    private(set) var lookups: [String] = []
    private(set) var lookupSizes: [Int] = []
    /// "us 1 page 2" for every page of reviews, in order.
    private(set) var reviewPages: [String] = []
    private(set) var searchCount = 0
    private(set) var requestCount = 0

    init(ratings: [String: [Int64: Int]] = [:], reviews: [String: [Int64: Int]] = [:]) {
        self.ratings = ratings
        self.reviews = reviews
    }

    func setRatings(_ count: Int?, of appStoreID: Int64, in country: String) {
        ratings[country, default: [:]][appStoreID] = count
    }

    func setReviews(_ count: Int, of appStoreID: Int64, in country: String) {
        reviews[country, default: [:]][appStoreID] = count
    }

    func fail(countries: Set<String> = [], reviewPages: [String: Int] = [:], isOffline: Bool = false) {
        failingCountries = countries
        failingReviewPages = reviewPages
        self.isOffline = isOffline
    }

    func pause(afterLookups count: Int) { pausesAfterLookups = count }

    func resume() {
        pausesAfterLookups = nil
        resumePaused()
    }

    /// Answers the lookups that wait. Later ones can wait again.
    func resumePaused() {
        paused.forEach { $0.resume() }
        paused = []
    }

    func resetCounts() {
        lookups = []
        lookupSizes = []
        reviewPages = []
        searchCount = 0
        requestCount = 0
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requestCount += 1
        if isOffline { throw URLError(.notConnectedToInternet) }
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        let query = Dictionary(components.queryItems?.map { ($0.name, $0.value ?? "") } ?? []) { first, _ in first }

        if url.path == "/lookup", let country = query["country"]?.lowercased() {
            lookups.append(country)
            let ids = (query["id"] ?? "").split(separator: ",").compactMap { Int64($0) }
            lookupSizes.append(ids.count)
            if let pausesAfterLookups, lookups.count > pausesAfterLookups {
                await withCheckedContinuation { paused.append($0) }
                try Task.checkCancellation()
            }
            guard !failingCountries.contains(country) else { return answer(url, status: 503) }
            let results = ids.compactMap { id in
                ratings[country]?[id].map { ["trackId": id, "userRatingCount": $0, "averageUserRating": 4.5] as [String: Any] }
            }
            return try answer(url, ["resultCount": results.count, "results": results])
        }
        if url.path.contains("/customerreviews/"), let country = query["cc"],
           let match = url.path.firstMatch(of: /page=(\d+)\/id=(\d+)/), let page = Int(match.1), let id = Int64(match.2) {
            reviewPages.append("\(country) \(id) page \(page)")
            guard page <= 10 else { return answer(url, status: 400) }
            guard failingReviewPages[country] != page else { return answer(url, status: 503) }
            return try answer(url, Self.feed(id: id, page: page, count: reviews[country]?[id] ?? 0))
        }
        searchCount += 1
        return try answer(url, ["results": []])
    }

    private func answer(_ url: URL, status: Int) -> (Data, URLResponse) {
        (Data(), makeHTTPURLResponse(url: url, statusCode: status))
    }

    private func answer(_ url: URL, _ object: [String: Any]) throws -> (Data, URLResponse) {
        (try JSONSerialization.data(withJSONObject: object), makeHTTPURLResponse(url: url, statusCode: 200))
    }

    private static func feed(id: Int64, page: Int, count: Int) -> [String: Any] {
        let newest = count - (page - 1) * 50
        let entries = stride(from: newest, to: max(newest - 50, 0), by: -1).map { number in
            [
                "id": ["label": "\(number)"],
                "author": ["name": ["label": "Maya"]],
                "updated": ["label": "2026-05-01T12:00:00-07:00"],
                "im:rating": ["label": "5"],
                "title": ["label": "Great app"],
                "content": ["label": "Works well."],
            ] as [String: Any]
        }
        let lastPage = min((count + 49) / 50, 10)
        let last = count == 0 ? "" : "https://itunes.apple.com/rss/customerreviews/page=\(lastPage)/id=\(id)/sortby=mostrecent/xml"
        var feed: [String: Any] = ["link": [["attributes": ["rel": "last", "href": last]]]]
        if !entries.isEmpty { feed["entry"] = entries }
        return ["feed": feed]
    }
}
