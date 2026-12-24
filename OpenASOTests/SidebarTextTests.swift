import Foundation
import Testing
@testable import OpenASO

/// What the sidebar says.
@MainActor
struct SidebarTextTests {
    @Test(arguments: [
        (nil, "Its keywords and your notes will be deleted. Saved ranks stay on this Mac."),
        (0, "It has no keywords. Saved ratings and reviews stay on this Mac."),
        (1, "Its keyword and your notes will be deleted. Saved ranks stay on this Mac."),
        (36, "Its 36 keywords and your notes will be deleted. Saved ranks stay on this Mac.")
    ] as [(Int?, String)])
    func theQuestionNamesTheAppAndTheLoss(keywordCount: Int?, message: String) {
        let deletion = SidebarDeletion(app: 1, name: "Granola - AI Meeting Notes", keywordCount: keywordCount)
        #expect(deletion.title == "Delete “Granola - AI Meeting Notes”?")
        #expect(deletion.message == message)
        #expect(deletion.buttonTitle == "Delete App")
    }

    @Test
    func onlyAFolderWithAppsNeedsAQuestion() throws {
        #expect(SidebarDeletion(folder: UUID(), name: "Competitors", appCount: 0) == nil)
        let four = try #require(SidebarDeletion(folder: UUID(), name: "Competitors", appCount: 4))
        #expect(four.title == "Delete the folder “Competitors”?")
        #expect(four.message == "Its 4 apps stay and move out of the folder.")
        #expect(four.buttonTitle == "Delete Folder")
        let one = try #require(SidebarDeletion(folder: UUID(), name: "Competitors", appCount: 1))
        #expect(one.message == "Its app stays and moves out of the folder.")
    }

    @Test
    func theUndoMessageUsesTheShortName() {
        #expect(SidebarDeletion.doneMessage(appName: "Granola - AI Meeting Notes") == "Granola deleted")
    }

    @Test
    func theSecondLineCountsKeywords() {
        #expect(SidebarAppStatusLine.text(keywordCount: nil) == " ")
        #expect(SidebarAppStatusLine.text(keywordCount: 0) == "No keywords yet")
        #expect(SidebarAppStatusLine.text(keywordCount: 1) == "1 keyword")
        #expect(SidebarAppStatusLine.text(keywordCount: 36) == "36 keywords")
    }

    @Test
    func voiceOverHearsWhereTheOpenAppIs() {
        #expect(SidebarFolderRow.accessibilityLabel(name: "Competitors", isOpen: false, showsOpenApp: true)
            == "Competitors, folder, closed, contains the open app")
        #expect(SidebarFolderRow.accessibilityLabel(name: "Competitors", isOpen: true, showsOpenApp: false)
            == "Competitors, folder, open")
    }

    @Test
    func aFolderNameIsOnlyUsedOnce() {
        var draft = SidebarFolderDraft(name: " ", color: .blue)
        #expect(!draft.canBeSaved(takenNames: []))
        #expect(draft.nameProblem(takenNames: ["Own"]) == nil)
        draft.name = " competitors "
        #expect(draft.canBeSaved(takenNames: ["Own"]))
        #expect(!draft.canBeSaved(takenNames: ["Competitors"]))
        #expect(draft.nameProblem(takenNames: ["Competitors"]) == "There is already a folder “competitors”. Choose another name.")
    }

    @Test
    func theArrowKeysStopAtTheLastColor() {
        #expect(SidebarFolderColor.blue.next(1) == .cyan)
        #expect(SidebarFolderColor.blue.next(-1) == .blue)
        #expect(SidebarFolderColor.pink.next(1) == .pink)
    }
}
