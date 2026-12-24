import Foundation

/// A refresh as a person sees it. It has one card in the sidebar, no matter how many apps it covers.
struct RefreshJob: Identifiable, Equatable, Sendable {
    /// Tells the services which job their progress belongs to.
    @TaskLocal static var currentID: UUID?

    enum Kind: Equatable, Sendable {
        case apps
        /// Only the popularity of keywords. Without a name it covers all apps.
        case popularity(appName: String?)
        /// The daily refresh, or another try of it.
        case daily
    }

    /// One request to the refresh service, or a part that has a service of its own.
    struct Step: Equatable, Sendable {
        enum Part: Equatable, Sendable {
            case ranksAndRatings
            case popularity
            case information
        }

        let appStoreID: Int64
        let appName: String
        var keywordCount = 0
        var includesRatings = false
        var part = Part.ranksAndRatings
    }

    let id: UUID
    let kind: Kind
    let startedAt: Date
    /// Empty until the apps are read from the database.
    var steps: [Step]
    var currentStep = 0
    /// How far the daily refresh is. It plans its apps itself.
    var daily: HeadlessRefreshActiveSnapshot?
    var isStopping = false
    /// The apps that it was started for, known before the steps are.
    let requestedAppStoreIDs: Set<Int64>
    /// The apps that this job could not update completely.
    var failedAppStoreIDs: Set<Int64> = []
    /// Whether something failed that belongs to no app.
    var hasFailed = false
    /// Apps that were deleted since it began. It leaves them out.
    var deletedAppStoreIDs: Set<Int64> = []

    init(_ kind: Kind = .apps, steps: [Step] = [], of appStoreIDs: [Int64] = [], startedAt: Date = .now) {
        id = UUID()
        self.kind = kind
        requestedAppStoreIDs = Set(appStoreIDs)
        self.steps = steps
        self.startedAt = startedAt
    }

    /// The apps in the order of their first step.
    var appStoreIDs: [Int64] {
        var seen = Set<Int64>()
        return remainingSteps.map(\.appStoreID).filter { seen.insert($0).inserted }
    }

    private var remainingSteps: [Step] {
        steps.filter { !deletedAppStoreIDs.contains($0.appStoreID) }
    }

    /// Whether it is about to find out what a card or sign says about an app.
    func covers(_ appStoreID: Int64) -> Bool {
        requestedAppStoreIDs.contains(appStoreID) || steps.contains { $0.appStoreID == appStoreID }
    }

    /// Whether nothing is left of it without this app.
    func coversOnly(_ appStoreID: Int64) -> Bool {
        requestedAppStoreIDs.union(steps.map(\.appStoreID)).subtracting(deletedAppStoreIDs) == [appStoreID]
    }

    var keywordCount: Int { remainingSteps.reduce(0) { $0 + $1.keywordCount } }

    /// The apps that still have something to do.
    var remainingAppCount: Int {
        if let daily { return max(1, (daily.plannedAppCount ?? 1) - daily.completedAppCount) }
        return Set(steps.dropFirst(currentStep).map(\.appStoreID)).subtracting(deletedAppStoreIDs).count
    }

    /// A few new keywords, for example.
    var coversOnlyKeywords: Bool {
        kind == .apps && !steps.isEmpty && steps.allSatisfy { $0.keywordCount > 0 && !$0.includesRatings }
            && appStoreIDs.count == 1
    }
}

extension RefreshJob.Step {
    init(_ request: AppDetailRefreshRequest) {
        self.init(
            appStoreID: request.app.appStoreID,
            appName: request.app.name,
            keywordCount: request.refreshKeywords ? request.trackIdentityKeys.count : 0,
            includesRatings: request.refreshRatings || request.refreshReviews
        )
    }
}

// MARK: - While it runs

