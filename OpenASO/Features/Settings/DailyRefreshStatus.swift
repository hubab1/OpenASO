import Foundation

/// The next daily refresh and what stands in its way.
enum DailyRefreshStatus {
    /// "Next refresh: tomorrow at 05:00." with what happens when nobody uses the Mac at that time.
    static func nextRefresh(
        configuration: DailyRefreshScheduleConfiguration,
        lastClaimedAt: Date?,
        agentStatus: BackgroundRefreshAgentStatus?,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> String? {
        let runsInBackground = agentStatus == nil || agentStatus == .enabled
        guard let date = DailyRefreshDuePolicy.nextRefresh(
            configuration: configuration,
            lastClaimedAt: lastClaimedAt,
            now: now,
            calendar: calendar,
            startsOnFullHours: runsInBackground
        ) else {
            return nil
        }
        guard date > now else {
            return "Next refresh: in a moment."
        }
        let time = DisplayText.dayAndTime(date, now: now, calendar: calendar, locale: locale)
        return runsInBackground
            ? "Next refresh: \(time). If your Mac is asleep, it starts when the Mac wakes."
            : "Next refresh: \(time), or when you open OpenASO after that."
    }

    /// Why OpenASO can refresh only while it is open. Nil when the background item works or is being set up.
    static func backgroundProblem(
        agentStatus: BackgroundRefreshAgentStatus?,
        isBeingSetUp: Bool,
        error: ErrorText?
    ) -> SettingsStatus? {
        guard !isBeingSetUp else { return nil }
        switch agentStatus {
        case .enabled, nil:
            return nil
        case .requiresApproval:
            return SettingsStatus(
                .needsYou,
                "macOS blocks the refresh while OpenASO is closed",
                detail: "Turn on OpenASO in System Settings > General > Login Items & Extensions."
            )
        case .notRegistered, .notFound:
            return SettingsStatus(
                .needsYou,
                "OpenASO refreshes only while it is open",
                detail: "The background item couldn't be set up. "
                    + "Check that OpenASO is in your Applications folder, then try again.",
                technicalDetails: error?.details
            )
        }
    }
}

/// What the last daily refresh did.
struct LastRefresh: Equatable {
    struct Progress: Equatable {
        let completed: Int
        let total: Int
    }

    /// Which apps "Try Again" refreshes.
    enum Retry: Equatable {
        case allApps
        case apps(Set<Int64>)
    }

    let status: SettingsStatus
    var progress: Progress?
    var retry: Retry?

    /// - Parameter isRunningElsewhere: Whether the background item refreshes at the moment.
    init(
        activeRun: HeadlessRefreshActiveSnapshot?,
        isRunningElsewhere: Bool,
        record: BackgroundRefreshRunRecord?,
        lastClaimedAt: Date?,
        now: Date = .now,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) {
        func moment(_ date: Date) -> String {
            DisplayText.dayAndTime(date, now: now, calendar: calendar, locale: locale)
        }

        if let activeRun {
            self.init(activeRun: activeRun)
        } else if isRunningElsewhere {
            self.init(SettingsStatus(
                .busy, "Refreshing now", detail: "This runs in the background. The result appears here."
            ))
        } else if let record, let lastClaimedAt, lastClaimedAt > record.finishedAt {
            self.init(
                SettingsStatus(
                    .needsYou,
                    "Last refresh: interrupted",
                    detail: "It started \(moment(lastClaimedAt)) and was not finished. "
                        + "OpenASO or your Mac was shut down."
                ),
                retry: .allApps
            )
        } else if let record {
            self.init(record: record, moment: moment(record.finishedAt))
        } else if let lastClaimedAt {
            self.init(SettingsStatus(.off, "Last refresh: \(moment(lastClaimedAt))"))
        } else {
            self.init(SettingsStatus(.off, "Last refresh: none yet"))
        }
    }

    private init(_ status: SettingsStatus, retry: Retry? = nil) {
        self.status = status
        self.retry = retry
    }

    private init(activeRun: HeadlessRefreshActiveSnapshot) {
        let research = activeRun.research
        guard let total = activeRun.plannedAppCount, total > 0 || research.planned > 0 else {
            status = SettingsStatus(.busy, "Refreshing now", detail: "Getting the list of your apps.")
            return
        }
        // Research keywords come after the apps.
        if research.planned > 0, activeRun.completedAppCount >= total {
            let completed = min(research.completed, research.planned)
            status = SettingsStatus(
                .busy, "Refreshing now",
                detail: "\(completed.formatted()) of \(DisplayText.count(research.planned, "research keyword")) done"
            )
            progress = Progress(completed: completed, total: research.planned)
            return
        }
        let completed = min(activeRun.completedAppCount, total)
        status = SettingsStatus(
            .busy, "Refreshing now",
            detail: "\(completed.formatted()) of \(DisplayText.count(total, "app")) done"
        )
        progress = Progress(completed: completed, total: total)
    }

