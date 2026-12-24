import Foundation

final class PrimaryFallbackSearchRankingProvider: SearchRankingProvider {
    typealias FallbackPlatformSupport = @Sendable (AppPlatform) -> Bool

    private let primary: any SearchRankingProvider
    private let fallback: any SearchRankingProvider
    private let fallbackSupportsPlatform: FallbackPlatformSupport

    init(
        primary: any SearchRankingProvider,
        fallback: any SearchRankingProvider
    ) {
        self.primary = primary
        self.fallback = fallback
        self.fallbackSupportsPlatform = { platform in
            switch platform {
            case .iphone, .ipad, .mac:
                true
            }
        }
    }

    init(
        primary: any SearchRankingProvider,
        fallback: any SearchRankingProvider,
        fallbackSupportsPlatform: @escaping FallbackPlatformSupport
    ) {
        self.primary = primary
        self.fallback = fallback
        self.fallbackSupportsPlatform = fallbackSupportsPlatform
    }

    func search(
        keyword: String,
        storefrontCode: String,
        platform: AppPlatform,
        limit: Int
    ) async throws -> SearchRankingPage {
        let request = try SearchRankingRequestValidator.validate(
            keyword: keyword,
            storefrontCode: storefrontCode,
            platform: platform,
            limit: limit
        )

        let page: SearchRankingPage
        do {
            try Task.checkCancellation()
            page = try await primary.search(
                keyword: request.keyword,
                storefrontCode: request.storefrontCode,
                platform: request.platform,
                limit: request.limit
            )
        } catch {
            try Task.checkCancellation()
            return try await searchFallback(for: request, after: error)
        }

        guard case .appStoreWebFirst = page.source, page.items.count < request.limit else {
            return page
        }
        return try await addingRest(to: page, for: request)
    }

    private func searchFallback(for request: ValidatedSearchRankingRequest) async throws -> SearchRankingPage {
        try Task.checkCancellation()
        let page = try await fallback.search(
            keyword: request.keyword,
            storefrontCode: request.storefrontCode,
            platform: request.platform,
            limit: request.limit
        )
        try Task.checkCancellation()
        return page
    }

    /// The page can't be used, so all ranks come from the fallback.
    private func searchFallback(
        for request: ValidatedSearchRankingRequest,
        after primaryError: any Error
    ) async throws -> SearchRankingPage {
        if Self.mustPropagate(primaryError) {
            throw primaryError
        }
        guard let primaryContext = Self.fallbackContext(
            for: primaryError,
            provider: .appStoreWeb,
            requiresRecognizedFallbackFailure: true
        ) else {
            throw primaryError
        }
        guard fallbackSupportsPlatform(request.platform) else {
            throw SearchRankingProviderError.fallbackUnavailable(
                platform: request.platform,
                primary: primaryContext
            )
        }

        do {
            let page = try await searchFallback(for: request)
            return SearchRankingPage(
                items: page.items,
                source: page.source,
                fallbackContext: primaryContext
            )
        } catch {
            try Task.checkCancellation()
            if Self.mustPropagate(error) {
                throw error
            }
            throw SearchRankingProviderError.allProvidersFailed(
                primary: primaryContext,
                fallback: Self.fallbackFailure(error)
            )
        }
    }

    /// The page shows only its first apps. The apps after them come from the
    /// fallback in its order.
    private func addingRest(
        to page: SearchRankingPage,
        for request: ValidatedSearchRankingRequest
    ) async throws -> SearchRankingPage {
        do {
            return Self.join(page, rest: try await searchFallback(for: request), limit: request.limit)
        } catch {
            try Task.checkCancellation()
            if Self.isCancellation(error) {
                throw error
            }
            let cause = Self.fallbackFailure(error)
            throw SearchRankingProviderError.restUnavailable(
                firstApps: SearchRankingPage(items: page.items, source: page.source, fallbackContext: cause),
                cause: cause
            )
        }
    }

    /// Puts the apps of the page in front. The fallback knows more about most
    /// of them, only the subtitle is on the page alone.
    private static func join(
        _ page: SearchRankingPage,
        rest: SearchRankingPage,
        limit: Int
    ) -> SearchRankingPage {
        let detailsByID = Dictionary(
            rest.items.map { ($0.appStoreID, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let firstApps = page.items.map { app in
            guard var details = detailsByID[app.appStoreID] else { return app }
            details.subtitle = app.subtitle ?? details.subtitle
            return details
        }

        var seenIDs = Set<Int64>()
        var items = Array(
            (firstApps + rest.items)
                .filter { seenIDs.insert($0.appStoreID).inserted }
                .prefix(limit)
        )
        for index in items.indices {
            items[index].position = index + 1
        }
        return SearchRankingPage(items: items, source: page.source)
    }

    private static func fallbackFailure(_ error: any Error) -> SearchRankingFailureContext {
        fallbackContext(
            for: error,
            provider: .iTunesFallback,
            requiresRecognizedFallbackFailure: false
        ) ?? SearchRankingFailureContext(provider: .iTunesFallback, category: .other)
    }

    private static func isCancellation(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private static func mustPropagate(_ error: any Error) -> Bool {
        if isCancellation(error) {
            return true
        }
        if let urlError = error as? URLError {
            return urlError.code == .timedOut
        }
        if let error = error as? OpenASOError {
            switch error {
            case .emptyQuery, .invalidAppStoreID:
                return true
            case .appNotFound,
                 .networkUnavailable,
                 .rateLimited,
                 .decodingFailed,
                 .unexpectedResponse,
                 .providerUnavailable:
                return false
            }
        }
        if let error = error as? SearchRankingProviderError {
            switch error {
            case .invalidStorefront,
                 .invalidLimit,
                 .fallbackUnavailable,
                 .restUnavailable,
                 .allProvidersFailed:
                return true
            case .httpStatus, .responseFailure:
                return false
            }
        }
        return false
    }

    private static func fallbackContext(
        for error: any Error,
        provider: SearchRankingFailureContext.Provider,
        requiresRecognizedFallbackFailure: Bool
    ) -> SearchRankingFailureContext? {
        let category: SearchRankingFailureCategory
        if let error = error as? URLError {
            category = .transport(code: error.code.rawValue)
        } else if let error = error as? SearchRankingProviderError {
            switch error {
            case .httpStatus(let statusCode):
                category = .httpStatus(statusCode)
            case .responseFailure(let failure):
                category = .response(failure)
            case .invalidStorefront,
                 .invalidLimit,
                 .fallbackUnavailable,
                 .restUnavailable,
                 .allProvidersFailed:
                return nil
            }
        } else if let error = error as? OpenASOError {
            switch error {
            case .appNotFound:
                category = .httpStatus(404)
            case .networkUnavailable:
                category = .transport(code: nil)
            case .rateLimited:
                category = .httpStatus(429)
            case .decodingFailed:
                category = .response(.decodingFailed)
            case .unexpectedResponse:
                category = .response(.nonHTTPResponse)
            case .providerUnavailable:
                category = .provider
            case .emptyQuery, .invalidAppStoreID:
                return nil
            }
        } else {
            guard !requiresRecognizedFallbackFailure else { return nil }
            category = .other
        }

        return SearchRankingFailureContext(provider: provider, category: category)
    }
}
