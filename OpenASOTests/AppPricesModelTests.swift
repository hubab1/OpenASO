import Foundation
import Testing
@testable import OpenASO

@MainActor
struct AppPricesModelTests {
    // MARK: Prices

    @Test
    func loadsThePricesOfAllAppsWithOneRequestForEachCountry() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us", "de"], on: .iphone)

        #expect(model.price(of: 1, in: "us") == .loading)
        #expect(model.missingPrice(in: "de") == .loading)
        await store.loadEverything(for: model)

        #expect(store.requests == ["prices us", "prices de"])
        #expect(model.price(of: 2, in: "de").isLoaded)
        #expect(model.missingPrice(in: "de") == nil)
        #expect(model.problem == nil)

        model.show([1, 2], in: ["us", "de", "jp"], on: .iphone)
        await store.loadEverything(for: model)
        #expect(store.requests.last == "prices jp")
        #expect(store.requests.count == 3)
    }

    @Test
    func keepsTheOtherPricesWhenOneCountryFails() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us", "de", "jp"], on: .iphone)
        store.answers["prices de"] = .status(503)
        await store.loadEverything(for: model)

        #expect(model.price(of: 1, in: "us").isLoaded)
        #expect(model.price(of: 1, in: "jp").isLoaded)
        #expect(model.missingPrice(in: "de") == .failed(PriceProblem(OpenASOError.status(503, from: "itunes.apple.com"))))
        #expect(model.problem?.message.hasPrefix("Couldn't read prices in Germany.") == true)

        store.answers = [:]
        store.requests = []
        model.tryAgain()
        await store.loadEverything(for: model)
        #expect(store.requests == ["prices de"])
        #expect(model.price(of: 1, in: "de").isLoaded)
        #expect(model.problem == nil)
    }

    @Test
    func triesOneCountryAgain() async {
        let store = FakeStore()
        let model = AppPricesModel()
        store.defaultAnswer = .status(503)
        model.show([1], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []

        model.tryAgain(in: "de")
        await store.loadEverything(for: model)
        #expect(store.requests == ["prices de"])

        // Taking the country out and adding it again works as well.
        model.show([1], in: ["us"], on: .iphone)
        model.show([1], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        #expect(store.requests == ["prices de", "prices de"])
    }

    @Test
    func showsAClosedMessageAgainWhenAnotherCheckFails() async {
        let store = FakeStore()
        let model = AppPricesModel()
        store.defaultAnswer = .status(503)
        model.show([1], in: ["us"], on: .iphone)
        await store.loadEverything(for: model)
        #expect(model.problem != nil)

        model.closeProblem()
        #expect(model.problem == nil)
        #expect(model.price(of: 1, in: "us") == .failed(PriceProblem(OpenASOError.status(503, from: "itunes.apple.com"))))

        model.tryAgain(in: "us")
        await store.loadEverything(for: model)
        #expect(model.problem != nil)
    }

    @Test
    func stopsAllChecksWhileTheMacIsOffline() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []
        store.defaultAnswer = .error(URLError(.notConnectedToInternet))

        model.show([1, 2], in: ["us", "de", "jp"], on: .iphone)
        model.showAll()
        await store.loadEverything(for: model)

        #expect(store.requests == ["prices de"])
        #expect(model.problem == PriceProblem.offline.text)
        #expect(model.price(of: 1, in: "us").isLoaded)
        #expect(model.price(of: 1, in: "jp") == .failed(.offline))
        #expect(model.purchases(of: 1).progressText == "Not loaded yet")

        store.defaultAnswer = .good
        model.tryAgain()
        await store.loadEverything(for: model)
        #expect(model.problem == nil)
        #expect(model.purchases(of: 1).lines.map(\.name) == ["Monthly"])
    }

    @Test
    func openingARowIsANewTryAndKeepsTheMessageUntilItWorks() async {
        let store = FakeStore()
        let model = AppPricesModel()
        store.defaultAnswer = .error(URLError(.timedOut))
        model.show([1], in: ["us"], on: .iphone)
        await store.loadEverything(for: model)
        #expect(model.problem == PriceProblem.noAnswer.text)

        model.open(1)
        #expect(model.problem == PriceProblem.noAnswer.text)
        #expect(model.price(of: 1, in: "us") == .loading)
        await store.loadEverything(for: model)
        #expect(model.problem == PriceProblem.noAnswer.text)

        store.defaultAnswer = .good
        model.loadPurchases(of: 1)
        await store.loadEverything(for: model)
        #expect(model.problem == nil)
        #expect(model.price(of: 1, in: "us").isLoaded)
        #expect(model.purchases(of: 1).lines.count == 1)
    }

    // MARK: Purchases

    @Test
    func loadsNoPurchasesBeforeARowOpens() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        #expect(model.nextPage == nil)
        store.requests = []

        model.toggle(2)
        await store.loadEverything(for: model)

        #expect(store.requests == ["2 us", "2 de"])
        #expect(model.openIDs == [2])
        #expect(model.purchases(of: 2).lines.first?.prices == ["us": ["$4.99"], "de": ["$4.99"]])

        model.toggle(2)
        #expect(model.openIDs.isEmpty)
    }

    @Test
    func finishesTheCurrentPageAndThenTheRowThatWasOpenedLast() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2, 3], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []
        store.onRequest = { request in
            guard request == "1 us" else { return }
            model.open(3)
            #expect(model.nextPage == AppInCountry(appStoreID: 1, country: "us"))
        }

        model.showAll()
        await store.loadEverything(for: model)

        #expect(store.requests == ["1 us", "1 de", "2 us", "2 de", "3 us", "3 de"])

        store.requests = []
        store.onRequest = { request in
            guard request == "1 jp" else { return }
            model.close(3)
            model.open(3)
        }
        model.show([1, 2, 3], in: ["us", "de", "jp"], on: .iphone)
        await store.loadEverything(for: model)
        #expect(store.requests == ["prices jp", "1 jp", "3 jp", "2 jp"])
    }

    @Test
    func skipsThePagesOfClosedRowsAndRemovedCountries() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []
        store.onRequest = { request in
            guard request == "1 us" else { return }
            model.close(2)
            model.show([1, 2], in: ["us"], on: .iphone)
        }

        model.showAll()
        await store.loadEverything(for: model)

        #expect(store.requests == ["1 us"])
    }

    @Test
    func stoppingKeepsWhatIsThereAndClosesEmptyRows() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2, 3], in: ["us", "de", "jp"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []
        store.onRequest = { request in
            guard request == "2 de" else { return }
            #expect(model.allPurchases == .loading(finished: 1, total: 3))
            model.stop()
        }

        #expect(model.allPurchases == .canShow)
        model.showAll()
        await store.loadEverything(for: model)

        #expect(store.requests == ["1 us", "1 de", "1 jp", "2 us", "2 de"])
        #expect(model.openIDs == [1, 2])
        #expect(model.purchases(of: 1).progressText == nil)
        #expect(model.purchases(of: 2).progressText == "Not loaded yet in Japan")
        #expect(model.purchases(of: 2).isStopped)
        #expect(model.allPurchases == .canShow)

        store.requests = []
        store.onRequest = { _ in }
        model.loadPurchases(of: 2)
        await store.loadEverything(for: model)
        #expect(store.requests == ["2 jp"])
        #expect(model.purchases(of: 2).progressText == nil)
    }

    @Test
    func showingAllGoesOnWhereItStopped() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        store.onRequest = { request in
            if request == "1 us" { model.stop() }
        }
        model.showAll()
        await store.loadEverything(for: model)
        #expect(model.openIDs.isEmpty)
        store.requests = []
        store.onRequest = { _ in }

        model.showAll()
        await store.loadEverything(for: model)
        #expect(store.requests == ["1 de", "2 us", "2 de"])
        #expect(model.allPurchases == .canHide)

        model.hideAll()
        #expect(model.openIDs.isEmpty)
        #expect(model.allPurchases == .canShow)
    }

    @Test
    func asksForNoPageWhereTheAppIsNotSold() async {
        let store = FakeStore()
        let model = AppPricesModel()
        store.answers["prices jp"] = .emptyLookup
        store.answers["1 de"] = .status(404)
        model.show([1], in: ["us", "de", "jp"], on: .iphone)
        model.open(1)
        await store.loadEverything(for: model)

        #expect(store.requests == ["prices us", "prices de", "prices jp", "1 us", "1 de"])
        #expect(model.purchases(of: 1).countries.map(\.status) == [
            .listed([VisibleProductPrice(name: "Monthly", displayPrice: "$4.99")]), .notSold, .notSold
        ])
        #expect(model.purchases(of: 1).problems.isEmpty)
    }

    @Test
    func loadsOnlyTheFailedPagesOfARowAgain() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2], in: ["us", "de"], on: .iphone)
        store.answers["1 us"] = .unreadablePage
        store.answers["2 us"] = .unreadablePage
        model.showAll()
        await store.loadEverything(for: model)

        #expect(model.purchases(of: 1).problems.map(\.reason) == [.unreadablePurchases])
        #expect(model.purchases(of: 1).lines.count == 1)
        #expect(model.problem == nil)

        store.answers = [:]
        store.requests = []
        model.loadPurchases(of: 1)
        await store.loadEverything(for: model)
        #expect(store.requests == ["1 us"])
        #expect(model.purchases(of: 1).problems.isEmpty)
        #expect(!model.purchases(of: 2).problems.isEmpty)
    }

    @Test
    func givesUpAfterThreeErrorsInARow() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2, 3], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []
        store.defaultAnswer = .status(500)

        model.showAll()
        await store.loadEverything(for: model)

        #expect(store.requests == ["1 us", "1 de", "2 us"])
        #expect(model.problem?.details == "HTTP 500 from apps.apple.com")

        store.defaultAnswer = .good
        store.requests = []
        model.tryAgain()
        await store.loadEverything(for: model)
        #expect(store.requests == ["1 us", "1 de", "2 us", "2 de", "3 us", "3 de"])
    }

    @Test
    func givesUpWhenTheListsOfASecondAppCannotBeReadEither() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1, 2, 3], in: ["us", "de"], on: .iphone)
        await store.loadEverything(for: model)
        store.requests = []
        store.defaultAnswer = .unreadablePage

        model.open(1)
        await store.loadEverything(for: model)
        #expect(model.problem == nil)

        model.showAll()
        await store.loadEverything(for: model)
        #expect(store.requests == ["1 us", "1 de", "2 us", "2 de", "3 us"])
        #expect(model.problem == PriceProblem.changedPages.text)
        #expect(model.purchases(of: 3).progressText == "Not loaded yet in Germany")
        #expect(model.price(of: 3, in: "de").isLoaded)
    }

    @Test
    func aCancelledPageIsNotAFailure() async {
        let store = FakeStore()
        let model = AppPricesModel()
        model.show([1], in: ["us"], on: .iphone)
        await store.loadEverything(for: model)
        model.open(1)
        store.defaultAnswer = .error(URLError(.cancelled))

        let task = Task { await store.loadEverything(for: model) }
        store.onRequest = { _ in task.cancel() }
        await task.value

        #expect(model.problem == nil)
        #expect(model.purchases(of: 1).progressText == "Loading purchases…")
    }
}