    private init(record: BackgroundRefreshRunRecord, moment: String) {
        let failedApps = record.failedApps ?? []
        let failedCount = record.failedApps?.count ?? record.failedAppCount
        let planned = record.plannedAppCount
        let updated = max(0, record.completedAppCount - failedCount)
        let day = moment.prefix(1).uppercased() + moment.dropFirst()

        let research = record.research ?? HeadlessRefreshResearchCounts()

        switch HeadlessRefreshRunDisposition(rawValue: record.disposition) {
        case .noWork where research.planned == 0:
            status = SettingsStatus(
                .off, "Last refresh: no apps to update", detail: "\(day). OpenASO had no app then."
            )
        case .cancelled:
            status = SettingsStatus(
                .needsYou, "Last refresh: \(Self.result(apps: planned, updated: updated, research: research))",
                detail: "\(day). It was stopped before it was done."
            )
            retry = .allApps
        case .noWork, .success, .partialFailure,
             .failure where planned > 0 || research.planned > 0:
            let title = "Last refresh: \(Self.result(apps: planned, updated: updated, research: research))"
            // Without any app the title counts the research keywords.
            let researchText = Self.researchText(research, isCounted: planned > 0)
            if failedCount == 0 {
                status = SettingsStatus(
                    research.failed == 0 ? .ready : planned == 0 && research.failed == research.planned ? .failed : .needsYou,
                    title,
                    detail: researchText.map { "\(day). \($0)" } ?? day
                )
            } else {
                let texts = Self.reasons(for: failedApps) + [researchText].compactMap(\.self)
                status = SettingsStatus(
                    updated == 0 ? .failed : .needsYou,
                    title,
                    detail: "\(day). \(texts.joined(separator: "\n"))".trimmingCharacters(in: .whitespaces),
                    technicalDetails: Self.technicalDetails(for: failedApps)
                )
                retry = failedApps.isEmpty ? .allApps : .apps(Set(failedApps.map(\.appStoreID)))
            }
        default:
            status = SettingsStatus(
                .failed, "Last refresh failed",
                detail: "\(day). OpenASO couldn't read your apps.",
                technicalDetails: record.issueMessage
            )
            retry = .allApps
        }
    }

    /// "all 12 apps updated" or "9 of 12 apps updated". Counts the research keywords when there is no app.
    private static func result(apps: Int, updated: Int, research: HeadlessRefreshResearchCounts) -> String {
        let countsResearch = apps == 0 && research.planned > 0
        let total = countsResearch ? research.planned : apps
        let done = countsResearch ? max(0, research.completed - research.failed) : updated
        let (noun, verb) = countsResearch ? ("research keyword", "checked") : ("app", "updated")
        guard done >= total else { return "\(done.formatted()) of \(DisplayText.count(total, noun)) \(verb)" }
        return "\(total == 1 ? "" : "all ")\(DisplayText.count(total, noun)) \(verb)"
    }

    /// Nil when there is nothing to add. Failed keywords are tried again on their own page, which also says
    /// why they failed.
    private static func researchText(_ research: HeadlessRefreshResearchCounts, isCounted: Bool) -> String? {
        guard research.planned > 0 else { return nil }
        guard research.failed > 0 else {
            return isCounted ? "\(DisplayText.count(research.completed, "research keyword")) checked." : nil
        }
        return "\(DisplayText.count(research.failed, "research keyword")) couldn't be checked. "
            + "Try again in Keyword Research."
    }

    /// One sentence per reason, such as "Apple limited the requests for Otter and Fireflies."
    static func reasons(for apps: [FailedAppRefresh]) -> [String] {
        var messages: [String] = []
        var appsByMessage: [String: [FailedAppRefresh]] = [:]
        for app in apps {
            if appsByMessage[app.message] == nil { messages.append(app.message) }
            appsByMessage[app.message, default: []].append(app)
        }
        return messages.compactMap { message in
            guard let apps = appsByMessage[message], let reason = apps.first?.reason else { return nil }
            let names = nameList(apps.map { DisplayText.shortAppName($0.name) })
            return switch reason {
            case .rateLimited: "Apple limited the requests for \(names)."
            case .unreachable: "OpenASO couldn't reach Apple for \(names)."
            case .notFound: "The App Store didn't find \(names)."
            case .other: "\(names): \(message)"
            }
        }
    }

    /// "A", "A and B", "A, B and C" or "A, B, C and 2 more".
    static func nameList(_ names: [String]) -> String {
        let shown = names.prefix(3)
        guard names.count > 1 else { return shown.joined() }
        guard names.count <= 3 else {
            return "\(shown.joined(separator: ", ")) and \((names.count - 3).formatted()) more"
        }
        return "\(shown.dropLast().joined(separator: ", ")) and \(shown.last ?? "")"
    }

    /// All apps with the technical text. Nil when the sentences already say everything.
    private static func technicalDetails(for apps: [FailedAppRefresh]) -> String? {
        let hasTechnicalText = apps.contains { $0.details != nil }
        guard hasTechnicalText || apps.count > 3 else { return nil }
        return apps.map { "\($0.name): \($0.details ?? $0.message)" }.joined(separator: "\n")
    }
}
