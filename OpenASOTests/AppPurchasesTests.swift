import Foundation
import Testing
@testable import OpenASO

struct AppPurchasesTests {
    private static let clashOfClansID: Int64 = 529_479_190

    @Test
    func putsTheSamePurchaseOfEveryCountryOnOneLine() throws {
        let purchases = AppPurchases([
            AppPurchases.Country(code: "us", status: try Self.listed(AppStorePageFixtures.clashOfClansInUnitedStates)),
            AppPurchases.Country(code: "de", status: try Self.listed(AppStorePageFixtures.clashOfClansInGermany)),
            AppPurchases.Country(code: "jp", status: try Self.listed(AppStorePageFixtures.clashOfClansInJapan))
        ])

        // The order of the first country, then the two that only Japan lists.
        #expect(purchases.lines.map(\.name) == [
            "Pile of Gems", "Bag of Gems", "Sack of Gems", "Gold Pass", "Pocketful of Gems", "Special Offer", "Resource Pack",
            "Chest of Gems", "Box of Gems"
        ])
        let sack = try #require(purchases.lines.first { $0.name == "Sack of Gems" })
        #expect(sack.prices == ["us": ["$19.99"], "de": ["23,99\u{a0}€"], "jp": ["¥3,200"]])
        #expect(!sack.isShared)
    }

    @Test
    func sortsThePricesOfPurchasesWithTheSameName() throws {
        let purchases = AppPurchases([
            AppPurchases.Country(code: "de", status: try Self.listed(AppStorePageFixtures.clashOfClansInGermany))
        ])
        let offer = try #require(purchases.lines.first { $0.name == "Special Offer" })

        #expect(offer.prices["de"] == ["2,49\u{a0}€", "3,49\u{a0}€", "5,99\u{a0}€", "7,99\u{a0}€"])
        #expect(offer.isShared)
    }

    @Test
    func ignoresCaseAccentsAndSpacesInNames() {
        let purchases = AppPurchases([
            country("us", ["Otter Pro (yearly)": "$99.99"]),
            country("gb", ["Otter  Pro (Yearly)": "£99.99"]),
            country("br", ["Otter Pró (yearly) ": "R$ 499,90"])
        ])

        #expect(purchases.lines.count == 1)
        #expect(purchases.lines[0].name == "Otter Pro (yearly)")
        #expect(purchases.lines[0].prices.count == 3)
    }

    @Test
    func tellsWhyALineHasNoPriceInACountry() {
        let purchases = AppPurchases([
            country("us", ["Monthly": "$4.99"]),
            country("de", ["Yearly": "39,99 €"]),
            AppPurchases.Country(code: "jp", status: .notSold),
            AppPurchases.Country(code: "fr", status: .failed(.unreadablePurchases)),
            AppPurchases.Country(code: "gb", status: .loading)
        ])

        #expect(purchases.countries.map { purchases.cell(of: purchases.lines[0], in: $0) } == [
            .prices(["$4.99"]), .notListed, .notSold, .unknown, .unknown
        ])
    }

    @Test
    func saysNoPurchasesListedOnlyWhenThePagesSaySo() {
        #expect(AppPurchases([country("us", [:]), country("de", [:])]).emptyText == "No purchases listed")
        #expect(AppPurchases([country("us", [:]), country("de", ["Monthly": "4,99 €"])]).emptyText == nil)
        #expect(AppPurchases([country("us", [:]), .init(code: "de", status: .loading)]).emptyText == nil)
        #expect(AppPurchases([country("us", [:]), .init(code: "de", status: .failed(.unreadablePurchases))]).emptyText
            == "No purchases listed in the United States")
        #expect(AppPurchases([.init(code: "us", status: .failed(.unreadablePurchases))]).emptyText == nil)
        #expect(AppPurchases([.init(code: "jp", status: .notSold)]).emptyText == "Not available in Japan")
    }

    @Test
    func namesTheCountriesThatCouldNotBeRead() {
        let purchases = AppPurchases([
            .init(code: "us", status: .failed(.unreadablePurchases)),
            country("fr", ["Monthly": "4,99 €"]),
            .init(code: "de", status: .failed(.other(ErrorText("Try again.", details: "HTTP 503")))),
            .init(code: "jp", status: .failed(.unreadablePurchases))
        ])

        #expect(purchases.problems.map(\.countries) == [["us", "jp"], ["de"]])
        #expect(purchases.problems[0].text.message
            == "Couldn't read purchases in the United States and Japan. The App Store page says that the app sells some.")
        #expect(purchases.problems[1].text.details == "HTTP 503")
        #expect(AppPurchases([.init(code: "us", status: .failed(.unreadablePurchases))]).problems.map(\.text.message)
            == ["Couldn't read purchases. The App Store page says that the app sells some."])
    }

    @Test
    func tellsWhatIsLoading() {
        #expect(AppPurchases([country("us", [:]), .init(code: "de", status: .loading)]).progressText == "Loading purchases…")
        #expect(AppPurchases([.init(code: "us", status: .waiting)]).progressText == "Waiting…")
        #expect(AppPurchases([country("us", [:]), .init(code: "de", status: .notSold)]).progressText == nil)
    }

    @Test
    func namesTheCountriesThatWaitForThePerson() {
        let empty = AppPurchases([.init(code: "us", status: .notLoaded), .init(code: "de", status: .notLoaded)])
        #expect(empty.progressText == "Not loaded yet")
        #expect(empty.isStopped)

        let half = AppPurchases([country("us", ["Monthly": "$4.99"]), .init(code: "de", status: .notLoaded)])
        #expect(half.progressText == "Not loaded yet in Germany")
        #expect(half.isStopped)

        let last = AppPurchases([.init(code: "us", status: .loading), .init(code: "de", status: .notLoaded)])
        #expect(last.progressText == "Loading purchases…")
        #expect(!last.isStopped)
    }

    @Test(arguments: [
        ("$4.99", 4.99), ("5,99\u{a0}€", 5.99), ("¥16,000", 16_000), ("₺1.209,99", 1_209.99), ("860.000đ", 860_000),
        ("$56.990", 56_990), ("1\u{a0}299,00\u{a0}kr", 1_299), ("₹\u{a0}1,29,900", 129_900), ("￦125,000", 125_000),
        ("Rp 299ribu", 299_000), ("Rp 1,699juta", 1_699_000), ("Rp 2juta", 2_000_000), ("Free", 0)
    ])
    func readsTheAmountOfPricesFromManyCountries(price: String, amount: Double) {
        #expect(abs(AppPurchases.amount(of: price) - amount) < 0.001)
    }

    private static func listed(_ page: Data) throws -> AppPurchases.Status {
        .listed(try AppStorePurchaseReader.purchases(on: page, of: clashOfClansID))
    }

    private func country(_ code: String, _ purchases: KeyValuePairs<String, String>) -> AppPurchases.Country {
        AppPurchases.Country(
            code: code,
            status: .listed(purchases.map { VisibleProductPrice(name: $0.key, displayPrice: $0.value) })
        )
    }
}
