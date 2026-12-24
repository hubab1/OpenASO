import Foundation

/// An app that the daily refresh could not fully update, and why.
struct FailedAppRefresh: Codable, Hashable, Sendable {
    /// What another try has to load.
    struct Parts: Codable, Hashable, Sendable {
        /// The keywords without a new rank.
        var keywordIDs: Set<String> = []
        /// Without new ratings or reviews. Empty together with `includesRatings` stands for the countries of the app.
        var ratingsCountries: Set<String> = []
        var includesRatings = false
        /// Name, icon, price and other facts from the App Store.
        var includesInformation = false

        var isEmpty: Bool { keywordIDs.isEmpty && !includesRatings && !includesInformation }
    }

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
    /// Nil stands for everything.
    var parts: Parts?

    init(appStoreID: Int64, name: String, error: OpenASOError, parts: Parts? = nil) {
        self.appStoreID = appStoreID
        self.name = name
        self.parts = parts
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
    /// - Parameter metadata: Nil when the App Store information was not refreshed.
    init?(
        app: AppDetailRefreshAppSnapshot,
        metadata: Result<AppMetadataRefreshResult, OpenASOError>?,
        detail: Result<AppDetailRefreshResult, OpenASOError>
    ) {
        var parts = Parts(includesInformation: metadata?.refreshError != nil)
        let detailError: OpenASOError?
        var hasUnknownParts = false
        switch detail {
        case .success(let result):
            let keywordErrors = result.keywordOutcomes.filter(\.failed)
            let ratingsErrors = result.ratingOutcomes.failures + result.reviewOutcomes.failures
            // Without any outcome the refresh of the whole app failed.
            let didRun = !result.keywordOutcomes.isEmpty || !result.ratingOutcomes.isEmpty || !result.reviewOutcomes.isEmpty
            detailError = didRun ? keywordErrors.first?.error ?? ratingsErrors.first?.error : result.firstError
            hasUnknownParts = !didRun && detailError != nil
            parts.keywordIDs = Set(keywordErrors.map(\.trackIdentityKey))
            parts.includesRatings = !ratingsErrors.isEmpty
            parts.ratingsCountries = Set(ratingsErrors.map(\.country))
                .filter { StorefrontCatalog.definitionsByCode[$0] != nil }
        case .failure(let error):
            detailError = error
            hasUnknownParts = true
        }
        guard let error = detailError ?? metadata?.refreshError else { return nil }
        self.init(appStoreID: app.appStoreID, name: app.name, error: error, parts: hasUnknownParts ? nil : parts)
    }

    /// What is left after somebody has refreshed the app. Nil when nothing is.
    func updated(by result: AppDetailRefreshResult, of request: AppDetailRefreshRequest) -> FailedAppRefresh? {
        guard var parts else {
            let coversAll = request.refreshRatings && request.refreshReviews
            return coversAll && result.firstError == nil ? nil : self
        }
        parts.keywordIDs.subtract(result.keywordOutcomes.filter { !$0.failed }.map(\.trackIdentityKey))
        if request.refreshRatings || request.refreshReviews {
            let failures = Set((result.ratingOutcomes.failures + result.reviewOutcomes.failures).map(\.country))
            let checked = Set(result.ratingOutcomes.map(\.storefront) + result.reviewOutcomes.map(\.storefront))
            parts.ratingsCountries.subtract(checked.subtracting(failures))
            parts.includesRatings = !failures.isEmpty || !parts.ratingsCountries.isEmpty
        }
        return with(parts)
    }

    /// What is left after the App Store information was refreshed.
    func updatedInformation() -> FailedAppRefresh? {
        guard var parts else { return self }
        parts.includesInformation = false
        return with(parts)
    }

    /// What is left when a person closes the line on one page. Nil when that was all.
    func closed(on page: AppDetailWorkspaceView) -> FailedAppRefresh? {
        guard var parts else { return nil }
        switch page {
        case .keywords:
            parts.keywordIDs = []
            parts.includesInformation = false
        case .ratings:
            parts.includesRatings = false
            parts.ratingsCountries = []
        }
        return with(parts)
    }

    private func with(_ parts: Parts) -> FailedAppRefresh? {
        var failure = self
        failure.parts = parts
        return parts.isEmpty ? nil : failure
    }
}

extension KeywordBackgroundRefreshOutcome {
    /// A keyword that was deleted in the meantime is no failure.
    var failed: Bool { error != nil && error != .appNotFound }
}

private struct RatingsFailure {
    let country: String
    let error: OpenASOError
}

/// An app that isn't sold in a country is no failure either.
private extension [AppStorefrontRatingRefreshOutcome] {
    var failures: [RatingsFailure] {
        compactMap { outcome in
            outcome.error.flatMap { $0 == .appNotFound ? nil : RatingsFailure(country: outcome.storefront, error: $0) }
        }
    }
}

private extension [AppStorefrontReviewRefreshOutcome] {
    var failures: [RatingsFailure] {
        compactMap { outcome in
            outcome.error.flatMap { $0 == .appNotFound ? nil : RatingsFailure(country: outcome.storefront, error: $0) }
        }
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
