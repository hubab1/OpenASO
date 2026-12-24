import Foundation
import Testing
@testable import OpenASO

struct AppStorePurchaseReaderTests {
    @Test
    func readsThePurchasesOfARealPage() throws {
        let purchases = try AppStorePurchaseReader.purchases(
            on: AppStorePageFixtures.otterInUnitedStates,
            of: 1_276_437_113
        )

        #expect(purchases.count == 10)
        #expect(purchases.first == VisibleProductPrice(name: "Otter Pro (monthly)", displayPrice: "$16.99"))
        #expect(purchases.last == VisibleProductPrice(name: "Otter Business (yearly)", displayPrice: "$239.99"))
    }

    @Test
    func keepsPricesTheWayAppleWritesThemInEachCountry() throws {
        let germany = try AppStorePurchaseReader.purchases(
            on: AppStorePageFixtures.clashOfClansInGermany,
            of: 529_479_190
        )
        let japan = try AppStorePurchaseReader.purchases(
            on: AppStorePageFixtures.clashOfClansInJapan,
            of: 529_479_190
        )

        #expect(germany.first == VisibleProductPrice(name: "Gold Pass", displayPrice: "5,99\u{a0}€"))
        #expect(japan.first == VisibleProductPrice(name: "Bag of Gems", displayPrice: "¥1,600"))
    }

    @Test
    func findsNoPurchasesOnlyWhenThePageSaysSo() throws {
        let purchases = try AppStorePurchaseReader.purchases(
            on: AppStorePageFixtures.granolaInUnitedStates,
            of: 6_739_429_409
        )

        #expect(purchases.isEmpty)
    }

    @Test(arguments: [
        // Apple renamed the entries of the list.
        #"{"$kind": "Annotation", "items": [{"$kind": "priceLine", "title": "Monthly", "price": "$4.99"}]}"#,
        // Every entry has lost its price.
        #"{"$kind": "Annotation", "items": [{"$kind": "textPair", "leadingText": "Monthly"}]}"#,
        #"{"$kind": "Annotation", "items": []}"#
    ])
    func reportsPurchasesThatThePagePromisesButDoesNotShow(annotation: String) {
        #expect(throws: VisibleProductPricingError.unreadablePurchases) {
            try AppStorePurchaseReader.purchases(on: Self.page(sellsPurchases: true, [annotation]), of: 10)
        }
    }

    @Test
    func rejectsAPageThatSaysNothingAboutPurchases() {
        #expect(throws: VisibleProductPricingError.malformedResponse) {
            try AppStorePurchaseReader.purchases(on: Self.page(sellsPurchases: nil, []), of: 10)
        }
    }

    @Test
    func reportsListsThatMayNotBePurchasesInsteadOfGuessing() {
        let lists = ["A", "B"].map {
            #"{"$kind": "Annotation", "items": [{"$kind": "textPair", "leadingText": "\#($0)", "trailingText": "$1.99"}]}"#
        }

        #expect(throws: VisibleProductPricingError.unreadablePurchases) {
            try AppStorePurchaseReader.purchases(on: Self.page(sellsPurchases: true, lists), of: 10)
        }
        #expect(throws: VisibleProductPricingError.malformedResponse) {
            try AppStorePurchaseReader.purchases(on: Self.page(sellsPurchases: false, [lists[0]]), of: 10)
        }
    }

    @Test
    func takesAListThatIsOnThePageTwiceForOne() throws {
        let annotation = #"{"$kind": "Annotation", "items": [{"$kind": "textPair", "leadingText": "Monthly", "trailingText": "$4.99"}]}"#

        let purchases = try AppStorePurchaseReader.purchases(
            on: Self.page(sellsPurchases: true, [annotation, annotation]), of: 10
        )

        #expect(purchases == [VisibleProductPrice(name: "Monthly", displayPrice: "$4.99")])
    }

    @Test
    func skipsEntriesWithoutNameOrPrice() throws {
        let annotation = """
        {"$kind": "Annotation", "items": [
          {"$kind": "textPair", "leadingText": " Monthly ", "trailingText": "$4.99"},
          {"$kind": "textPair", "leadingText": "Yearly"},
          {"$kind": "textPair", "leadingText": " ", "trailingText": "$9.99"},
          {"$kind": "button", "style": "infer"}
        ]}
        """

        let purchases = try AppStorePurchaseReader.purchases(on: Self.page(sellsPurchases: true, [annotation]), of: 10)

        #expect(purchases == [VisibleProductPrice(name: "Monthly", displayPrice: "$4.99")])
    }

    @Test(arguments: [
        #"{"$kind": "Annotation", "items": [{"$kind": "AnnotationItem", "textPairs": [["Lifetime", "$29.99"]]}]}"#,
        #"{"$kind": "Annotation", "items": [], "items_V3": [{"$kind": "textPair", "leadingText": "Lifetime", "trailingText": "$29.99"}]}"#
    ])
    func readsTheListsOfOlderPages(annotation: String) throws {
        let purchases = try AppStorePurchaseReader.purchases(on: Self.page(sellsPurchases: nil, [annotation]), of: 10)

        #expect(purchases == [VisibleProductPrice(name: "Lifetime", displayPrice: "$29.99")])
    }

    @Test
    func rejectsPagesOfOtherAppsAndPagesWithoutData() {
        #expect(throws: VisibleProductPricingError.malformedResponse) {
            try AppStorePurchaseReader.purchases(on: AppStorePageFixtures.otterInUnitedStates, of: 10)
        }
        #expect(throws: VisibleProductPricingError.malformedResponse) {
            try AppStorePurchaseReader.purchases(on: Data("<html><body>Try again later</body></html>".utf8), of: 10)
        }
        #expect(throws: VisibleProductPricingError.malformedResponse) {
            try AppStorePurchaseReader.purchases(on: AppStorePageFixtures.page("{"), of: 10)
        }
    }

    /// A page of the app 10 with these entries in its "Information" part.
    private static func page(sellsPurchases: Bool?, _ annotations: [String]) -> Data {
        let statement = sellsPurchases.map { #", "hasInAppPurchases": \#($0)"# } ?? ""
        return AppStorePageFixtures.page("""
        {"data": [{"data": {
          "lockup": {"$kind": "Lockup", "adamId": "10", "offerDisplayProperties": {
            "$kind": "OfferDisplayProperties", "adamId": "10"\(statement)
          }},
          "shelfMapping": {"information": {"items": [\(annotations.joined(separator: ", "))]}}
        }}]}
        """)
    }
}
