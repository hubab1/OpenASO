import Foundation
import SwiftData

private actor AppStoreConnectAppResolutionCache {
    private struct Key: Hashable, Sendable {
        let bundleID: String
        let issuerID: String
        let keyID: String
    }

    private enum Value: Sendable {
        case app(AppStoreConnectApp)
        case notFound
    }

    private struct Entry: Sendable {
        let value: Value
        let expiresAt: Date
    }

    private let timeToLive: TimeInterval = 10 * 60
    private var entries: [Key: Entry] = [:]
    private var inFlightTasks: [Key: Task<Value, any Error>] = [:]

    func resolve(
        bundleID: String,
        credentials: AppStoreConnectCredentials,
        operation: @escaping @Sendable () async throws -> AppStoreConnectApp
    ) async throws -> AppStoreConnectApp {
        let key = Key(
            bundleID: bundleID,
            issuerID: credentials.issuerID,
            keyID: credentials.keyID
        )
        let now = Date()
        if let entry = entries[key], entry.expiresAt > now {
            return try resolvedApp(from: entry.value)
        }
        entries[key] = nil

        let task: Task<Value, any Error>
        if let existingTask = inFlightTasks[key] {
            task = existingTask
        } else {
            task = Task {
                do {
                    return .app(try await operation())
                } catch OpenASOError.appNotFound {
                    return .notFound
                }
            }
            inFlightTasks[key] = task
        }

        do {
            let value = try await task.value
            inFlightTasks[key] = nil
            entries[key] = Entry(value: value, expiresAt: now.addingTimeInterval(timeToLive))
            return try resolvedApp(from: value)
        } catch {
            inFlightTasks[key] = nil
            throw error
        }
    }

    func remember(_ app: AppStoreConnectApp, bundleID: String, credentials: AppStoreConnectCredentials) {
        let key = Key(bundleID: bundleID, issuerID: credentials.issuerID, keyID: credentials.keyID)
        entries[key] = Entry(value: .app(app), expiresAt: Date().addingTimeInterval(timeToLive))
    }

    private func resolvedApp(from value: Value) throws -> AppStoreConnectApp {
        switch value {
        case .app(let app):
            return app
        case .notFound:
            throw OpenASOError.appNotFound
        }
    }
}

@MainActor
final class AppStoreConnectReviewService: Sendable {
    nonisolated private let httpClient: HTTPClient
    nonisolated private let appResolutionCache = AppStoreConnectAppResolutionCache()
    private let credentialStore: AppStoreConnectCredentialStore
    nonisolated(unsafe) let defaults: UserDefaults

    init(
        httpClient: HTTPClient, credentialStore: AppStoreConnectCredentialStore, defaults: UserDefaults = .openASOShared
    ) {
        self.httpClient = httpClient
        self.defaults = defaults
        self.credentialStore = credentialStore
    }

    func validateCredentials(_ credentials: AppStoreConnectCredentials) async throws {
        var components = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/apps")!
        components.queryItems = [URLQueryItem(name: "limit", value: "1")]
        var request = try Self.authorizedRequest(url: try Self.url(from: components), credentials: credentials)
        request.timeoutInterval = 20
        _ = try await validatedData(for: request, using: httpClient)
    }

    func resolveApp(bundleID: String) async throws -> AppStoreConnectApp {
        try await cachedApp(bundleID: bundleID, credentials: credentialStore.credentials)
    }

    nonisolated
    func resolveApp(bundleID: String, using credentials: AppStoreConnectCredentials) async throws -> AppStoreConnectApp {
        try await cachedApp(bundleID: bundleID, credentials: credentials)
    }

    nonisolated private func cachedApp(
        bundleID: String,
        credentials: AppStoreConnectCredentials
    ) async throws -> AppStoreConnectApp {
        let normalizedBundleID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await appResolutionCache.resolve(
            bundleID: normalizedBundleID,
            credentials: credentials
        ) {
            do {
                let app = try await Self.resolveApp(
                    bundleID: normalizedBundleID,
                    credentials: credentials,
                    httpClient: self.httpClient
                )
                await self.credentialStore.recordCheck(SavedKeyCheck(date: .now), of: credentials)
                return app
            } catch {
                await self.recordFailure(error, of: credentials)
                throw error
            }
        }
    }

