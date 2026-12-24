import Foundation

/// Where an answer to a review is. The first two are Apple's own codes.
enum ReviewReplyState: String, Sendable {
    case published = "PUBLISHED"
    case waiting = "PENDING_PUBLISH"
    /// Apple does not have it any more: it was refused, or deleted in App Store Connect.
    case removed = "REMOVED"

    /// - Parameter code: What is stored. An unknown code means that the answer is on its way.
    init?(code: String?) {
        guard let code else { return nil }
        self = Self(rawValue: code.uppercased()) ?? .waiting
    }

    var text: String {
        switch self {
        case .published: "Live on the App Store"
        case .waiting: "Sent. Can take up to 24 hours to appear."
        case .removed: "Not on the App Store. Apple refused this reply, or it was deleted in App Store Connect."
        }
    }
}

extension AppStorefrontReview {
    /// The card promises that an answer appears within this time, so until then
    /// it must not say that Apple refused it.
    private static let sendingTime: TimeInterval = 24 * 60 * 60

    /// Call this when Apple sends the review without the answer that is stored.
    /// The text stays, so that the person can read it and send it again.
    func replyIsMissing(at date: Date) {
        guard developerResponseID != nil,
              date.timeIntervalSince(developerResponseModifiedAt ?? .distantPast) > Self.sendingTime
        else { return }
        replyWasRemoved()
    }

    func replyWasRemoved() {
        if ReviewReplyState(code: developerResponseState) != .removed {
            developerResponseState = ReviewReplyState.removed.rawValue
        }
    }
}
