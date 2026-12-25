import Foundation
import Testing
@testable import OpenASO

struct CountrySectionsTests {
    @Test
    func countriesWithTheHighestNumbersComeFirst() {
        let sections = CountrySections(counts: ["de": 6, "us": 15, "gb": 6])

        #expect(sections.used.map(\.code) == ["us", "de", "gb"])
        #expect(sections.others.count == StorefrontCatalog.definitions.count - 3)
        #expect(sections.others.map(\.name) == sections.others.map(\.name).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        })
    }

    @Test
    func searchFindsNamesAndCodes() {
        #expect(CountrySections(searchText: "germ").all.map(\.code) == ["de"])
        #expect(CountrySections(searchText: " CH ").all.contains { $0.code == "ch" })
        #expect(CountrySections(searchText: "xyz").all.isEmpty)
    }

    @Test
    func namesThatStartWithTheSearchComeFirst() {
        let codes = CountrySections(searchText: "ger").all.map(\.code)

        #expect(codes.first == "de")
        #expect(codes.contains("dz"))
    }

    @Test
    func pinnedCountriesStayDuringASearch() {
        let sections = CountrySections(searchText: "france", pinned: ["us"])

        #expect(sections.used.map(\.code) == ["us"])
        #expect(sections.others.map(\.code) == ["fr"])
    }

    @Test
    func leavesOutCountriesThatWereChosenBefore() {
        let sections = CountrySections(counts: ["us": 15, "de": 6], excluded: ["de", "fr"])

        #expect(sections.used.map(\.code) == ["us"])
        #expect(sections.others.count == StorefrontCatalog.definitions.count - 3)
        #expect(!sections.others.contains { $0.code == "fr" })
    }

    @Test
    func pinnedCountriesStayAboveCountriesWithKeywords() {
        let sections = CountrySections(counts: ["us": 15, "de": 6], pinned: ["al", "de"])

        #expect(sections.used.map(\.code) == ["de", "al", "us"])
    }

    @Test
    func countriesHaveTheirNameInTheLanguageOfTheMac() {
        #expect(CountrySections.names(in: "de-DE")["de"] == "Deutschland")
        #expect(CountrySections.names(in: "de-DE")["se"] == "Schweden")
    }

    @Test
    func aCodeFindsItsCountryFirst() {
        #expect(CountrySections(searchText: "de").all.first?.code == "de")
        #expect(CountryCounts(title: "Keywords", values: ["de": 1]).text(for: "de") == "1 keyword")
        #expect(CountryCounts(title: "Keywords", values: ["de": 1]).text(for: "fr") == "0 keywords")
    }

    @Test
    func unknownCodesStillGetAName() {
        #expect(StorefrontCatalog.country("US").name == "United States")
        #expect(StorefrontCatalog.country("aq").name == Locale.current.localizedString(forRegionCode: "aq"))
        #expect(StorefrontCatalog.country("??").name == "??")
    }
}

struct KeywordListTests {
    @Test
    func readsLinesAndCommasAndDropsRepeats() {
        let text = " meeting notes, ai notetaker\n\nMeeting Notes\r\nvoice memo,,"

        #expect(KeywordList.keywords(in: text) == ["meeting notes", "ai notetaker", "voice memo"])
        #expect(KeywordList.keywords(in: " \n, ") == [])
    }

    @Test
    func tabsSeparateKeywordsAndSpacesAreCleanedUp() {
        #expect(KeywordList.keywords(in: "ai  notes\tvoice\u{00A0}memo \t") == ["ai notes", "voice memo"])
    }

    @Test
    func onlyTheCaseIsIgnored() {
        #expect(KeywordList.keywords(in: "Café, cafe, CAFÉ, cafe\u{301}") == ["Café", "cafe"])
        // The database compares bytes.
        #expect(KeywordList.keywords(in: "cafe\u{301}").first.map { Array($0.utf8) } == Array("caf\u{E9}".utf8))
    }

    @Test
    func addsAKeywordOnItsOwnLine() {
        #expect(KeywordList.adding("notes", to: "") == "notes")
        #expect(KeywordList.adding("notes", to: "voice memo\n") == "voice memo\nnotes")
    }
}

