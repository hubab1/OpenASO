import Foundation

/// What people can do on the research page. All parts of the page hand these to
/// the page, which owns the sheets and the questions.
enum KeywordResearchCommand {
    case newProject
    case openProject(KeywordResearchProjectSnapshot)
    case editProject
    case deleteProject
    case addKeywords
    case editKeyword(KeywordResearchKeywordSnapshot)
    case removeKeywords(Set<UUID>)
    case toggleTicks(Set<UUID>)
    case refreshAll
    case refresh(Set<UUID>)
    case refreshFailedKeywords
    case showRankingApps(KeywordResearchKeywordSnapshot)
    /// Without an app, the copy window helps to add one.
    case copyKeywords(Set<UUID>, appStoreID: Int64?)
    case connectAppleAds
}
