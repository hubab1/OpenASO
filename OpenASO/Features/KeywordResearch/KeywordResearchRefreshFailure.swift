import Foundation

/// What went wrong in a refresh: one message for all keywords, and which of
/// them to try again.
struct KeywordResearchRefreshFailure: Equatable {
    private enum CheckProblem {
        case tooManyRequests
        case noResults
        case notSaved
    }

    /// Keywords without a new check, because it failed or never started.
    private(set) var checks: [KeywordResearchKeywordSnapshot] = []
    /// Keywords whose popularity did not come.
    private(set) var popularity: [KeywordResearchKeywordSnapshot] = []

    private var isOffline = false
    private var checkProblem: CheckProblem?
    private var popularityIssue: KeywordResearchMetricsIssue?
    private var details: String?

    var isEmpty: Bool { checks.isEmpty && popularity.isEmpty }

    /// Why all other checks would fail as well. Nil when they are worth a try.
    var reasonToEndChecks: String? {
        if isOffline { return ErrorText.research(OpenASOError.networkUnavailable).message }
        if checkProblem == .tooManyRequests { return ErrorText.research(OpenASOError.rateLimited).message }
        return nil
    }

    /// Whether all other requests for popularity would fail as well.
    var endsPopularity: Bool {
        switch popularityIssue?.code {
        case .missingContextApp, .configurationChanged, .rateLimited: true
        default: isOffline
        }
    }

    mutating func add(_ error: any Error, check keyword: KeywordResearchKeywordSnapshot) {
        checks.append(keyword)
        switch error {
        case OpenASOError.networkUnavailable:
            isOffline = true
        case OpenASOError.rateLimited:
            checkProblem = .tooManyRequests
        default:
            checkProblem = checkProblem ?? (error is OpenASOError ? .noResults : .notSaved)
            details = details ?? error.localizedDescription
        }
    }

    /// For an error that ended a whole request for popularity.
    mutating func add(_ error: any Error, popularity keywords: [KeywordResearchKeywordSnapshot]) {
        popularity += keywords
        switch error {
        case URLError.notConnectedToInternet:
            isOffline = true
        default:
            popularityIssue = popularityIssue ?? KeywordResearchMetricsIssue(code: .providerFailure, message: "")
            details = details ?? error.localizedDescription
        }
    }

    mutating func add(_ issue: KeywordResearchMetricsIssue, popularity keyword: KeywordResearchKeywordSnapshot) {
        switch issue.code {
        case .missingSession, .reconnectRequired, .unsupportedStorefront:
            // The page and the row say this anyway, and trying again doesn't help.
            return
        case .offline:
            isOffline = true
        default:
            popularityIssue = popularityIssue ?? issue
        }
        popularity.append(keyword)
    }

    /// Adds keywords that nobody asked for any more after another failure.
    mutating func addSkipped(
        checks: [KeywordResearchKeywordSnapshot] = [],
        popularity: [KeywordResearchKeywordSnapshot] = []
    ) {
        self.checks += checks
        self.popularity += popularity
    }

    /// For keywords that are tried again or are no longer in the project.
    mutating func forget(checks checkIDs: Set<UUID>, popularity popularityIDs: Set<UUID>) {
        checks.removeAll { checkIDs.contains($0.id) }
        popularity.removeAll { popularityIDs.contains($0.id) }
        if checks.isEmpty { checkProblem = nil }
        if popularity.isEmpty { popularityIssue = nil }
        if isEmpty { self = KeywordResearchRefreshFailure() }
    }

    // MARK: Text

    /// Nil when everything worked.
    var text: ErrorText? {
        guard !isEmpty else { return nil }
        if isOffline {
            return ErrorText("Your Mac is offline. Connect to the internet and try again.")
        }
        return ErrorText(
            [checkText, popularityText].compactMap(\.self).joined(separator: " "),
            details: details
        )
    }

    private var checkText: String? {
        guard let checkProblem else { return nil }
        let names = Self.names(of: checks)
        return switch checkProblem {
        case .tooManyRequests:
            "The App Store got too many requests, so \(names) could not be checked. Wait a few minutes and try again."
        case .noResults:
            "The App Store didn't send results for \(names)."
        case .notSaved:
            "The results for \(names) could not be saved."
        }
    }

    private var popularityText: String? {
        guard let popularityIssue else { return nil }
        guard popularityIssue.code == .providerFailure else { return popularityIssue.message }
        return "Apple Ads didn't send popularity for \(Self.names(of: popularity))."
    }

    private static func names(of keywords: [KeywordResearchKeywordSnapshot]) -> String {
        keywords.count == 1 ? "“\(keywords[0].term)”" : DisplayText.count(keywords.count, "keyword")
    }
}