struct DisplayTextTests {
    @Test(arguments: [
        (0, "just now"), (59, "just now"), (60, "1m ago"), (3599, "59m ago"), (3600, "1h ago"),
        (86_399, "23h ago"), (86_400, "1d ago"), (7 * 86_400, "1w ago"), (40 * 86_400, "1mo ago"),
        (364 * 86_400, "12mo ago"), (800 * 86_400, "2y ago"),
    ])
    func ageUsesTheLargestUnit(seconds: Int, expected: String) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        #expect(DisplayText.age(of: now - TimeInterval(seconds), now: now) == expected)
    }

    @Test(arguments: [
        (0, "just now"), (60, "1 minute ago"), (23 * 60, "23 minutes ago"), (3600, "1 hour ago"), (3 * 86_400, "3 days ago")
    ])
    func voiceOverHearsTheAgeInWords(seconds: Int, expected: String) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        #expect(DisplayText.spokenAge(of: now - TimeInterval(seconds), now: now) == expected)
    }

    @Test
    func countsUseTheRightForm() {
        #expect(DisplayText.count(1, "keyword") == "1 keyword")
        #expect(DisplayText.count(0, "keyword") == "0 keywords")
        #expect(DisplayText.count(2, "country", "countries") == "2 countries")
    }

    @Test(arguments: [
        ("Granola - AI Meeting Notes", "Granola"), ("Minutes: AI Meeting Note Taker", "Minutes"),
        ("Notes – Voice: Memos", "Notes"), ("Things 3", "Things 3"), ("1-800 Notes", "1-800 Notes"), (" - Notes", " - Notes"),
    ])
    func aShortAppNameEndsBeforeTheDescription(name: String, expected: String) {
        #expect(DisplayText.shortAppName(name) == expected)
    }
}

struct DiscardQuestionTests {
    @Test
    func onlyNewNotesNeedAQuestion() {
        #expect(DiscardQuestion.notes("Tested in May\n", saved: "Tested in May ") == nil)
        #expect(DiscardQuestion.notes("  ", saved: "") == nil)
        #expect(DiscardQuestion.notes("Tested in May", saved: "")?.message == "The text you wrote will be lost.")
        #expect(DiscardQuestion.notes("", saved: "Tested in May")?.message == "What you saved before stays as it is.")
    }

    @Test
    func aFewKeywordsNeedNoQuestion() {
        #expect(DiscardQuestion.keywords(3) == nil)
        #expect(DiscardQuestion.keywords(4)?.message == "The 4 keywords you typed won't be added.")
    }
}

@MainActor
struct UndoOfferTests {
    @Test
    func undoRestoresOnce() {
        let offer = UndoOffer()
        var restored = 0
        offer.show("3 keywords deleted", undoManager: nil) { restored += 1 }
        #expect(offer.message == "3 keywords deleted")

        offer.undo()
        offer.undo()

        #expect(restored == 1)
        #expect(offer.message == nil)
    }

    @Test
    func voiceOverReadsWholeSentences() {
        let offer = UndoOffer()
        offer.show("3 keywords deleted", undoManager: nil) {}
        #expect(offer.spokenText == "3 keywords deleted. Undo is available for ten seconds.")
        offer.show("3 keywords imported. Ranks are being checked.", undoManager: nil) {}
        #expect(offer.spokenText == "3 keywords imported. Ranks are being checked. Undo is available for ten seconds.")
        offer.tell("Copied")
        #expect(offer.spokenText == "Copied")
    }

    @Test
    func aMessageCanLeadToWhatWasDone() {
        let undoManager = UndoManager()
        let offer = UndoOffer()
        var restored = 0
        offer.show("3 keywords deleted", undoManager: undoManager) { restored += 1 }
        #expect(offer.actionTitle == "Undo")

        var shown = 0
        offer.tell("3 keywords copied to Germany", actionTitle: "Show") { shown += 1 }
        #expect(offer.message == "3 keywords copied to Germany")
        #expect(offer.actionTitle == "Show")
        // The undo command has nothing left to do.
        undoManager.undo()
        #expect(restored == 0)
        #expect(shown == 0)

        offer.undo()
        #expect(shown == 1)
        #expect(offer.message == nil)

        offer.tell("Nothing copied")
        #expect(offer.actionTitle == nil)
    }

    @Test
    func theUndoCommandRestoresToo() {
        let undoManager = UndoManager()
        let offer = UndoOffer()
        var restored = 0
        offer.show("App deleted", undoManager: undoManager) { restored += 1 }
        #expect(undoManager.canUndo)

        undoManager.undo()

        #expect(restored == 1)
        #expect(offer.message == nil)
        #expect(!undoManager.canUndo)
    }

    @Test
    func theUndoCommandWorksWhenTheViewThatOfferedItIsGone() async throws {
        let undoManager = UndoManager()
        var offer: UndoOffer? = UndoOffer()
        weak let remains = offer
        var restored = 0
        offer?.show("App deleted", undoManager: undoManager) { restored += 1 }
        offer = nil

        undoManager.undo()

        #expect(restored == 1)
        try await eventually { remains == nil }
    }

