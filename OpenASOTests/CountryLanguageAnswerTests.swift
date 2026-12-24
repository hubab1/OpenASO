import Testing
@testable import OpenASO

struct CountryLanguageAnswerTests {
    @Test(arguments: [
        (["EN"], "en-US", "Yes"),
        (["EN", "FR"], "en-US", "Yes"),
        (["FR", "DE"], "en-US", "No"),
        (["pt-BR"], "pt-PT", "Yes"),
        (["ZH"], "zh-Hant-TW", "Yes"),
        ([], "en-US", "–"),
        (["EN"], nil, "–"),
    ])
    func theAnswerDependsOnTheMainLanguageOfTheCountry(languages: [String], country: String?, text: String) {
        #expect(CountryLanguageAnswer(appLanguageCodes: languages, countryLanguageCode: country).text == text)
    }

    @Test
    func sortingPutsEveryYesAboveEveryNoAndMoreLanguagesFirst() throws {
        func sortValue(_ languages: [String]) throws -> Int {
            let answer = CountryLanguageAnswer(appLanguageCodes: languages, countryLanguageCode: "ja-JP")
            return try #require(answer.sortValue)
        }

        #expect(try sortValue(["JA"]) > sortValue(["EN", "FR", "DE", "ES", "IT", "NL"]))
        #expect(try sortValue(["JA", "EN"]) > sortValue(["JA"]))
        #expect(try sortValue(["EN", "FR"]) > sortValue(["EN"]))
        #expect(CountryLanguageAnswer(appLanguageCodes: [], countryLanguageCode: "ja-JP").sortValue == nil)
    }

    @Test
    func theTooltipNamesTheLanguages() {
        func explanation(_ languages: [String]) -> String {
            CountryLanguageAnswer(appLanguageCodes: languages, countryLanguageCode: "en-GB").explanation
        }

        #expect(explanation(["EN"]) == "Only in English")
        #expect(explanation(["FR", "EN"]) == "In English. All languages: English, French")
        #expect(explanation(["FR", "DE", "fr"]) == "Not in English. Languages: French, German")
        #expect(explanation([]) == "The languages of this app are not known yet.")
    }
}
