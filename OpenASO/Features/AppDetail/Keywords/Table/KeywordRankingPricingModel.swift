import Observation

/// The prices of all apps in a ranking list, in the country of the list.
@Observable
@MainActor
final class KeywordRankingPricingModel {
    struct RequestID: Equatable, Hashable {
        let appStoreIDs: [Int64]
        let storefrontCode: String
        let platform: AppPlatform
        let retryToken: Int
    }

    private(set) var pricesByAppStoreID: [Int64: RankedAppPriceResult] = [:]
    private(set) var isLoading = false
    private(set) var error: ErrorText?
    @ObservationIgnored private var requestGeneration = 0

    func load(
        request: RequestID,
        using service: RankedAppPricingService
    ) async {
        requestGeneration &+= 1
        let generation = requestGeneration
        error = nil

        guard !request.appStoreIDs.isEmpty else {
            pricesByAppStoreID = [:]
            isLoading = false
            return
        }

        isLoading = true
        let result: Result<[RankedAppPriceResult], any Error>
        do {
            result = .success(try await service.prices(
                for: request.appStoreIDs,
                storefrontCode: request.storefrontCode,
                platform: request.platform
            ))
        } catch {
            result = .failure(error)
        }

        // An older request can end after a newer one has started.
        guard generation == requestGeneration else { return }
        isLoading = false
        switch result {
        case .success(let prices):
            pricesByAppStoreID = Dictionary(uniqueKeysWithValues: prices.map { ($0.appStoreID, $0) })
        case .failure(let failure):
            if !Task.isCancelled, !(failure is CancellationError) { error = ErrorText(failure) }
        }
    }
}