extension RefreshJob {
    /// "Refreshing Granola", "Refreshing 3 of 12 Apps".
    var title: String {
        switch kind {
        case .popularity(let appName):
            return appName.map { "Refreshing \(DisplayText.shortAppName($0))" } ?? "Refreshing Popularity"
        case .daily:
            guard let daily, let total = daily.plannedAppCount, total > 0 else { return "Refreshing All Apps" }
            guard daily.completedAppCount < total else { return "Refreshing Keyword Research" }
            return Self.title(position: daily.completedAppCount + 1, of: total)
        case .apps:
            guard let step else { return "Refreshing" }
            let appCount = appStoreIDs.count
            guard appCount > 1 else { return "Refreshing \(DisplayText.shortAppName(step.appName))" }
            // The ratings of all apps are looked up together.
            guard step.keywordCount > 0 else { return "Refreshing \(appCount.formatted()) Apps" }
            let position = steps[...currentStep].count {
                $0.keywordCount > 0 && !deletedAppStoreIDs.contains($0.appStoreID)
            }
            return Self.title(position: max(1, position), of: appCount)
        }
    }

    /// "12 of 36 keywords", "Otter: 5 of 20 keywords", "Ratings, 4 of 10 countries".
    func detail(_ progress: AppRefreshProgress?) -> String {
        if isStopping { return "Stopping" }
        if let daily, let total = daily.plannedAppCount, daily.completedAppCount >= total, daily.research.planned > 0 {
            return "\(daily.research.completed.formatted()) of \(DisplayText.count(daily.research.planned, "keyword"))"
        }
        guard let progress, progress.jobID == id, progress.phase.isRunning else { return waitingForProgress }
        if kind == .popularity(appName: nil) { return progress.metricsProgress.text("keyword") }
        let work = progress.work
        let namesApp = appStoreIDs.count > 1 || (daily?.plannedAppCount ?? 0) > 1
        // The first app looks up the ratings for all of them.
        guard namesApp, work.isAboutOneApp else { return work.text }
        return "\(DisplayText.shortAppName(progress.appName)): \(work.text.lowercasedFirstLetter)"
    }

    /// Nil while nobody knows how much there is to do.
    func fraction(_ progress: AppRefreshProgress?) -> Double? {
        let current = progress.flatMap { progress -> Double? in
            guard progress.jobID == id, progress.phase.isRunning, progress.totalUnits > 0 else { return nil }
            return Double(progress.completedUnits) / Double(progress.totalUnits)
        }
        if let daily {
            if let total = daily.plannedAppCount, total > 0, daily.completedAppCount < total {
                return (Double(daily.completedAppCount) + (current ?? 0)) / Double(total)
            }
            return daily.research.planned > 0
                ? Double(daily.research.completed) / Double(daily.research.planned) : nil
        }
        guard steps.count > 1 else { return current }
        let weights = steps.map(\.weight)
        let done = weights.prefix(currentStep).reduce(0, +) + weights[min(currentStep, weights.count - 1)] * (current ?? 0)
        return done / weights.reduce(0, +)
    }

    /// "6 keywords waiting", "6 keywords and 2 apps waiting". Nil when nothing waits.
    static func waitingText(_ jobs: [RefreshJob]) -> String? {
        let jobs = jobs.filter { $0.kind != .popularity(appName: nil) && ($0.kind == .daily || !$0.steps.isEmpty) }
        let keywordCount = jobs.filter(\.coversOnlyKeywords).reduce(0) { $0 + $1.keywordCount }
        let appCount = jobs.filter { !$0.coversOnlyKeywords }.reduce(0) { $0 + $1.remainingAppCount }
        let texts = [(keywordCount, "keyword"), (appCount, "app")]
            .filter { $0.0 > 0 }
            .map { DisplayText.count($0.0, $0.1) }
        return texts.isEmpty ? nil : "\(texts.joined(separator: " and ")) waiting"
    }

    private var step: Step? {
        steps.indices.contains(currentStep) ? steps[currentStep] : steps.last
    }

    private var waitingForProgress: String {
        if kind == .daily, daily?.currentAppStoreID != nil { return "App Store information" }
        guard let step else { return "Getting ready" }
        return switch step.part {
        case .information: "App Store information"
        case .popularity: "Popularity"
        case .ranksAndRatings where step.keywordCount > 0: "0 of \(DisplayText.count(step.keywordCount, "keyword"))"
        case .ranksAndRatings: "Getting ready"
        }
    }

