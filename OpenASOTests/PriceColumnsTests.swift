import Foundation
import Testing
@testable import OpenASO

struct PriceColumnsTests {
    @Test(arguments: [940, 1_180, 1_800])
    func fiveCountriesFitBesideTheNames(width: CGFloat) {
        let countries = ["us", "gb", "de", "jp", "fr"]
        let columns = PriceColumns(width: width, countries: countries)
        let others = 2 * PriceColumns.margin + PriceColumns.nameStart + CGFloat(countries.count) * columns.countryWidth

        #expect(columns.countryWidth >= 94)
        #expect(width - others >= PriceColumns.nameWidth)
    }

    @Test
    func oneCountryDoesNotStretchOverTheWholeWidth() {
        #expect(PriceColumns(width: 1_180, countries: ["us"]).countryWidth == 200)
    }

    @Test
    func writesAllTitlesAsCodesWhenOneNameDoesNotFit() {
        #expect(!PriceColumns(width: 1_100, countries: ["us", "gb", "de", "jp"]).hasCompactTitles)
        #expect(PriceColumns(width: 1_100, countries: ["us", "gb", "de", "ba"]).hasCompactTitles)
        #expect(PriceColumns(width: 940, countries: ["us", "gb", "de", "jp", "fr"]).hasCompactTitles)
    }
}
