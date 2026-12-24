import Foundation
import Observation

/// Keeps the ratings of the last apps in memory, so that their page shows at once.
@MainActor
final class AppRatingsStore {
    private static let limit = 8

    private let modelStore: BackgroundModelStore?
    /// The last used one first.
    private var models: [AppRatingsModel] = []

    init(modelStore: BackgroundModelStore?) {
        self.modelStore = modelStore
    }

    func ratings(for appStoreID: Int64) -> AppRatingsModel {
        if let model = models.first, model.appStoreID == appStoreID { return model }
        let model = models.first { $0.appStoreID == appStoreID } ?? AppRatingsModel(appStoreID: appStoreID) { [modelStore] in
            guard let modelStore else { throw OpenASOError.providerUnavailable("The background model store is unavailable.") }
            return try await modelStore.read { try AppRatings.load(appStoreID: appStoreID, in: $0) }
        }
        models = Array(([model] + models.filter { $0 !== model }).prefix(Self.limit))
        return model
    }
}

/// The ratings of one app and whether it belongs to the connected account.
@Observable
@MainActor
final class AppRatingsModel {
    let appStoreID: Int64
    /// Nil until they were read.
    private(set) var ratings: AppRatings?
    private(set) var loadError: String?
    /// Nil until App Store Connect answered.
    private(set) var appStoreConnectStatus: RatingsAppStoreConnectStatus?

    @ObservationIgnored private let load: @Sendable () async throws -> AppRatings
    @ObservationIgnored private var lastLoad = 0
    @ObservationIgnored private var shownLoad = 0
    @ObservationIgnored private var failedLoad = 0

    init(appStoreID: Int64, load: @escaping @Sendable () async throws -> AppRatings) {
        self.appStoreID = appStoreID
        self.load = load
    }

    /// Several windows can ask at the same time. The load that started last
    /// decides what is shown and whether there is an error.
    func reload() async {
        lastLoad += 1
        let number = lastLoad
        do {
            let ratings = try await load()
            guard number > shownLoad else { return }
            shownLoad = number
            if self.ratings != ratings { self.ratings = ratings }
            if number > failedLoad { loadError = nil }
        } catch {
            guard number > max(shownLoad, failedLoad), !(error is CancellationError) else { return }
            failedLoad = number
            loadError = error.localizedDescription
        }
    }

    func checkAppStoreConnect(bundleID: String?, using service: AppStoreConnectReviewService) async {
        guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty else {
            appStoreConnectStatus = .publicOnly("This tracked app has no bundle ID, so ownership cannot be checked.")
            return
        }
        let status: RatingsAppStoreConnectStatus
        do {
            _ = try await service.resolveApp(bundleID: bundleID)
            status = .owned
        } catch OpenASOError.appNotFound {
            status = .publicOnly("This app is not visible in your App Store Connect account.")
        } catch {
            status = .error(OpenASOError.map(error).localizedDescription)
        }
        guard !Task.isCancelled else { return }
        appStoreConnectStatus = status
    }
}

enum RatingsAppStoreConnectStatus: Equatable, Sendable {
    case notConnected
    case checking
    case owned
    case publicOnly(String)
    case error(String)

    var usesAppStoreConnectReviews: Bool {
        self == .owned
    }
}
