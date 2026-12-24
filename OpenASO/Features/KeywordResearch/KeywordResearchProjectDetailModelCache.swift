/// Keeps the research projects of a window while another page is open, so that
/// a refresh goes on and the search and the ticks are still there later.
@MainActor
final class KeywordResearchProjectDetailModelCache {
    private var projectsModel: KeywordResearchProjectsModel?

    /// Nil when the app could not open its data.
    func projectsModel(services: AppServices) -> KeywordResearchProjectsModel? {
        if projectsModel == nil {
            projectsModel = KeywordResearchModelFactory(services: services)?.makeProjectsModel()
        }
        return projectsModel
    }
}
