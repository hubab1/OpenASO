import CryptoKit
import Foundation
import SwiftData
@testable import OpenASO

/// An App Store Connect account that exists only in the tests.
actor FakeAppStoreConnect: HTTPClient {
    struct Review: Sendable {
        var id: String
        var appID = "1"
        var rating = 4
        var title = "Good app"
        var text = "Useful for my team."
        var reviewer = "Reviewer"
        var territory = "USA"
        var date = "2026-05-01T12:00:00Z"
        var reply: Reply?
    }

    struct Reply: Sendable {
        var state = "PUBLISHED"
        var text = "Thanks."
    }

    /// Bundle IDs by the App Store IDs of the apps.
    private var apps: [String: String]
    /// The newest first.
    private var reviews: [Review]
    private let pageSize: Int
    /// Answers with a status for requests whose URL contains the text.
    private var failures: [(text: String, status: Int, after: Int)] = []
    private(set) var requests: [String] = []

    init(apps: [String: String] = ["1": "com.example.one"], reviews: [Review] = [], pageSize: Int = 200) {
        self.apps = apps
        self.reviews = reviews
        self.pageSize = pageSize
    }

    func set(_ reviews: [Review]) { self.reviews = reviews }

    /// - Parameter count: How many of these requests work before that.
    func fail(_ text: String, status: Int, after count: Int = 0) { failures.append((text, status, count)) }

    func repair() { failures = [] }

    func clearRequests() { requests = [] }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url!
        requests.append(url.path + (url.query(percentEncoded: false).map { "?\($0)" } ?? ""))
        try Task.checkCancellation()

        for index in failures.indices where url.absoluteString.contains(failures[index].text) {
            if failures[index].after == 0 { return answer(url, ["errors": []], status: failures[index].status) }
            failures[index].after -= 1
        }
        guard url.host() == "api.appstoreconnect.apple.com" else { return answer(url, ["feed": [String: Any]()]) }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        let parts = url.path.split(separator: "/").map(String.init)

        if parts == ["v1", "apps"] {
            let found = apps.sorted { $0.key < $1.key }.filter { value("filter[bundleId]") == nil || $0.value == value("filter[bundleId]") }
            return answer(url, ["data": found.map { ["id": $0.key, "attributes": ["bundleId": $0.value]] as [String: Any] }])
        }
        if parts.count == 3, parts[1] == "customerReviews" {
            guard let review = reviews.first(where: { $0.id == parts[2] }) else { return answer(url, ["errors": []], status: 404) }
            return answer(url, ["data": json(review), "included": included([review])])
        }
        let ratings = value("filter[rating]")?.split(separator: ",").compactMap { Int($0) }
        let hasPublicReply = value("exists[publishedResponse]").map { $0 == "true" }
        let matching = reviews.filter { review in
            review.appID == parts[2]
                && ratings?.contains(review.rating) != false
                && (hasPublicReply == nil || hasPublicReply == (review.reply?.state == "PUBLISHED"))
        }
        let start = value("cursor").flatMap(Int.init) ?? 0
        let page = Array(matching.dropFirst(start).prefix(pageSize))
        var result: [String: Any] = ["data": page.map(json), "included": included(page)]
        if start + pageSize < matching.count {
            result["links"] = ["next": "https://api.appstoreconnect.apple.com\(url.path)?cursor=\(start + pageSize)"]
        }
        return answer(url, result)
    }

    private func json(_ review: Review) -> [String: Any] {
        var json: [String: Any] = ["id": review.id, "attributes": [
            "rating": review.rating, "title": review.title, "body": review.text, "reviewerNickname": review.reviewer,
            "territory": review.territory, "createdDate": review.date
        ] as [String: Any]]
        // Apple names the reply here and only links back to the review.
        if review.reply != nil { json["relationships"] = ["response": ["data": ["id": "reply-\(review.id)"]]] }
        return json
    }

    private func included(_ reviews: [Review]) -> [[String: Any]] {
        reviews.compactMap { review in
            review.reply.map { reply in
                ["type": "customerReviewResponses", "id": "reply-\(review.id)", "attributes": [
                    "responseBody": reply.text, "state": reply.state, "lastModifiedDate": "2026-05-02T12:00:00Z"
                ]]
            }
        }
    }

    private func answer(_ url: URL, _ json: [String: Any], status: Int = 200) -> (Data, URLResponse) {
        (try! JSONSerialization.data(withJSONObject: json), makeHTTPURLResponse(url: url, statusCode: status))
    }
}

/// An empty database with some apps in the sidebar, and a made-up key.
@MainActor
struct OwnReviewFixture {
    static let credentials = AppStoreConnectCredentials(
        issuerID: "issuer", keyID: "key", privateKey: P256.Signing.PrivateKey().pemRepresentation
    )

    let account: FakeAppStoreConnect
    let container: ModelContainer
    let modelStore: BackgroundModelStore
    let services: AppServices

    init(account: FakeAppStoreConnect, apps: [(id: Int64, bundleID: String?)] = [(1, "com.example.one")]) throws {
        self.account = account
        container = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        let context = ModelContext(container)
        for (index, app) in apps.enumerated() {
            context.insert(TrackedApp(
                appStoreID: app.id, bundleID: app.bundleID, name: "App \(app.id)", sellerName: nil,
                defaultPlatform: .iphone, sidebarSortOrder: index
            ))
        }
        try context.save()
        services = AppServices.mocked(httpClient: account, modelContainer: container)
        modelStore = services.backgroundModelStore!
    }

    @discardableResult
    func refresh() async throws -> AppStoreConnectReviewService.RefreshCounts {
        try await services.appStoreConnectReviewService.refreshReviews(
            appStoreConnectAppID: "1", appStoreID: 1, credentials: Self.credentials, in: modelStore
        ) { try $0.fetch(FetchDescriptor<StoreApp>(predicate: #Predicate { $0.appStoreID == 1 })).first! }
    }

    func reviews() throws -> [AppStoreReviewValue] {
        try Self.reviews(in: container)
    }

    static func reviews(in container: ModelContainer) throws -> [AppStoreReviewValue] {
        try ModelContext(container)
            .fetch(FetchDescriptor<AppStorefrontReview>(sortBy: [SortDescriptor(\.reviewKey)]))
            .map(AppStoreReviewValue.init)
    }
}

extension AppStorefrontReview {
    /// A review as the public App Store or App Store Connect delivers it.
    static func sample(
        _ id: String,
        appStoreID: Int64 = 1,
        country: String = "us",
        reviewer: String = "Reviewer",
        title: String = "Good app",
        text: String = "Useful for my team.",
        date: String = "2026-05-01T12:00:00Z",
        source: AppStorefrontReviewSource = .iTunesCustomerReviewsRSS
    ) -> AppStorefrontReview {
        let review = AppStorefrontReview(
            appStoreID: appStoreID, storefront: country, reviewID: id, reviewerName: reviewer, title: title,
            content: text, rating: 4, reviewedAt: try! Date(date, strategy: .iso8601), source: source
        )
        if source == .appStoreConnect { review.ascReviewID = id }
        return review
    }
}
