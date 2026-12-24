import Foundation
import Observation

/// The page "All Apps" of one window. Its choices stay while other pages are open.
@Observable
@MainActor
final class AllAppsModel {
    var options = AllAppsOptions()
    var sortOrder = [AllAppsColumn.change.comparator]
    var selection: Set<String> = []
    /// Nil until it was read for the first time.
    private(set) var content: AllAppsContent?
    /// The span that `content` belongs to. Another one is read while the old numbers stay.
    private(set) var contentPeriod: Period?
    private(set) var loadError: ErrorText?

    @ObservationIgnored private var lastPage: (input: PageInput, page: AllAppsPage)?
    @ObservationIgnored private var contentVersion = 0

    private struct PageInput: Equatable {
        let contentVersion: Int
        let options: AllAppsOptions
        let sortOrder: [KeyPathComparator<AllAppsRow>]
    }

    func load(from modelStore: BackgroundModelStore?) async {
        let period = options.period
        do {
            guard let modelStore else {
                throw OpenASOError.providerUnavailable("The background model store is unavailable.")
            }
            let content = try await modelStore.read { try AllAppsContent.load(period: period, in: $0) }
            guard !Task.isCancelled, period == options.period else { return }
            show(content, of: period)
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            loadError = ErrorText("Your keywords could not be read.", details: OpenASOError.map(error).localizedDescription)
        }
    }

    func show(_ content: AllAppsContent, of period: Period?) {
        loadError = nil
        contentPeriod = period
        guard content != self.content else { return }
        contentVersion += 1
        self.content = content
        if let appStoreID = options.appStoreID, !content.apps.contains(where: { $0.id == appStoreID }) {
            options.appStoreID = nil
        }
    }

    /// Views call this whenever they update, so it remembers its result.
    var page: AllAppsPage {
        let input = PageInput(contentVersion: contentVersion, options: options, sortOrder: sortOrder)
        if let lastPage, lastPage.input == input, content != nil { return lastPage.page }
        let page = AllAppsPage(content ?? AllAppsContent(), options: options, sortOrder: sortOrder)
        lastPage = (input, page)
        return page
    }

    /// Lists the keywords that a number stands for. A second click lists all again.
    func toggle(_ change: KeywordChange) {
        options.change = options.change == change ? nil : change
    }
}
