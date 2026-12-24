import Foundation
import Observation

/// What an app costs in one country.
struct AppInCountry: Hashable, Sendable {
    let appStoreID: Int64
    let country: String
}

/// Loads what the ticked apps and their purchases cost, and keeps it for as long as the view is open.
///
/// The prices of all apps come with one request for each country. The purchases need one App Store page for each app and
/// country, so only open rows get them, one page after the other. The view loads `nextPriceRequest` and `nextPage` until
/// there are none left. Closing the view ends the current request, and closing a row takes its pages off the list.
@Observable
@MainActor
final class AppPricesModel {
    struct PriceRequest: Hashable {
        let appStoreIDs: [Int64]
        let country: String
        let platform: AppPlatform
    }

    enum Price: Equatable {
        case loading
        case loaded(RankedAppPriceResult)
        case failed(PriceProblem)

        var isLoaded: Bool {
            if case .loaded = self { true } else { false }
        }
    }

    /// What the button for the purchases of all apps does.
    enum AllPurchases: Equatable {
        case canShow
        case loading(finished: Int, total: Int)
        case canHide
    }

    private enum Purchases: Equatable {
        case listed([VisibleProductPrice])
        case notSold
        case failed(PriceProblem)

        var isFailed: Bool {
            if case .failed = self { true } else { false }
        }
    }

    private(set) var appStoreIDs: [Int64] = []
    private(set) var countries: [String] = []
    /// The apps whose purchases are open. The purchases of the first one load first.
    private(set) var openIDs: [Int64] = []
    /// Open apps that wait for the person, who has stopped loading before they were complete.
    private var stoppedIDs: Set<Int64> = []

    private var platform = AppPlatform.iphone
    private var prices: [AppInCountry: RankedAppPriceResult] = [:]
    private var priceProblems: [String: PriceProblem] = [:]
    private var purchases: [AppInCountry: Purchases] = [:]
    private var loadingPage: AppInCountry?
    private var showsAll = false

    /// The last problem that concerned all checks. It stays in sight during a new try, until a check works again.
    private var interruption: PriceProblem?
    /// Whether all checks wait until the person asks for something.
    private var isPaused = false
    private var hidesProblem = false
    private var errorsInARow = 0

    // MARK: What to show

    func show(_ appStoreIDs: [Int64], in countries: [String], on platform: AppPlatform) {
        let hasMore = !appStoreIDs.allSatisfy(self.appStoreIDs.contains) || !countries.allSatisfy(self.countries.contains)
        self.appStoreIDs = appStoreIDs
        self.countries = countries
        self.platform = platform
        openIDs.removeAll { !appStoreIDs.contains($0) }
        // Taking a country out and adding it again is a new try.
        priceProblems = priceProblems.filter { countries.contains($0.key) }
        purchases = purchases.filter { countries.contains($0.key.country) || !$0.value.isFailed }
        if hasMore { resume() }
    }

    func toggle(_ appStoreID: Int64) {
        if openIDs.contains(appStoreID) {
            close(appStoreID)
        } else {
            open(appStoreID)
        }
    }

    func open(_ appStoreID: Int64) {
        guard !openIDs.contains(appStoreID) else { return }
        openIDs.insert(appStoreID, at: 0)
        stoppedIDs.remove(appStoreID)
        resume()
    }

    func close(_ appStoreID: Int64) {
        openIDs.removeAll { $0 == appStoreID }
    }

    func showAll() {
        openIDs += appStoreIDs.filter { !openIDs.contains($0) }
        stoppedIDs = []
        showsAll = true
        resume()
    }

    func hideAll() {
        openIDs = []
        showsAll = false
    }

    /// Ends loading. Rows that are still empty close, the others keep what they have.
    func stop() {
        openIDs.removeAll { id in
            !countries.contains { purchases[AppInCountry(appStoreID: id, country: $0)] != nil }
        }
        stoppedIDs = Set(openIDs.filter { !isComplete($0) })
        showsAll = false
    }

    // MARK: Trying again

    /// Loads everything again that failed.
    func tryAgain() {
        priceProblems = [:]
        purchases = purchases.filter { !$0.value.isFailed }
        interruption = nil
        resume()
    }

    func tryAgain(in country: String) {
        priceProblems[country] = nil
        resume()
    }

    /// Loads the missing and failed purchases of one app, before those of the other apps.
    func loadPurchases(of appStoreID: Int64) {
        purchases = purchases.filter { !($0.key.appStoreID == appStoreID && $0.value.isFailed) }
        close(appStoreID)
        open(appStoreID)
    }

    func closeProblem() {
        hidesProblem = true
    }

    /// Whatever a person asks for is worth a new try.
    private func resume() {
        isPaused = false
        errorsInARow = 0
    }

    // MARK: Results

    func price(of appStoreID: Int64, in country: String) -> Price {
        if let result = prices[AppInCountry(appStoreID: appStoreID, country: country)] { return .loaded(result) }
        if let problem = priceProblems[country] ?? (isPaused ? interruption : nil) { return .failed(problem) }
        return .loading
    }

