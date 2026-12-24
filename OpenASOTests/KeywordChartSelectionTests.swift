import Testing
@testable import OpenASO

struct KeywordChartSelectionTests {
    @Test
    func keywordsKeepTheirPlaceWhenAnotherOneIsTakenOut() {
        var selection = KeywordChartSelection(places: ["a", "b", "c"])
        selection.remove("b")
        #expect(selection.place(of: "a") == 0)
        #expect(selection.place(of: "b") == nil)
        #expect(selection.place(of: "c") == 2)
        #expect(selection.placesByKeyword == [ExactText("a"): 0, ExactText("c"): 2])
    }

    @Test
    func aNewKeywordTakesTheFirstFreePlace() {
        var selection = KeywordChartSelection(places: ["a", "b", "c"])
        selection.remove("b")
        selection.insert("d")
        selection.insert("e")
        #expect(selection.places.map(\.value) == ["a", "d", "c", "e"])
        selection.insert("a")
        #expect(selection.places.map(\.value) == ["a", "d", "c", "e"])
    }

    @Test
    func freePlacesAtTheEndAreForgotten() {
        var selection = KeywordChartSelection(places: ["a", "b", "c"])
        selection.remove("b")
        selection.remove("c")
        #expect(selection.places.map(\.value) == ["a"])
        selection.remove("a")
        #expect(selection.isEmpty)
        #expect(selection.places.isEmpty)
    }

    @Test
    func anotherSpellingOfTheSameLettersIsAnotherKeyword() {
        let (short, long) = ("caf\u{e9}", "cafe\u{301}")
        var selection = KeywordChartSelection(places: [short])
        #expect(selection.place(of: long) == nil)
        selection.insert(long)
        #expect(selection.placesByKeyword == [ExactText(short): 0, ExactText(long): 1])
        selection.remove(short)
        #expect(selection.place(of: long) == 1)
    }

    @Test
    func anEmptyTextIsNoKeyword() {
        var selection = KeywordChartSelection(places: ["a", "", "c"])
        #expect(selection.place(of: "") == nil)
        selection.insert("")
        selection.remove("")
        #expect(selection.places.map(\.value) == ["a", "", "c"])
    }
}