/// An App Store with one purchase for each app, which answers the way a test wants.
@MainActor
private final class FakeStore {
    enum Answer {
        case good
        case status(Int)
        case error(any Error)
        case emptyLookup
        case unreadablePage
    }

    /// By request, such as "prices us" for all apps or "1 us" for the page of an app.
    var answers: [String: Answer] = [:]
    var defaultAnswer = Answer.good
    var requests: [String] = []
    var onRequest: (String) -> Void = { _ in }

    private lazy var client = MockHTTPClient { [unowned self] request in try answer(request) }
    private lazy var prices = RankedAppPricingService(httpClient: client)
    private lazy var purchases = VisibleProductPricingService(httpClient: client)

    /// Loads one thing after the other until nothing is left, like the view does.
    func loadEverything(for model: AppPricesModel) async {
        while let request = model.nextPriceRequest, !Task.isCancelled {
            await model.load(request, using: prices)
        }
        while let page = model.nextPage, !Task.isCancelled {
            await model.load(page, using: purchases)
        }
    }

    private func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let ids = query.first { $0.name == "id" }?.value ?? String(url.lastPathComponent.dropFirst(2))
        let isLookup = url.host == "itunes.apple.com"
        let country = isLookup ? query.first { $0.name == "country" }?.value ?? "" : url.pathComponents[1]
        let name = isLookup ? "prices \(country)" : "\(ids) \(country)"
        requests.append(name)
        onRequest(name)