    /// Why a column isn't complete. Nil when it is.
    func missingPrice(in country: String) -> Price? {
        appStoreIDs.lazy.map { self.price(of: $0, in: country) }.first { !$0.isLoaded }
    }

    func purchases(of appStoreID: Int64) -> AppPurchases {
        let nextPage = nextPage
        return AppPurchases(countries.map { country in
            let page = AppInCountry(appStoreID: appStoreID, country: country)
            return AppPurchases.Country(code: country, status: status(of: page, isNext: page == nextPage))
        })
    }

    /// Why some prices are missing, or why all checks have stopped. Nil after the person has closed the message.
    var problem: ErrorText? {
        guard !hidesProblem else { return nil }
        if let interruption { return interruption.text }
        guard let reason = countries.lazy.compactMap({ self.priceProblems[$0] }).first else { return nil }
        let failed = countries.filter { priceProblems[$0] == reason }
        return reason.text(missing: "prices", in: failed.count == countries.count ? nil : failed)
    }

    var allPurchases: AllPurchases {
        if showsAll, nextPage != nil {
            return .loading(finished: openIDs.count(where: isComplete), total: openIDs.count)
        }
        return openIDs.count == appStoreIDs.count && openIDs.allSatisfy(isComplete) ? .canHide : .canShow
    }

    private func status(of page: AppInCountry, isNext: Bool) -> AppPurchases.Status {
        switch purchases[page] {
        case .listed(let products): return .listed(products)
        case .notSold: return .notSold
        case .failed(let problem): return .failed(problem)
        case nil: break
        }
        if prices[page]?.value == .unavailable { return .notSold }
        if isNext { return .loading }
        return isPaused || stoppedIDs.contains(page.appStoreID) ? .notLoaded : .waiting
    }

    private func isComplete(_ appStoreID: Int64) -> Bool {
        !countries.contains { isMissing(AppInCountry(appStoreID: appStoreID, country: $0)) }
    }

    /// A country whose App Store doesn't have the app has no page either.
    private func isMissing(_ page: AppInCountry) -> Bool {
        purchases[page] == nil && prices[page]?.value != .unavailable
    }

    // MARK: Loading

    var nextPriceRequest: PriceRequest? {
        guard !isPaused else { return nil }
        let country = countries.first { country in
            priceProblems[country] == nil && appStoreIDs.contains {
                prices[AppInCountry(appStoreID: $0, country: country)] == nil
            }
        }
        return country.map { PriceRequest(appStoreIDs: appStoreIDs, country: $0, platform: platform) }
    }

    func load(_ request: PriceRequest, using service: RankedAppPricingService) async {
        do {
            let results = try await service.prices(
                for: request.appStoreIDs,
                storefrontCode: request.country,
                platform: request.platform
            )
            for result in results {
                prices[AppInCountry(appStoreID: result.appStoreID, country: request.country)] = result
            }
            recordSuccess()
        } catch {
            guard !Task.isCancelled else { return }
            let problem = PriceProblem(error)
            if problem.concernsAllChecks {
                pause(because: problem)
            } else {
                priceProblems[request.country] = problem
                hidesProblem = false
            }
        }
    }

    /// The page that loads now stays the next one when another row opens. When nobody needs it any more, loading ends.
    var nextPage: AppInCountry? {
        let appStoreIDs = openIDs.filter { !stoppedIDs.contains($0) }
        if let loadingPage, appStoreIDs.contains(loadingPage.appStoreID), countries.contains(loadingPage.country) {
            return loadingPage
        }
        guard !isPaused else { return nil }
        for appStoreID in appStoreIDs {
            for country in countries {
                let page = AppInCountry(appStoreID: appStoreID, country: country)
                if isMissing(page) { return page }
            }
        }
        return nil
    }

    func load(_ page: AppInCountry, using service: VisibleProductPricingService) async {
        loadingPage = page
        defer {
            if loadingPage == page { loadingPage = nil }
        }
        do {
            let result = try await service.products(for: page.appStoreID, storefrontCode: page.country)
            purchases[page] = .listed(result.products)
            recordSuccess()
        } catch OpenASOError.appNotFound {
            purchases[page] = .notSold
            recordSuccess()
        } catch {
            guard !Task.isCancelled else { return }
            record(PriceProblem(error), for: page)
        }
    }

    private func record(_ problem: PriceProblem, for page: AppInCountry) {
        if problem.concernsAllChecks {
            pause(because: problem)
            return
        }
        purchases[page] = .failed(problem)
        errorsInARow += 1
        switch problem {
        // The pages of the other apps would fail as well.
        case .other where errorsInARow >= 3: pause(because: problem)
        // One app may be an exception in all countries. This is the second one.
        case .unreadablePurchases where errorsInARow > countries.count: pause(because: .changedPages)
        default: break
        }
    }

    private func pause(because problem: PriceProblem) {
        interruption = problem
        isPaused = true
        hidesProblem = false
    }

    private func recordSuccess() {
        errorsInARow = 0
        // The last request from before a pause may still come through. It doesn't end the pause.
        if !isPaused { interruption = nil }
    }
}
