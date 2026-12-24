import Testing
@testable import OpenASO

struct ComparedCountriesTests {
    @Test
    func startsWithTheCountryOfTheKeyword() {
        let countries = ComparedCountries(saved: "", keywordCountry: "US")

        #expect(countries.codes == ["us"])
        #expect(countries.saved.isEmpty)
        #expect(!countries.canRemove)
    }

    @Test
    func remembersTheFirstChoiceWithTheCountryThatWasThere() {
        var countries = ComparedCountries(saved: "", keywordCountry: "us")
        countries.add("de")

        #expect(countries.codes == ["us", "de"])
        #expect(ComparedCountries(saved: countries.saved, keywordCountry: "us").codes == ["us", "de"])
    }

    @Test
    func putsTheCountryOfAnotherKeywordInFrontWithoutRememberingIt() {
        var countries = ComparedCountries(saved: "us,de", keywordCountry: "jp")
        #expect(countries.codes == ["jp", "us", "de"])

        countries.add("fr")

        #expect(countries.codes == ["jp", "us", "de", "fr"])
        #expect(countries.saved == "us,de,fr")
    }

    @Test
    func hidesTheCountryOfTheKeywordWhenItIsRemoved() {
        var countries = ComparedCountries(saved: "us,de", keywordCountry: "jp")
        countries.remove("jp")

        #expect(countries.codes == ["us", "de"])
        #expect(countries.saved == "us,de")

        countries.add("jp")
        #expect(countries.codes == ["us", "de", "jp"])
        #expect(countries.saved == "us,de,jp")
    }

    @Test
    func holdsFiveCountriesAtMost() {
        var countries = ComparedCountries(saved: "us,gb,de,fr,it", keywordCountry: "jp")
        #expect(countries.codes == ["jp", "us", "gb", "de", "fr"])
        #expect(!countries.canAdd)

        countries.add("es")
        #expect(countries.saved == "us,gb,de,fr,it")

        countries.remove("jp")
        #expect(countries.codes == ["us", "gb", "de", "fr", "it"])
    }

    @Test
    func keepsTheLastCountry() {
        var countries = ComparedCountries(saved: "us,de", keywordCountry: "us")
        countries.remove("us")
        #expect(countries.codes == ["de"])

        countries.remove("de")
        #expect(countries.codes == ["de"])
    }

    @Test
    func ignoresUnknownAndRepeatedCodes() {
        let countries = ComparedCountries(saved: "us,xx,de,us,", keywordCountry: "us")

        #expect(countries.codes == ["us", "de"])
    }

    @Test
    func writesCountryNamesTheWayPeopleSayThem() {
        #expect(CountryNames.inSentence(["de"]) == "Germany")
        #expect(CountryNames.inSentence(["us", "jp"]) == "the United States and Japan")
        #expect(CountryNames.inSentence(["nl", "do", "fr"]) == "the Netherlands, the Dominican Republic and France")
    }
}
