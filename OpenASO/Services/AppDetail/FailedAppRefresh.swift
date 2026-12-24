import Foundation

/// An app that the daily refresh could not fully update, and why.
struct FailedAppRefresh: Codable, Hashable, Sendable {
    enum Reason: String, Codable, Sendable {
        case rateLimited
        case unreachable
        case notFound
        case other
    }

    let appStoreID: Int64
    let name: String
    let reason: Reason
    /// The reason as a full sentence.
    let message: String
    /// The technical text behind it.
    let details: String?

    init(appStoreID: Int64, name: String, error: OpenASOError) {
        self.appStoreID = appStoreID
        self.name = name
        reason = switch error {
        case .rateLimited: .rateLimited
        case .networkUnavailable: .unreachable
        case .appNotFound: .notFound
        default: .other
        }
        let text = Self.text(for: error)
        message = text.message
        details = text.details
    }

    /// Most people can't do anything with a status code alone.
    private static func text(for error: OpenASOError) -> ErrorText {
        let text = error.localizedDescription
        guard text.hasPrefix("HTTP ") else { return ErrorText(error) }
        return ErrorText("Apple didn't answer as expected.", details: text)
    }

    /// Finds out whether a refresh failed for the person who looks at the app.
    ///
    /// A keyword without a popularity value and a country where the app isn't sold are normal. Counting
    /// them would show every refresh as failed.
    init?(
        app: AppDetailRefreshAppSnapshot,
        metadata: Result<AppMetadataRefreshResult, OpenASOError>,
        detail: Result<AppDetailRefreshResult, OpenASOError>
    ) {
        let detailError: OpenASOError?
        switch detail {
        case .success(let result):
            let errors = result.keywordOutcomes.map(\.error)
                + result.ratingOutcomes.map(\.error)
                + result.reviewOutcomes.map(\.error)
            // Without any outcome the refresh of the whole app failed.
            detailError = errors.isEmpty
                ? result.firstError
                : errors.lazy.compactMap(\.self).first { $0 != .appNotFound }
        case .failure(let error):
            detailError = error
        }
        guard let error = detailError ?? metadata.refreshError else { return nil }
        self.init(appStoreID: app.appStoreID, name: app.name, error: error)
    }
}

private extension Result<AppMetadataRefreshResult, OpenASOError> {
    /// Nil when at least one country could be updated.
    var refreshError: OpenASOError? {
        switch self {
        case .success(let result):
            guard result.status == .failed else { return nil }
            let errors = result.storefronts.flatMap { [$0.iTunesLookup.error, $0.appStoreWeb.error] }
                .compactMap(\.self)
            return errors.first { $0 != .appNotFound } ?? errors.first ?? .unexpectedResponse
        case .failure(let error):
            return error
        }
    }
}

private extension AppMetadataRefreshProviderOutcome {
    var error: OpenASOError? {
        guard case .failed(let failure) = self else { return nil }
        return failure.error
    }
}