    private func recordFailure(_ error: any Error, of credentials: AppStoreConnectCredentials) {
        // Apple accepted the key, but the app belongs to somebody else.
        let check = OpenASOError.map(error) == .appNotFound
            ? SavedKeyCheck(date: .now)
            : KeyCheckProblem.appStoreConnect(error, credentials: credentials).savedCheck(at: .now)
        if let check { credentialStore.recordCheck(check, of: credentials) }
    }

    nonisolated
    func fetchReviewPages(
        appStoreConnectAppID: String,
        appStoreID: Int64,
        credentials: AppStoreConnectCredentials,
        handlePage: ([AppStorefrontReviewResult]) async throws -> Bool
    ) async throws -> Int {
        try await Self.fetchReviewPages(
            appStoreConnectAppID: appStoreConnectAppID,
            appStoreID: appStoreID,
            credentials: credentials,
            httpClient: httpClient,
            handlePage: handlePage
        )
    }

    /// All apps that the key can see, with one request for every 200 of them.
    nonisolated func fetchApps(using credentials: AppStoreConnectCredentials) async throws -> [AppStoreConnectApp] {
        var components = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/apps")!
        components.queryItems = [
            URLQueryItem(name: "fields[apps]", value: "bundleId"),
            URLQueryItem(name: "limit", value: "200")
        ]
        var apps: [AppStoreConnectApp] = []
        var nextURL: URL? = try Self.url(from: components)
        while let url = nextURL {
            var request = try Self.authorizedRequest(url: url, credentials: credentials)
            request.timeoutInterval = 20
            let page = try Self.decode(
                AppStoreConnectAppsResponse.self, from: try await validatedData(for: request, using: httpClient)
            )
            apps += page.data
            nextURL = page.links?.next.flatMap(URL.init(string:))
        }
        // Then nobody has to ask for each of them again.
        for app in apps {
            guard let bundleID = app.bundleID else { continue }
            await appResolutionCache.remember(app, bundleID: bundleID, credentials: credentials)
        }
        return apps
    }

    /// Sends the answer to Apple, stores it and returns the review with it. Nil
    /// when the review was deleted in the meantime.
    func reply(
        to review: AppStoreReviewValue, body: String, in modelStore: BackgroundModelStore
    ) async throws -> AppStoreReviewValue? {
        guard let ascReviewID = review.ascReviewID else {
            throw OpenASOError.providerUnavailable("This review is not available through App Store Connect.")
        }

        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else {
            throw OpenASOError.providerUnavailable("Enter a reply before sending.")
        }

        let response = try await Self.postResponse(
            reviewID: ascReviewID,
            body: trimmedBody,
            credentials: credentialStore.credentials,
            httpClient: httpClient
        )
        let reviewKey = review.reviewKey
        return try await modelStore.write { modelContext in
            guard let review = try AppStorefrontReview.fetch(reviewKey: reviewKey, in: modelContext) else { return nil }
            review.developerResponseID = response.id
            review.developerResponseBody = response.body.isEmpty ? trimmedBody : response.body
            review.developerResponseState = response.state
            review.developerResponseModifiedAt = response.lastModifiedDate
            return AppStoreReviewValue(review)
        }
    }

    func makeReplyRequest(reviewID: String, body: String, credentials: AppStoreConnectCredentials) throws -> URLRequest {
        try Self.makeReplyRequest(reviewID: reviewID, body: body, credentials: credentials)
    }

    nonisolated private static func makeReplyRequest(
        reviewID: String,
        body: String,
        credentials: AppStoreConnectCredentials
    ) throws -> URLRequest {
        var request = try authorizedRequest(
            url: URL(string: "https://api.appstoreconnect.apple.com/v1/customerReviewResponses")!,
            credentials: credentials
        )
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(AppStoreConnectCreateResponseRequest(reviewID: reviewID, body: body))
        return request
    }

    nonisolated func decodeReviews(data: Data, appStoreID: Int64) throws -> [AppStorefrontReviewResult] {
        try Self.decodeReviews(data: data, appStoreID: appStoreID)
    }

