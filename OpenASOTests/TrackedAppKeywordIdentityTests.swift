import Foundation
import Testing
@testable import OpenASO

struct TrackedAppKeywordIdentityTests {
    @Test
    func identityKeyVariesByStorefrontAndApp() {
        let first = TrackedAppKeyword.makeIdentityKey(appStoreID: 1, term: "notes", storefront: "us", platform: .iphone)
        let second = TrackedAppKeyword.makeIdentityKey(appStoreID: 1, term: "notes", storefront: "gb", platform: .iphone)
        let third = TrackedAppKeyword.makeIdentityKey(appStoreID: 2, term: "notes", storefront: "us", platform: .iphone)

        #expect(first != second)
        #expect(first != third)
    }

    @Test(arguments: ["screen time", "screen time:", "screen: time control", "a::b", ":"])
    func queryKeyComponentsKeepTheColonsOfTheTerm(term: String) throws {
        let key = KeywordQuery.makeQueryKey(term: term, storefront: "us", platform: .iphone)
        let components = try #require(KeywordQuery.components(from: key))

        #expect(components.term == term)
        #expect(components.storefront == "us")
        #expect(components.platform == .iphone)
    }

    @Test(arguments: ["", "us::iphone", "notes::us::phone"])
    func incompleteQueryKeyHasNoComponents(key: String) {
        #expect(KeywordQuery.components(from: key) == nil)
    }

    @Test
    func bundledStorefrontCatalogHasEveryAppStoreCountry() throws {
        let url = try #require(Bundle.main.url(forResource: "storefronts", withExtension: "json"))
        let data = try Data(contentsOf: url)
        let storefronts = try JSONDecoder().decode([StorefrontSeed].self, from: data)
        let codes = Set(storefronts.map(\.code))

        #expect(storefronts.count == 175)
        #expect(codes.count == storefronts.count)
        #expect(codes.contains("us"))
        #expect(codes.contains("gb"))
        #expect(codes.contains("zm"))
        #expect(codes.contains("xk"))
    }
}

private struct StorefrontSeed: Decodable {
    let code: String
}