    private static func title(position: Int, of total: Int) -> String {
        total == 1 ? "Refreshing 1 App" : "Refreshing \(position.formatted()) of \(total.formatted()) Apps"
    }
}

private extension RefreshJob.Step {
    /// The ratings of a country take about as long as the rank of a keyword.
    var weight: Double { Double(max(1, keywordCount)) + (includesRatings ? 5 : 0) }
}

private extension AppRefreshProgress {
    /// The part that a person waits for. Ranks and ratings load at the same time, and the ranks come first.
    var work: (text: String, isAboutOneApp: Bool) {
        if keywordProgress.isUnfinished { return (keywordProgress.text("keyword"), true) }
        if metricsProgress.isUnfinished { return ("Popularity, \(metricsProgress.text("keyword"))", true) }
        if ratingsProgress.isUnfinished {
            return (ratingsProgress.total == 1 ? "Ratings" : "Ratings, \(ratingsProgress.text("country", "countries"))", false)
        }
        if reviewsProgress.isUnfinished {
            return (reviewsProgress.total == 1 ? "Reviews" : "Reviews, \(reviewsProgress.text("country", "countries"))", true)
        }
        return ("Saving", true)
    }
}

private extension AppRefreshStepProgress {
    var isUnfinished: Bool { total > 0 && completed < total }

    /// "12 of 36 keywords"
    func text(_ singular: String, _ plural: String? = nil) -> String {
        "\(completed.formatted()) of \(DisplayText.count(total, singular, plural))"
    }
}

private extension String {
    /// Only the names of our own steps start with a capital letter.
    var lowercasedFirstLetter: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - At the end

/// What a job has done, for a few seconds.
struct RefreshJobResult: Equatable, Sendable {
    let title: String
    let text: String?
    let wasStopped: Bool

    /// Everything worked in a daily refresh.
    init(finishedDailyWithAppCount appCount: Int) {
        wasStopped = false
        title = "\(DisplayText.count(appCount, "app")) updated"
        text = nil
    }

    /// Everything worked.
    init(finished job: RefreshJob) {
        wasStopped = false
        if job.appStoreIDs.count > 1 {
            title = "\(DisplayText.count(job.appStoreIDs.count, "app")) updated"
            text = nil
        } else {
            title = job.subject
            text = if job.keywordCount > 0 {
                "\(DisplayText.count(job.keywordCount, "keyword")) updated"
            } else {
                switch job.steps.first?.part {
                case .popularity: "Popularity updated"
                case .information: "App Store information updated"
                case .ranksAndRatings, nil: "Ratings and reviews updated"
                }
            }
        }
    }

    /// - Parameter updatedKeywordCount: How many of its keywords have a new rank in the database.
    init(stopped job: RefreshJob, updatedKeywordCount: Int) {
        wasStopped = true
        title = job.subject
        let total = job.keywordCount
        let updated = min(updatedKeywordCount, total)
        text = if job.kind == .daily {
            job.daily?.plannedAppCount.map { total in
                "Stopped. \((job.daily?.completedAppCount ?? 0).formatted()) of \(DisplayText.count(total, "app")) updated."
            } ?? "Stopped."
        } else if total == 0 {
            "Stopped. What was loaded so far is saved."
        } else if updated < total {
            "Stopped. \(updated.formatted()) of \(DisplayText.count(total, "keyword")) updated."
        } else {
            "Stopped. \(DisplayText.count(total, "keyword")) updated, but not all ratings."
        }
    }
}

private extension RefreshJob {
    /// "Granola", "12 Apps", "Popularity".
    var subject: String {
        switch kind {
        case .popularity(let appName): appName.map(DisplayText.shortAppName) ?? "Popularity"
        case .daily: "Daily Refresh"
        case .apps:
            appStoreIDs.count > 1 ? "\(appStoreIDs.count.formatted()) Apps"
                : steps.first.map { DisplayText.shortAppName($0.appName) } ?? "Refresh"
        }
    }
}
