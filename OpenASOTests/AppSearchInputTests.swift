import Testing
@testable import OpenASO

struct AppSearchInputTests {
    @Test(arguments: [
        "361309726",
        " 361309726\n",
        "id361309726",
        "ID361309726",
        "https://apps.apple.com/app/id361309726",
        "http://apps.apple.com/app/id361309726",
        "apps.apple.com/app/pages-create-documents/id361309726",
        "HTTPS://APPS.APPLE.COM/app/id361309726",
        "https://itunes.apple.com/app/id361309726?mt=8",
        "itms-apps://itunes.apple.com/app/apple-store/id361309726?mt=8",
        "macappstore://apps.apple.com/app/id361309726",
        "https://apps.apple.com/app/id-photo-maker/id361309726/",
        "https://apps.apple.com/app/id361309726#details",
    ])
    func findsTheAppInNumbersAndLinks(text: String) {
        #expect(AppSearchInput(text) == .app(id: 361_309_726, countryInLink: nil))
    }

    @Test(arguments: [
        ("https://apps.apple.com/us/app/pages-create-documents/id361309726", "us"),
        ("https://apps.apple.com/de/app/pages/id361309726?mt=12&uo=4&l=en-GB", "de"),
        ("apps.apple.com/JP/app/id361309726", "jp"),
        ("https://apps.apple.com/jp/app/文書作成/id361309726", "jp"),
        ("https://apps.apple.com/zz/app/pages/id361309726", nil),
    ])
    func remembersTheCountryOfALink(text: String, country: String?) {
        #expect(AppSearchInput(text) == .app(id: 361_309_726, countryInLink: country))
    }

    @Test(arguments: [
        "Pages: Create Documents https://apps.apple.com/us/app/pages/id361309726",
        "Have a look at Pages:\nhttps://apps.apple.com/us/app/pages/id361309726.",
        "<https://apps.apple.com/us/app/pages/id361309726>",
        "“https://apps.apple.com/us/app/pages/id361309726”",
        "[Pages](https://apps.apple.com/us/app/pages/id361309726)",
        "https://example.com and apps.apple.com/us/app/pages/id361309726",
    ])
    func findsTheLinkInPastedText(text: String) {
        #expect(AppSearchInput(text) == .app(id: 361_309_726, countryInLink: "us"))
    }

    @Test(arguments: [
        "Otter", "2048", "12345678", "12345678901", "24/7 Fitness", "AC/DC", "Booking.com", "monday.com", "ID.me", "id Software",
        "id123", "identity360", "A.I. Chat", "v1.2/beta", "Pages 361309726", "会議メモ",
    ])
    func everythingElseIsAName(text: String) {
        #expect(AppSearchInput(text) == .name(text))
    }

    @Test
    func aNameLosesTheSpaceAroundIt() {
        #expect(AppSearchInput("  meeting \n notes ") == .name("meeting notes"))
    }

    @Test(arguments: ["", "  ", "\n"])
    func withoutTextThereIsNothingToSearch(text: String) {
        #expect(AppSearchInput(text) == nil)
    }

    @Test(arguments: [
        ("https://apps.apple.com/us/developer/apple/id284417353", AppSearchInput.UnsupportedLink.developer),
        ("apps.apple.com/developer/id284417353?see-all=i-phonei-pad-apps", .developer),
        ("https://apps.apple.com/us/story/id1441164530", .story),
        ("https://apps.apple.com/us/iphone/story/id1441164530", .story),
        ("https://apps.apple.com/us/charts/iphone/top-free-apps/36", .otherAppStorePage),
        ("https://apps.apple.com/us/app-bundle/id916366645", .otherAppStorePage),
        ("https://apps.apple.com/us/app/pages", .otherAppStorePage),
        ("https://apps.apple.com/app/id0", .otherAppStorePage),
        ("https://apps.apple.com/app/id9223372036854775808", .otherAppStorePage),
        ("https://apps.apple.com", .otherAppStorePage),
        ("apps.apple.com", .otherAppStorePage),
        ("https://example.com/us/app/pages/id361309726", .otherWebsite),
        ("https://apps.apple.com.example.com/app/id361309726", .otherWebsite),
        ("www.example.com", .otherWebsite),
        ("play.google.com/store/apps/details", .otherWebsite),
        ("https://", .otherWebsite),
    ])
    func otherLinksAreExplained(text: String, link: AppSearchInput.UnsupportedLink) {
        #expect(AppSearchInput(text) == .unsupported(link))
    }
}
