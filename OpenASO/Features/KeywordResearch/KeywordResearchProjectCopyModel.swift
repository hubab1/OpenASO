import Foundation
import Observation

/// The copied keywords whose ranks are checked right after copying.
struct KeywordResearchPostCopyRefreshPlan: Equatable, Sendable {
    let target: KeywordResearchCopyTargetSnapshot
    let trackIdentityKeys: [String]
    let storefronts: [String]
}

struct KeywordResearchPostCopyRefreshSummary: Equatable, Sendable {
    /// Keywords whose rank could not be checked.
    var failedCount = 0
    /// What went wrong with the first of them.
    var error: ErrorText?
}

struct KeywordResearchProjectCopyDependencies: Sendable {
    let loadApps: @Sendable () async throws -> [KeywordResearchCopyTargetSnapshot]
    let loadPreview: @Sendable (
        _ project: KeywordResearchProjectGeneration,
        _ appStoreID: Int64
    ) async throws -> KeywordResearchProjectCopyPreview
    let copy: @Sendable (
        _ preview: KeywordResearchProjectCopyPreview
    ) async throws -> KeywordResearchProjectCopyResult
    let refreshCopiedKeywords: @MainActor @Sendable (
        _ plan: KeywordResearchPostCopyRefreshPlan
    ) async throws -> KeywordResearchPostCopyRefreshSummary
}

/// Copies keywords of a research project to an app: which app, which keywords,
/// and the first check of their ranks afterwards.
@Observable
@MainActor
final class KeywordResearchProjectCopyModel {
    enum Problem: Equatable {
        case loadingFailed(ErrorText)
        case projectDeleted
        case appRemoved(name: String)
        /// The project or the app changed after the list was loaded. The list is up to date again.
        case changedMeanwhile
        case copyingFailed(ErrorText)
    }

    enum RankCheck: Equatable {
        case running
        case finished
        case failed(count: Int, ErrorText)
    }

    private(set) var project: KeywordResearchProjectSnapshot
    /// Nil until the apps are loaded.
    private(set) var apps: [KeywordResearchCopyTargetSnapshot]?
    /// The app that gets the keywords.
    var selectedAppStoreID: Int64? {
        didSet {
            guard selectedAppStoreID != oldValue else { return }
            preview = nil
            problem = nil
        }
    }
    /// Nil until the keywords of the project are compared with those of the app.
    private(set) var preview: KeywordResearchProjectCopyPreview? {
        didSet {
            newKeywords = preview?.additions.sorted(by: isListedBefore) ?? []
            existingKeywords = preview?.duplicates.sorted(by: isListedBefore) ?? []
        }
    }
    /// Keywords the app doesn't have yet.
    private(set) var newKeywords: [KeywordResearchProjectCopyItem] = []
    /// Keywords the app has already.
    private(set) var existingKeywords: [KeywordResearchProjectCopyItem] = []
    /// Nil until the first list is loaded. Keywords the app has already keep
    /// their tick, in case another app is chosen that doesn't have them.
    private(set) var tickedKeywordIDs: Set<UUID>?
    private(set) var problem: Problem?
    private(set) var isCopying = false
    private(set) var result: KeywordResearchProjectCopyResult?
    private(set) var rankCheck = RankCheck.running

    /// Keywords that were selected in the project. They are on top.
    @ObservationIgnored private let selectedKeywordIDs: Set<UUID>
    @ObservationIgnored private let preferredAppStoreID: Int64?
    /// The name of the app that the project belongs to, as typed in the project form.
    @ObservationIgnored private let projectAppName: String
    @ObservationIgnored private var refreshPlan: KeywordResearchPostCopyRefreshPlan?
    @ObservationIgnored private let dependencies: KeywordResearchProjectCopyDependencies

    /// - Parameter keywordIDs: The keywords that have a tick at first. Without them, all have one.
    init(
        project: KeywordResearchProjectSnapshot,
        keywordIDs: Set<UUID>? = nil,
        preferredAppStoreID: Int64? = nil,
        projectAppName: String = "",
        dependencies: KeywordResearchProjectCopyDependencies
    ) {
        self.project = project
        selectedKeywordIDs = keywordIDs ?? []
        self.preferredAppStoreID = preferredAppStoreID
        self.projectAppName = projectAppName
        self.dependencies = dependencies
    }

    // MARK: What the window shows

    var selectedApp: KeywordResearchCopyTargetSnapshot? {
        apps?.first { $0.appStoreID == selectedAppStoreID }
    }

    var tickedCount: Int {
        newKeywords.count { isTicked($0) }
    }

    var canCopy: Bool {
        tickedCount > 0 && !isCopying && result == nil
    }

    /// The app that the project belongs to, if that isn't the selected one.
    var otherAppName: String? {
        guard let preview, preview.bundleCompatibility == .mismatch, let bundleID = project.bundleID else { return nil }
        let knownApp = apps?.first { $0.hasBundleID(bundleID) }
        let name = projectAppName.isEmpty ? knownApp?.shortName : projectAppName
        return name == preview.target.shortName ? bundleID : name ?? bundleID
    }

    /// Whether the app has all keywords already that were selected in the project.
    var hasOnlyExistingSelection: Bool {
        existingKeywords.contains { selectedKeywordIDs.contains($0.keyword.id) }
            && !newKeywords.contains { selectedKeywordIDs.contains($0.keyword.id) }
    }

    // MARK: Ticks

    func isTicked(_ item: KeywordResearchProjectCopyItem) -> Bool {
        tickedKeywordIDs?.contains(item.keyword.id) ?? false
    }

