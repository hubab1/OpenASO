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
    private(set) var ratings: AppRatings? {
        didSet { lastOverview = nil }
    }
    private(set) var loadError: String?
    /// Nil until App Store Connect answered.
    private(set) var appStoreConnectStatus: RatingsAppStoreConnectStatus?

    @ObservationIgnored private let load: @Sendable () async throws -> AppRatings
    @ObservationIgnored private var lastOverview: (countryCode: String?, period: Period, today: Date, value: RatingsOverview)?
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

    /// What the overview shows. Views call this whenever they update, so it remembers its result.
    /// - Parameter countryCode: Nil for all countries.
    func overview(countryCode: String?, period: Period, today: Date) -> RatingsOverview {
        let ratings = ratings ?? .empty
        if let last = lastOverview, last.countryCode == countryCode, last.period == period, last.today == today {
            return last.value
        }
        let value = RatingsOverview(ratings, countryCode: countryCode, period: period, today: today)
        lastOverview = (countryCode, period, today, value)
        return value
    }

    /// - Parameter hasKey: Whether Settings has a key for App Store Connect.
    func appStoreConnectStatus(hasKey: Bool) -> RatingsAppStoreConnectStatus {
        hasKey ? appStoreConnectStatus ?? .checking : .notConnected
    }

    func checkAppStoreConnect(bundleID: String?, using service: AppStoreConnectReviewService) async {
        guard let bundleID = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines), !bundleID.isEmpty else {
            appStoreConnectStatus = .otherAccount
            return
        }
        if case .failed = appStoreConnectStatus { appStoreConnectStatus = nil }
        let status: RatingsAppStoreConnectStatus
        do {
            _ = try await service.resolveApp(bundleID: bundleID)
            status = .owned
        } catch OpenASOError.appNotFound {
            status = .otherAccount
        } catch {
            status = .failed(AppStoreConnectFailure(error))
        }
        guard !Task.isCancelled else { return }
        appStoreConnectStatus = status
    }
}

/// Whether the open app belongs to the connected App Store Connect account.
enum RatingsAppStoreConnectStatus: Equatable, Sendable {
    case notConnected
    case checking
    case owned
    case otherAccount
    case failed(AppStoreConnectFailure)

    /// False when it is certain that the person can't answer reviews of the app.
    var mayBeOwnApp: Bool {
        switch self {
        case .owned, .checking, .failed: true
        case .notConnected, .otherAccount: false
        }
    }
}
