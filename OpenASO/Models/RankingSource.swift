import Foundation

/// Where the ranks of one check come from.
///
/// The App Store's own search page shows only its first apps, in the order a
/// person sees them. The apps below come from Apple's search service, which
/// can order apps differently. A check is saved with the text of `rawValue`.
enum RankingSource: Hashable, Sendable {
    /// All ranks are from the App Store's page.
    case appStoreWeb
    /// The ranks up to this number are from the App Store's page, all others
    /// from Apple's search service.
    case appStoreWebFirst(Int)
    /// All ranks are from Apple's search service.
    case iTunesFallback
    /// The rank was in a file that a person imported. Nobody knows which list
    /// it is from.
    case importedFile

    /// Tells where the rank of an app comes from. Pass nil for an app that is
    /// not among the results.
    func isFromAppStorePage(rank: Int?) -> Bool {
        switch self {
        case .appStoreWeb: true
        case .appStoreWebFirst(let count): rank.map { $0 <= count } ?? false
        case .iTunesFallback, .importedFile: false
        }
    }

    /// The source of one rank: the App Store's page or the search service.
    func origin(ofRank rank: Int?) -> RankingSource {
        if self == .importedFile { return self }
        return isFromAppStorePage(rank: rank) ? .appStoreWeb : .iTunesFallback
    }

    var displayName: String {
        switch self {
        case .appStoreWeb, .appStoreWebFirst: "App Store"
        case .iTunesFallback: "Apple's search service"
        case .importedFile: "Imported file"
        }
    }
}

extension RankingSource {
    private static let firstAppsPrefix = "appStoreWebFirst"

    /// The part of the key that keeps one check per day and source. It leaves
    /// out how many apps the App Store's page had, because that number can
    /// change during a day.
    var dayKey: String {
        switch self {
        case .appStoreWeb: "appStoreWeb"
        case .appStoreWebFirst: Self.firstAppsPrefix
        case .iTunesFallback: "iTunesFallback"
        case .importedFile: "importedFile"
        }
    }

    /// The most checks that can be saved for one keyword and day.
    static let checksPerDay = 3
}

extension RankingSource: RawRepresentable {
    init?(rawValue: String) {
        switch rawValue {
        case "appStoreWeb":
            self = .appStoreWeb
        case "iTunesFallback":
            self = .iTunesFallback
        case "importedFile":
            self = .importedFile
        default:
            guard rawValue.hasPrefix(Self.firstAppsPrefix),
                  let count = Int(rawValue.dropFirst(Self.firstAppsPrefix.count)),
                  count >= 0 else { return nil }
            self = .appStoreWebFirst(count)
        }
    }

    var rawValue: String {
        switch self {
        case .appStoreWeb, .iTunesFallback, .importedFile: dayKey
        case .appStoreWebFirst(let count): "\(dayKey)\(count)"
        }
    }
}
