import Foundation

/// Checks an answer to a review before it goes to Apple.
struct ReviewReplyText: Equatable {
    /// More characters are refused by Apple.
    static let limit = 5_970
    /// The number of characters stays out of the way until this many are left.
    private static let warningDistance = 500

    var text: String
    private let sentText: String
    /// Whether the same text can go out again, because Apple does not have it any more.
    private let canRepeat: Bool

    /// - Parameter sentText: The answer that the review has already.
    init(sentText: String?, wasRemoved: Bool = false) {
        self.sentText = sentText ?? ""
        canRepeat = wasRemoved
        text = self.sentText
    }

    private var characterCount: Int { Self.trimmed(text).utf16.count }

    var hasChanges: Bool { Self.trimmed(text) != Self.trimmed(sentText) }
    var isTooLong: Bool { characterCount > Self.limit }
    var canBeSent: Bool { (hasChanges || canRepeat) && characterCount > 0 && !isTooLong }

    /// Nil while the text is far from the limit.
    var countText: String? {
        guard characterCount > Self.limit - Self.warningDistance else { return nil }
        let count = "\(characterCount.formatted()) of \(Self.limit.formatted()) characters"
        return isTooLong ? "\(count). Shorten your reply by \((characterCount - Self.limit).formatted())." : count
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
