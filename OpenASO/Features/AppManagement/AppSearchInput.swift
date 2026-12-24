import Foundation

/// What somebody typed or pasted to find an app.
enum AppSearchInput: Hashable, Sendable {
    case name(String)
    /// One app by its ID. A link can also name a country, such as "de".
    case app(id: Int64, countryInLink: String?)
    case unsupported(UnsupportedLink)

    /// A link that doesn't lead to an app.
    enum UnsupportedLink: Hashable, Sendable {
        case developer
        case story
        case otherAppStorePage
        case otherWebsite
    }

    /// Nil when there is nothing to search for.
    init?(_ text: String) {
        let text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }

        // The link can stand in the middle of other text, such as the name of the app.
        // Other addresses begin with "https://" or "www.", or have a path after the domain.
        if let link = text.firstMatch(of: /(?i)\b(?:apps|itunes)\.apple\.com(\/[^\s?#]*)?(?![\w.-])/) {
            self = Self.appStorePage(path: link.1?.lowercased() ?? "")
        } else if text.contains(/(?i)\w:\/\/|(?:^|\s)www\.|(?:^|\s)(?:[a-z0-9-]+\.)+[a-z]{2,}\//) {
            self = .unsupported(.otherWebsite)
        } else if let id = text.wholeMatch(of: /(?i)(?:id)?([0-9]{9,10})/).flatMap({ Int64($0.1) }) {
            self = .app(id: id, countryInLink: nil)
        } else {
            self = .name(text)
        }
    }

    /// Reads paths such as "/de/app/pages/id361309726", "/us/developer/apple/id284417353"
    /// and "/us/iphone/story/id1441164530". The country is not always there.
    private static func appStorePage(path: String) -> AppSearchInput {
        let parts = path.split(separator: "/").map(String.init)
        switch parts.first(where: { ["app", "developer", "story"].contains($0) }) {
        case "app":
            // The name of an app can start with "id" too, so the last ID counts.
            let id = path.matches(of: /\/id([0-9]+)(?![0-9a-z])/).last.flatMap { Int64($0.1) } ?? 0
            guard id > 0 else { return .unsupported(.otherAppStorePage) }
            return .app(id: id, countryInLink: parts.first.flatMap { StorefrontCatalog.definitionsByCode[$0]?.code })
        case "developer":
            return .unsupported(.developer)
        case "story":
            return .unsupported(.story)
        default:
            return .unsupported(.otherAppStorePage)
        }
    }
}

extension AppSearchInput.UnsupportedLink {
    var message: String {
        switch self {
        case .developer:
            "This link leads to a developer, not to an app. Open the app in the App Store and copy its link."
        case .story:
            "This link leads to a story in the App Store, not to an app. Open the app in the App Store and copy its link."
        case .otherAppStorePage:
            "This link doesn't lead to an app. Open the app in the App Store and copy its link."
        case .otherWebsite:
            "This link doesn't lead to the App Store. Paste a link from apps.apple.com, or type the app's name."
        }
    }
}
