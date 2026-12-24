import Testing
@testable import OpenASO

struct CountryNamesTests {
    @Test(arguments: [
        ("de", "de"), (" DE ", "de"), ("deu", "de"), ("Germany", "de"),
        ("uk", "gb"), ("U.K.", "gb"), ("GB", "gb"), ("Great Britain", "gb"), ("united kingdom", "gb"),
        ("usa", "us"), ("U.S.", "us"), ("The United States", "us"), ("United States of America", "us"),
        ("South Korea", "kr"), ("Korea, Republic of", "kr"), ("China", "cn"), ("Hong Kong", "hk"),
        ("Czechia", "cz"), ("Czech Republic", "cz"), ("Turkey", "tr"), ("Türkiye", "tr"),
        ("St. Kitts & Nevis", "kn"), ("Saint Kitts and Nevis", "kn"), ("Côte d’Ivoire", "ci"), ("Ivory Coast", "ci")
    ])
    func namesAndCommonCodesAreFound(text: String, code: String) {
        #expect(CountryNames.code(for: text) == code)
    }

    @Test(arguments: [("Deutschland", "de"), ("Allemagne", "de"), ("Österreich", "at"), ("España", "es"), ("日本", "jp")])
    func namesAreKnownInTheLanguagesOfTheAppStore(text: String, code: String) {
        #expect(CountryNames.code(for: text) == code)
    }

    @Test
    func everyCountryIsFoundByItsNameAndCode() {
        for country in StorefrontCatalog.definitions {
            #expect(CountryNames.code(for: country.name) == country.code)
            #expect(CountryNames.code(for: country.code.uppercased()) == country.code)
        }
    }

    // "Kongo" is one country in Polish and the other one in Norwegian.
    @Test(arguments: ["Germny", "", "zz", "en-US", "Worldwide", "Kongo"])
    func aTextThatNamesNoCountryIsNotGuessed(text: String) {
        #expect(CountryNames.code(for: text) == nil)
    }
}
