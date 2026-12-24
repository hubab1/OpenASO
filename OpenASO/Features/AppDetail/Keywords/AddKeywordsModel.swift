import Foundation
import Observation

/// What a person fills in to add keywords. It belongs to one app from the
/// moment the sheet opens, whatever happens in the window behind it.
@Observable
@MainActor
final class AddKeywordsModel {
    let app: AppDetailRefreshAppSnapshot
    let workspace: KeywordWorkspaceModel

    var text: String {
        didSet { if text != oldValue { updatePlan() } }
    }
    var platform: AppPlatform {
        didSet { if platform != oldValue { updatePlan() } }
    }
    var countries: Set<String> = [] {
        didSet { if countries != oldValue { updatePlan() } }
    }
    private(set) var plan: AddKeywordsPlan
    private(set) var tracked = TrackedKeywordIndex()
    private(set) var isSaving = false
    private(set) var failure: ErrorText?

    @ObservationIgnored private let initialText: String
    @ObservationIgnored private let requestedCountry: String?
    /// What the sheet ticks itself. It can find a better country as long as the
    /// keywords are being read and the person has not chosen one.
    @ObservationIgnored private var proposedCountries: Set<String>? = []
    @ObservationIgnored private let refresh: AppDetailRefreshModel

    init(
        app: AppDetailRefreshAppSnapshot, workspace: KeywordWorkspaceModel, refresh: AppDetailRefreshModel,
        keywords: [String], country: String?
    ) {
        self.app = app
        self.workspace = workspace
        self.refresh = refresh
        initialText = keywords.joined(separator: "\n")
        requestedCountry = country
        text = initialText
        platform = app.defaultPlatform
        plan = AddKeywordsPlan(text: "", countries: [], platform: app.defaultPlatform, tracked: .init())
        // The list of countries sorts itself when it appears, so the ticks must be there already.
        update(rows: workspace.rows)
    }

    /// Takes over the keywords of the app, at the start and whenever they change.
    func update(rows: [KeywordWorkspaceRow]?, region: String? = Locale.current.region?.identifier) {
        tracked = TrackedKeywordIndex((rows ?? []).lazy.map(\.track))
        if countries == proposedCountries {
            countries = [AddKeywordsPlan.firstCountry(
                requested: requestedCountry, counts: tracked.counts(on: platform), region: region
            )]
            proposedCountries = rows == nil && requestedCountry == nil ? countries : nil
        }
        updatePlan()
    }

    private func updatePlan() {
        plan = AddKeywordsPlan(text: text, countries: countries, platform: platform, tracked: tracked)
    }

    // MARK: - Saving

    /// Whether so much was typed that closing the sheet needs a question.
    var asksBeforeClosing: Bool {
        text != initialText && plan.keywords.count > 3
    }

    /// Saves the keywords and returns the new ones. Nil if that did not work.
    func add(services: AppServices) async -> [KeywordTrackSnapshot]? {
        guard plan.canAdd, !isSaving else { return nil }
        isSaving = true
        failure = nil
        defer { isSaving = false }
        do {
            let added = try await refresh.add(plan.request(for: app), services: services)
            if !added.isEmpty { return added }
            // Somebody else was faster, for example an assistant.
            failure = ErrorText("\(DisplayText.shortAppName(app.name)) tracks all of these keywords already.")
            await workspace.reload()
        } catch OpenASOError.appNotFound {
            failure = ErrorText(
                "\(DisplayText.shortAppName(app.name)) is no longer in OpenASO. Add the app again, then its keywords."
            )
        } catch {
            failure = ErrorText(error)
        }
        return nil
    }
}
