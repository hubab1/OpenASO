import Foundation
import Testing
@testable import OpenASO

/// The words around copying and deleting keywords.
@MainActor
struct KeywordEditingTests {
    // MARK: - Copying

    @Test
    func theSameKeywordFromTwoCountriesIsCopiedOnce() {
        let rows = [
            makeKeywordRow("meeting notes", storefront: "us", notes: "In the title"),
            makeKeywordRow("meeting notes", storefront: "gb"),
            makeKeywordRow("meeting notes", storefront: "gb", platform: .ipad)
        ]
        let copies = KeywordCopies(of: rows, to: "de")
        #expect(copies.keywords.map(\.storefront) == ["de", "de"])
        #expect(copies.keywords.map(\.platform) == [.iphone, .ipad])
        #expect(copies.keywords.map(\.notes) == ["In the title", ""])

        #expect(copies.hasNewKeywords(for: 1, trackedIDs: Set(rows.map(\.id))))
        let trackedIDs = Set(copies.keywords.map { $0.trackIdentityKey(appStoreID: 1) })
        #expect(!copies.hasNewKeywords(for: 1, trackedIDs: trackedIDs))
        #expect(copies.hasNewKeywords(for: 2, trackedIDs: trackedIDs))
    }

    @Test
    func theMessageCountsWhatWasCopied() {
        let rows = ["one", "two", "three", "four"].map { makeKeywordRow($0) }
        let copies = KeywordCopies(of: rows, to: "de")
        #expect(copies.message(addedCount: 4) == "4 keywords copied to Germany")
        #expect(copies.message(addedCount: 3) == "3 keywords copied to Germany, 1 was already there")
        #expect(copies.message(addedCount: 1) == "1 keyword copied to Germany, 3 were already there")
        #expect(copies.message(addedCount: 0) == "Nothing copied, because these keywords are already in Germany")
        let single = KeywordCopies(of: [rows[0]], to: "de")
        #expect(single.message(addedCount: 1) == "1 keyword copied to Germany")
        #expect(single.message(addedCount: 0) == "Nothing copied, because the keyword is already in Germany")
    }

    // MARK: - Deleting

    @Test
    func theQuestionNamesASingleKeyword() {
        let deletion = KeywordDeletion(keywords: [makeKeywordRow("ai notes", storefront: "de")])
        #expect(deletion.title == "Delete “ai notes” in Germany?")
        #expect(deletion.message == "The saved ranks stay. They are back when you add the keyword again.")
        #expect(deletion.buttonTitle == "Delete Keyword")
        #expect(deletion.doneText == "“ai notes” deleted")

        let onIPad = KeywordDeletion(keywords: [makeKeywordRow("ai notes", storefront: "de", platform: .ipad, notes: "New")])
        #expect(onIPad.title == "Delete “ai notes” in Germany on iPad?")
        #expect(onIPad.message.hasPrefix("Its notes are deleted too. "))

        let inTheUS = KeywordDeletion(keywords: [makeKeywordRow("ai notes", storefront: "us")])
        #expect(inTheUS.title == "Delete “ai notes” in the United States?")
    }

    @Test(arguments: [
        (0, "The saved ranks stay."), (1, "1 of them has notes, which are deleted too. "),
        (2, "2 of them have notes, which are deleted too. "), (3, "Their notes are deleted too. ")
    ])
    func theQuestionSaysHowManyNotesAreLost(noteCount: Int, text: String) {
        let keywords = (0..<3).map { makeKeywordRow("keyword \($0)", notes: $0 < noteCount ? "Note" : "") }
        let deletion = KeywordDeletion(keywords: keywords)
        #expect(deletion.title == "Delete 3 keywords?")
        #expect(deletion.message.hasPrefix(text))
        #expect(deletion.message.hasSuffix("The saved ranks stay. They are back when you add the keywords again."))
        #expect(deletion.buttonTitle == "Delete 3 Keywords")
        #expect(deletion.doneText == "3 keywords deleted")
        #expect(deletion.ids.count == 3)
    }
}