    nonisolated private static func decodeReviews(data: Data, appStoreID: Int64) throws -> [AppStorefrontReviewResult] {
        try decodeReviewPage(data: data, appStoreID: appStoreID).reviews
    }

    nonisolated private static func decodeReviewPage(data: Data, appStoreID: Int64) throws -> AppStoreConnectReviewPage {
        let payload = try Self.decode(AppStoreConnectReviewsResponse.self, from: data)
        let responsesByReviewID = payload.responsesByReviewID
        let reviews: [AppStorefrontReviewResult] = payload.data.compactMap { review in
            guard let rating = review.attributes.rating else { return nil }
            let response = responsesByReviewID[review.id]
            return AppStorefrontReviewResult(
                appStoreID: appStoreID,
                storefront: StorefrontCatalog.normalizedStorefrontCode(review.attributes.territory),
                reviewID: review.id,
                reviewerName: review.attributes.reviewerNickname ?? "App Store User",
                title: review.attributes.title ?? "Review",
                content: review.attributes.body ?? "",
                rating: rating,
                reviewedAt: review.attributes.createdDate ?? .now,
                version: review.attributes.appVersionString,
                source: .appStoreConnect,
                observedAt: .now,
                ascReviewID: review.id,
                developerResponseID: response?.id,
                developerResponseBody: response?.attributes.responseBody,
                developerResponseState: response?.attributes.state,
                developerResponseModifiedAt: response?.attributes.lastModifiedDate
            )
        }
        return AppStoreConnectReviewPage(
            reviews: reviews,
            nextURL: payload.links?.next.flatMap(URL.init(string:))
        )
    }

    nonisolated private static func resolveApp(
        bundleID: String,
        credentials: AppStoreConnectCredentials,
        httpClient: HTTPClient
    ) async throws -> AppStoreConnectApp {
        guard credentials.isComplete else {
            throw OpenASOError.providerUnavailable("Enter App Store Connect issuer ID, key ID, and private key.")
        }

        var components = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/apps")!
        components.queryItems = [
            URLQueryItem(name: "filter[bundleId]", value: bundleID),
            URLQueryItem(name: "limit", value: "200")
        ]
        var request = try authorizedRequest(url: try url(from: components), credentials: credentials)
        request.timeoutInterval = 20

        let data = try await validatedData(for: request, using: httpClient)
        let response = try Self.decode(AppStoreConnectAppsResponse.self, from: data)
        // Apple also sends apps whose bundle ID only starts with this one.
        guard let app = response.data.first(where: { $0.bundleID == nil || $0.bundleID == bundleID }) else {
            throw OpenASOError.appNotFound
        }
        return app
    }

    nonisolated private static func fetchReviewPages(
        appStoreConnectAppID: String,
        appStoreID: Int64,
        credentials: AppStoreConnectCredentials,
        httpClient: HTTPClient,
        handlePage: ([AppStorefrontReviewResult]) async throws -> Bool
    ) async throws -> Int {
        var nextURL: URL? = try makeReviewsURL(appStoreConnectAppID: appStoreConnectAppID)
        var seenReviewIDs = Set<String>()
        var fetchedCount = 0

        while let url = nextURL {
            let page = try await fetchReviewPage(
                url: url,
                appStoreID: appStoreID,
                credentials: credentials,
                httpClient: httpClient
            )
            let newReviews = page.reviews.filter { review in
                seenReviewIDs.insert(review.reviewID).inserted
            }
            guard !newReviews.isEmpty else {
                break
            }

            fetchedCount += newReviews.count
            let shouldContinue = try await handlePage(newReviews)
            guard shouldContinue else {
                break
            }
            nextURL = page.nextURL
        }

        return fetchedCount
    }

