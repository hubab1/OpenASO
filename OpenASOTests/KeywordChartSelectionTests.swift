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

/// What the chart shows before anyone chose keywords.
@MainActor
struct KeywordChartFirstChoiceTests {
    @Test
    func theChartStartsWithTheFiveKeywordsThatMovedMost() {
        let rows = [
            makeKeywordRow("still", ranks: [1, 1]),
            makeKeywordRow("up 1", ranks: [3, 2]),
            makeKeywordRow("up 9", ranks: [12, 3]),
            makeKeywordRow("down 4", ranks: [2, 6]),
            makeKeywordRow("up 2", ranks: [9, 7]),
            makeKeywordRow("down 20", ranks: [20, 40]),
            makeKeywordRow("up 3", ranks: [53, 50])
        ]
        // The first colour belongs to the best rank, not to the longest way.
        #expect(terms(KeywordChartSelection(initialFor: rows), in: rows) == ["up 9", "down 4", "up 2", "down 20", "up 3"])
    }

    @Test
    func lostAndNewKeywordsComeBeforeAllOthers() {
        let rows = (1...5).map { (rank: Int) in makeKeywordRow("up \(rank)", ranks: [90, rank]) } + [
            makeKeywordRow("new", ranks: [nil, 120]), makeKeywordRow("lost", ranks: [22, nil])
        ]
        let selection = KeywordChartSelection(initialFor: rows)
        #expect(terms(selection, in: rows) == ["up 1", "up 2", "up 3", "new", "lost"])
    }

    @Test
    func theBetterRankWinsBetweenEqualMoves() {
        let rows = [3, 5, 6, 8, 9, 12, 14].map { makeKeywordRow("rank \($0)", ranks: [$0 + 2, $0]) }
        #expect(terms(KeywordChartSelection(initialFor: rows.reversed()), in: rows)
            == ["rank 9", "rank 8", "rank 6", "rank 5", "rank 3"])
    }

    @Test
    func aSingleCheckNeverComesBeforeAKeywordThatMoved() {
        let moved = (1...3).map { makeKeywordRow("moved \($0)", ranks: [60 + $0, 50 + $0]) }
        let still = makeKeywordRow("still", ranks: [30, 30])
        let single = (1...4).map { (rank: Int) in makeKeywordRow("single \(rank)", ranks: [rank]) }
        let rows = single + [still] + moved
        #expect(terms(KeywordChartSelection(initialFor: rows), in: rows)
            == ["single 1", "still", "moved 1", "moved 2", "moved 3"])
    }

    @Test
    func keywordsWithoutAnyRankAreLeftOut() {
        let rows = [makeKeywordRow("lost long ago", ranks: [nil, nil]), makeKeywordRow("never checked"), makeKeywordRow("found", ranks: [8])]
        #expect(terms(KeywordChartSelection(initialFor: rows), in: rows) == ["found"])
        #expect(KeywordChartSelection(initialFor: []).isEmpty)
    }

    @Test
    func theChoiceIsTheSameEveryTime() {
        // Nothing but the order of the rows tells these apart.
        let rows = (1...40).map { makeKeywordRow("keyword \($0)", ranks: [9, 7]) }
        let expected = KeywordChartSelection(initialFor: rows)
        #expect(terms(expected, in: rows) == (1...5).map { "keyword \($0)" })
        for _ in 0..<20 { #expect(KeywordChartSelection(initialFor: rows) == expected) }
    }

    @Test
    func aFilterDoesNotChangeTheColours() {
        let rows = (1...8).map { makeKeywordRow("keyword \($0)", ranks: [$0 * 3, $0]) }
        let selection = KeywordChartSelection(initialFor: rows)
        for hidden in 0..<7 {
            #expect(KeywordChartSelection(initialFor: rows, visible: Array(rows[hidden...])) == selection)
        }
    }

    @Test
    func aFilterThatHidesTheWholeChartGetsItsOwn() {
        let rows = (1...8).map { makeKeywordRow("keyword \($0)", ranks: [$0 * 3, $0]) }
        // Keywords 4 to 8 moved most.
        let selection = KeywordChartSelection(initialFor: rows, visible: Array(rows[...2]))
        #expect(terms(selection, in: rows) == ["keyword 1", "keyword 2", "keyword 3"])
        #expect(KeywordChartSelection(initialFor: rows, visible: []).isEmpty)
    }

    /// The words of the keywords in the order of their places.
    private func terms(_ selection: KeywordChartSelection, in rows: [KeywordWorkspaceRow]) -> [String] {
        selection.places.compactMap { id in rows.first(where: \.id, isExactly: id.value)?.track.term }
    }
}