        switch answers[name] ?? defaultAnswer {
        case .good:
            return response(isLookup ? lookup(ids) : page(ids, showsPurchases: true), to: url)
        case .status(let status):
            return (Data(), makeHTTPURLResponse(url: url, statusCode: status))
        case .error(let error):
            throw error
        case .emptyLookup:
            return response(Data(#"{"results": []}"#.utf8), to: url)
        case .unreadablePage:
            return response(page(ids, showsPurchases: false), to: url)
        }
    }

    private func response(_ data: Data, to url: URL) -> (Data, URLResponse) {
        (data, makeHTTPURLResponse(url: url, statusCode: 200))
    }

    private func lookup(_ ids: String) -> Data {
        let results = ids.split(separator: ",").map {
            #"{"trackId": \#($0), "price": 0, "formattedPrice": "Free", "currency": "USD"}"#
        }
        return Data(#"{"results": [\#(results.joined(separator: ", "))]}"#.utf8)
    }

    private func page(_ id: String, showsPurchases: Bool) -> Data {
        let purchase = #"{"$kind": "textPair", "leadingText": "Monthly", "trailingText": "$4.99"}"#
        return AppStorePageFixtures.page("""
        {"data": [
          {"$kind": "Lockup", "adamId": "\(id)"},
          {"$kind": "OfferDisplayProperties", "adamId": "\(id)", "hasInAppPurchases": true},
          {"$kind": "Annotation", "items": [\(showsPurchases ? purchase : "")]}
        ]}
        """)
    }
}
