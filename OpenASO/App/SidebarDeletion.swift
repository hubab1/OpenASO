import Foundation

/// The question before an app or a folder is deleted.
struct SidebarDeletion: Equatable {
    enum Target: Equatable {
        case app(Int64)
        case folder(UUID)
    }

    let target: Target
    let title: String
    let message: String
    let buttonTitle: String

    /// - Parameter keywordCount: Nil while the keywords are not counted yet.
    init(app id: Int64, name: String, keywordCount: Int?) {
        target = .app(id)
        title = "Delete “\(name)”?"
        buttonTitle = "Delete App"
        message = switch keywordCount {
        case nil: "Its keywords and your notes will be deleted. Saved ranks stay on this Mac."
        case 0: "It has no keywords. Saved ratings and reviews stay on this Mac."
        case 1: "Its keyword and your notes will be deleted. Saved ranks stay on this Mac."
        case let count?: "Its \(count.formatted()) keywords and your notes will be deleted. Saved ranks stay on this Mac."
        }
    }

    /// Nil for an empty folder, which is deleted without a question.
    init?(folder id: UUID, name: String, appCount: Int) {
        guard appCount > 0 else { return nil }
        target = .folder(id)
        title = "Delete the folder “\(name)”?"
        buttonTitle = "Delete Folder"
        message = appCount == 1
            ? "Its app stays and moves out of the folder."
            : "Its \(appCount.formatted()) apps stay and move out of the folder."
    }

    static func doneMessage(appName: String) -> String {
        "\(DisplayText.shortAppName(appName)) deleted"
    }
}