    @Test
    func theOfferEndsByItself() async throws {
        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        let offer = UndoOffer()
        undoManager.beginUndoGrouping()
        offer.show("App deleted", for: .milliseconds(10), undoManager: undoManager) {}
        undoManager.endUndoGrouping()
        #expect(undoManager.canUndo)

        try await eventually { offer.message == nil }

        #expect(!undoManager.canUndo)
    }
}

@MainActor
struct MainNavigationTests {
    private let defaults: UserDefaults
    private let first = TrackedApp(appStoreID: 1, bundleID: nil, name: "Granola", sellerName: nil, defaultPlatform: .iphone)
    private let second = TrackedApp(appStoreID: 2, bundleID: nil, name: "Otter", sellerName: nil, defaultPlatform: .iphone)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "MainNavigationTests-\(UUID().uuidString)"))
    }

    @Test
    func opensTheAppFromLastTime() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.update(apps: [first, second])
        #expect(navigation.selectedApp === first)
        navigation.open(second)

        let nextLaunch = MainNavigation(defaults: defaults)
        nextLaunch.update(apps: [first, second])

        #expect(nextLaunch.selectedApp === second)
    }

    @Test
    func opensARequestedAppAsSoonAsItIsThere() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.update(apps: [first])
        navigation.open(.keywordResearch)

        navigation.openApp(withID: 2)
        navigation.update(apps: [first])
        #expect(navigation.page == .keywordResearch)

        navigation.update(apps: [first, second])
        #expect(navigation.page == .app)
        #expect(navigation.selectedApp === second)
        #expect(navigation.requestedAppStoreID == nil)
    }

    @Test
    func countsAnAppThatIsAskedForAgain() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.update(apps: [first, second])
        #expect(navigation.openCount == 1)

        navigation.openApp(withID: 1)
        navigation.update(apps: [first, second])
        #expect(navigation.selectedApp === first)
        #expect(navigation.openCount == 2)

        navigation.update(apps: [first, second])
        navigation.open(.appleAds)
        #expect(navigation.openCount == 2)
    }

    @Test
    func anotherPageKeepsTheApp() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.open(first)
        navigation.open(.appleAds)

        #expect(navigation.listSelection == nil)
        navigation.listSelection = nil
        #expect(navigation.selectedApp === first)

        navigation.listSelection = second
        #expect(navigation.page == .app)
        #expect(navigation.selectedApp === second)
    }

    @Test
    func aCancelledKeywordDraftGoesBackToItsPage() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.open(.appleAds)

        navigation.addKeywords(["meeting notes"], in: "de", to: second)
        #expect(navigation.selectedApp === second)
        #expect(navigation.page == .app)
        #expect(navigation.keywordDraft?.keywords == ["meeting notes"])

        navigation.closeKeywordDraft(didAdd: false)
        #expect(navigation.page == .appleAds)
        #expect(navigation.keywordDraft == nil)
    }

    @Test
    func theSelectedKeywordsStayWhileAnotherPageIsOpen() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.open(first)
        navigation.keywordSelection = MainNavigation.KeywordSelection([("meeting notes", "de")])

        navigation.open(.appleAds)
        navigation.open(first)
        #expect(navigation.keywordSelection?.keywords == ["meeting notes"])

        navigation.open(second)
        #expect(navigation.keywordSelection == nil)
    }

    @Test
    func selectedKeywordsHaveTheCountryThatMostOfThemHave() {
        let selection = MainNavigation.KeywordSelection([
            ("meeting notes", "us"), ("Voice Memo", "de"), ("voice memo", "fr"), ("ai notetaker", "de")
        ])

        #expect(selection?.keywords == ["meeting notes", "Voice Memo", "ai notetaker"])
        #expect(selection?.storefrontCode == "de")
        #expect(MainNavigation.KeywordSelection([("a", "us"), ("b", "de")])?.storefrontCode == "us")
        #expect(MainNavigation.KeywordSelection([]) == nil)
    }

    @Test
    func addedKeywordsKeepTheAppOpen() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.open(.appleAds)

        navigation.addKeywords(["meeting notes"], in: nil, to: second)
        navigation.closeKeywordDraft(didAdd: true)
        #expect(navigation.page == .app)

        navigation.open(.keywordResearch)
        navigation.closeKeywordDraft(didAdd: false)
        #expect(navigation.page == .keywordResearch)
    }

    @Test
    func aDeletedAppIsReplacedWithoutLeavingThePage() {
        let navigation = MainNavigation(defaults: defaults)
        navigation.open(second)
        navigation.open(.appleAds)

        navigation.update(apps: [first])
        #expect(navigation.selectedApp === first)
        #expect(navigation.page == .appleAds)

        navigation.update(apps: [])
        #expect(navigation.selectedApp == nil)
    }
}