    /// The newest 200 reviews with some ratings that have a public reply, or that have none.
    nonisolated func fetchNewestReviews(
        appStoreConnectAppID: String,
        appStoreID: Int64,
        ratings: Set<Int>,
        hasPublicReply: Bool,
        credentials: AppStoreConnectCredentials
    ) async throws -> [AppStorefrontReviewResult] {
        let url = try Self.makeReviewsURL(appStoreConnectAppID: appStoreConnectAppID, filters: [
            URLQueryItem(name: "filter[rating]", value: ratings.sorted().map(String.init).joined(separator: ",")),
            URLQueryItem(name: "exists[publishedResponse]", value: String(hasPublicReply))
        ])
        return try await Self.fetchReviewPage(
            url: url, appStoreID: appStoreID, credentials: credentials, httpClient: httpClient
        ).reviews
    }

    nonisolated func fetchReview(
        id: String, appStoreID: Int64, credentials: AppStoreConnectCredentials
    ) async throws -> AppStorefrontReviewResult {
        var components = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/customerReviews/\(id)")!
        components.queryItems = [URLQueryItem(name: "include", value: "response")]
        let page = try await Self.fetchReviewPage(
            url: try Self.url(from: components), appStoreID: appStoreID, credentials: credentials, httpClient: httpClient
        )
        guard let review = page.reviews.first else { throw OpenASOError.unexpectedResponse }
        return review
    }

    nonisolated private static func makeReviewsURL(
        appStoreConnectAppID: String, filters: [URLQueryItem] = []
    ) throws -> URL {
        var components = URLComponents(string: "https://api.appstoreconnect.apple.com/v1/apps/\(appStoreConnectAppID)/customerReviews")!
        components.queryItems = [
            URLQueryItem(name: "include", value: "response"),
            URLQueryItem(name: "sort", value: "-createdDate"),
            URLQueryItem(name: "limit", value: "200")
        ] + filters
        return try url(from: components)
    }

    nonisolated private static func fetchReviewPage(
        url: URL,
        appStoreID: Int64,
        credentials: AppStoreConnectCredentials,
        httpClient: HTTPClient
    ) async throws -> AppStoreConnectReviewPage {
        var request = try authorizedRequest(url: url, credentials: credentials)
        request.timeoutInterval = 20

        let data: Data
        do {
            data = try await validatedData(for: request, using: httpClient)
        } catch let error as OpenASOError {
            throw forReviews(error)
        }
        return try Self.decodeReviewPage(data: data, appStoreID: appStoreID)
    }

    /// The key can find the app, so a refusal here is about reviews.
    nonisolated private static func forReviews(_ error: OpenASOError) -> OpenASOError {
        guard case .unexpectedResponse(let text) = error, let details = text.details, details.hasPrefix("HTTP 403") else {
            return error
        }
        return .unexpectedResponse(ErrorText(
            "Your App Store Connect key isn't allowed to read reviews. "
                + "Create one with the role Customer Support and add it in Settings.",
            details: details
        ))
    }

    nonisolated private static func postResponse(
        reviewID: String,
        body: String,
        credentials: AppStoreConnectCredentials,
        httpClient: HTTPClient
    ) async throws -> AppStoreConnectReviewResponseValue {
        let request = try makeReplyRequest(reviewID: reviewID, body: body, credentials: credentials)
        let data = try await validatedData(for: request, using: httpClient)
        let payload = try Self.decode(AppStoreConnectReviewResponseEnvelope.self, from: data)
        return AppStoreConnectReviewResponseValue(
            id: payload.data.id,
            body: payload.data.attributes.responseBody ?? body,
            state: payload.data.attributes.state,
            lastModifiedDate: payload.data.attributes.lastModifiedDate ?? .now
        )
    }

    nonisolated private static func authorizedRequest(url: URL, credentials: AppStoreConnectCredentials) throws -> URLRequest {
        guard credentials.isComplete else {
            throw OpenASOError.providerUnavailable("Enter App Store Connect issuer ID, key ID, and private key.")
        }

        let token = try AppStoreConnectJWT(
            issuerID: credentials.trimmed.issuerID,
            keyID: credentials.trimmed.keyID,
            privateKey: credentials.trimmed.privateKey
        ).signed()
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    nonisolated private static func url(from components: URLComponents) throws -> URL {
        guard let url = components.url else {
            throw OpenASOError.unexpectedResponse
        }
        return url
    }

    nonisolated private static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        try makeDecoder().decode(type, from: data)
    }

    nonisolated private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
