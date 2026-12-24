import Foundation

enum RankingSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case appStoreWeb
    case iTunesFallback

    var id: String { rawValue }

    /// Tells where the rank of an app comes from. Pass nil for an app that is
    /// not among the results.
    func isFromAppStorePage(rank: Int?) -> Bool {
        self == .appStoreWeb
    }

    var displayName: String {
        switch self {
        case .appStoreWeb:
            return "App Store Web"
        case .iTunesFallback:
            return "iTunes Search API"
        }
    }
}