    func setTicked(_ isTicked: Bool, for items: [KeywordResearchProjectCopyItem]) {
        let keywordIDs = items.map(\.keyword.id)
        if isTicked {
            tickedKeywordIDs?.formUnion(keywordIDs)
        } else {
            tickedKeywordIDs?.subtract(keywordIDs)
        }
    }

    // MARK: Loading

    /// Loads what is missing: the apps, or the keywords for the selected app.
    func load() async {
        if case .loadingFailed = problem {
            problem = nil
        }
        do {
            if apps == nil {
                try await loadApps()
            } else {
                try await loadPreview()
            }
        } catch {
            guard !Task.isCancelled else { return }
            preview = nil
            await report(error, as: Problem.loadingFailed)
        }
    }

    /// Loads the apps again, after one was added or removed.
    func reloadApps() async {
        apps = nil
        await load()
    }

    private func loadApps() async throws {
        let apps = try await dependencies.loadApps()
        try Task.checkCancellation()
        self.apps = apps
        if selectedApp == nil {
            selectedAppStoreID = apps.bestMatch(
                preferredAppStoreID: preferredAppStoreID,
                bundleID: project.bundleID ?? "",
                name: projectAppName
            )?.appStoreID
        }
    }

    private func loadPreview() async throws {
        guard let appStoreID = selectedAppStoreID, result == nil else { return }
        let preview = try await dependencies.loadPreview(project.generation, appStoreID)
        try Task.checkCancellation()
        guard appStoreID == selectedAppStoreID else { return }

        project = preview.project
        if tickedKeywordIDs == nil {
            tickedKeywordIDs = selectedKeywordIDs.isEmpty
                ? Set(preview.items.map(\.keyword.id))
                : selectedKeywordIDs
        }
        self.preview = preview
    }

    /// The selected keywords first, then the most popular ones.
    private func isListedBefore(
        _ first: KeywordResearchProjectCopyItem,
        _ second: KeywordResearchProjectCopyItem
    ) -> Bool {
        let isFirstSelected = selectedKeywordIDs.contains(first.keyword.id)
        if isFirstSelected != selectedKeywordIDs.contains(second.keyword.id) { return isFirstSelected }
        if first.popularity != second.popularity { return first.popularity ?? -1 > second.popularity ?? -1 }
        let order = first.keyword.term.localizedStandardCompare(second.keyword.term)
        return order == .orderedSame ? first.keyword.queryKey < second.keyword.queryKey : order == .orderedAscending
    }

    // MARK: Copying

    /// Copies the ticked keywords and starts to check their ranks.
    func copy() async {
        guard canCopy, let preview = preview?.copyingOnly(tickedKeywordIDs ?? []) else { return }
        isCopying = true
        problem = nil
        defer { isCopying = false }

        do {
            let result = try await dependencies.copy(preview)
            refreshPlan = KeywordResearchPostCopyRefreshPlan(
                target: result.target,
                trackIdentityKeys: result.trackIdentityKeys,
                storefronts: Set(preview.items.map(\.keyword.storefront)).sorted()
            )
            self.result = result
            checkRanks()
        } catch KeywordResearchProjectCopyError.staleTarget,
                KeywordResearchProjectCopyError.stalePreview,
                KeywordResearchProjectStoreError.staleProjectRevision {
            await load()
            if problem == nil {
                problem = .changedMeanwhile
            }
        } catch {
            await report(error, as: Problem.copyingFailed)
        }
    }

    /// Checks the ranks of the copied keywords. The check goes on when the window closes.
    func checkRanks() {
        guard let refreshPlan else { return }
        rankCheck = .running
        Task {
            do {
                let summary = try await dependencies.refreshCopiedKeywords(refreshPlan)
                rankCheck = summary.failedCount == 0 ? .finished : .failed(
                    count: summary.failedCount,
                    summary.error ?? ErrorText(OpenASOError.unexpectedResponse)
                )
            } catch {
                rankCheck = .failed(count: refreshPlan.trackIdentityKeys.count, ErrorText(error))
            }
        }
    }

    /// - Parameter problem: What it is when the project and the app still exist.
    private func report(_ error: any Error, as problem: (ErrorText) -> Problem) async {
        switch error {
        case KeywordResearchProjectStoreError.projectNotFound:
            self.problem = .projectDeleted
        case KeywordResearchProjectCopyError.targetNotFound:
            let name = selectedApp?.shortName ?? "The app"
            await reloadApps()
            if self.problem == nil {
                self.problem = .appRemoved(name: name)
            }
        default:
            self.problem = problem(ErrorText(error))
        }
    }
}

extension KeywordResearchCopyTargetSnapshot {
    /// "Granola" for "Granola - AI Meeting Notes".
    var shortName: String { DisplayText.shortAppName(name) }

    fileprivate func hasBundleID(_ other: String) -> Bool {
        let other = other.trimmingCharacters(in: .whitespacesAndNewlines)
        return !other.isEmpty && bundleID?.caseInsensitiveCompare(other) == .orderedSame
    }

    fileprivate func hasName(_ other: String) -> Bool {
        name.localizedCaseInsensitiveCompare(other) == .orderedSame
            || shortName.localizedCaseInsensitiveCompare(other) == .orderedSame
    }
}

extension [KeywordResearchCopyTargetSnapshot] {
    /// The app that most likely gets the keywords: the one that was open, else
    /// the one the project belongs to, else the only one there is.
    /// - Parameters:
    ///   - bundleID: The bundle ID in the project, or an empty text.
    ///   - name: The app name in the project, or an empty text.
    func bestMatch(preferredAppStoreID: Int64?, bundleID: String, name: String) -> Element? {
        first { $0.appStoreID == preferredAppStoreID }
            ?? first { $0.hasBundleID(bundleID) }
            ?? first { $0.hasName(name) }
            ?? (count == 1 ? first : nil)
    }
}
