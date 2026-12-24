import Foundation

struct DailyRefreshScheduleConfiguration: Hashable, Sendable {
    let isAutomaticRefreshEnabled: Bool
    let refreshTimeMinutes: Int
}

struct DailyRefreshScheduleSlot: Hashable, Sendable {
    let scheduledFor: Date
}

struct DailyRefreshScheduleDecision: Hashable, Sendable {
    let dueSlot: DailyRefreshScheduleSlot?
    let nextCheckAt: Date?
}

enum DailyRefreshDuePolicy {
    static func evaluate(
        configuration: DailyRefreshScheduleConfiguration,
        lastClaimedAt: Date?,
        now: Date,
        calendar: Calendar
    ) -> DailyRefreshScheduleDecision {
        guard configuration.isAutomaticRefreshEnabled else {
            return DailyRefreshScheduleDecision(dueSlot: nil, nextCheckAt: nil)
        }

        guard let scheduledForToday = scheduledDate(
            on: now,
            minutesFromMidnight: configuration.refreshTimeMinutes,
            calendar: calendar
        ) else {
            return DailyRefreshScheduleDecision(dueSlot: nil, nextCheckAt: nil)
        }
        let scheduledForTomorrow = scheduledDate(
            on: nextDay(after: now, calendar: calendar),
            minutesFromMidnight: configuration.refreshTimeMinutes,
            calendar: calendar
        )

        if now < scheduledForToday {
            return DailyRefreshScheduleDecision(
                dueSlot: nil,
                nextCheckAt: scheduledForToday
            )
        }

        if let lastClaimedAt,
           calendar.compare(lastClaimedAt, to: now, toGranularity: .day) != .orderedAscending {
            return DailyRefreshScheduleDecision(
                dueSlot: nil,
                nextCheckAt: scheduledForTomorrow
            )
        }

        return DailyRefreshScheduleDecision(
            dueSlot: DailyRefreshScheduleSlot(scheduledFor: scheduledForToday),
            nextCheckAt: scheduledForTomorrow
        )
    }

    /// When the next daily refresh really starts. Returns `now` when one is due and nothing has to be waited for.
    ///
    /// - Parameter startsOnFullHours: The background item looks only at the start of each hour. A refresh that
    ///   became due in between waits for the next full hour.
    static func nextRefresh(
        configuration: DailyRefreshScheduleConfiguration,
        lastClaimedAt: Date?,
        now: Date,
        calendar: Calendar,
        startsOnFullHours: Bool
    ) -> Date? {
        var date = now
        // The next check is not always a refresh, for example when today's ran before the time was changed.
        // Four steps reach the day after.
        for _ in 0..<4 {
            let decision = evaluate(
                configuration: configuration,
                lastClaimedAt: lastClaimedAt,
                now: date,
                calendar: calendar
            )
            if decision.dueSlot != nil {
                guard startsOnFullHours, date == now,
                      let nextFullHour = calendar.nextDate(
                          after: now,
                          matching: DateComponents(minute: 0, second: 0),
                          matchingPolicy: .nextTime
                      )
                else {
                    return date
                }
                date = nextFullHour
            } else if let nextCheckAt = decision.nextCheckAt {
                date = nextCheckAt
            } else {
                return nil
            }
        }
        return nil
    }

    private static func scheduledDate(
        on date: Date,
        minutesFromMidnight: Int,
        calendar: Calendar
    ) -> Date? {
        let normalizedMinutes = min(max(minutesFromMidnight, 0), (24 * 60) - 1)
        let startOfDay = calendar.startOfDay(for: date)
        let searchStart = calendar.date(byAdding: .second, value: -1, to: startOfDay)
            ?? startOfDay.addingTimeInterval(-1)
        let nextDayStart = calendar.date(byAdding: .day, value: 1, to: startOfDay)
            ?? startOfDay
        let components = DateComponents(
            hour: normalizedMinutes / 60,
            minute: normalizedMinutes % 60,
            second: 0
        )
        let match = calendar.nextDate(
            after: searchStart,
            matching: components,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        )
        guard let match, match >= startOfDay, match < nextDayStart else {
            return nil
        }
        return match
    }

    private static func nextDay(after date: Date, calendar: Calendar) -> Date {
        let startOfDay = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: startOfDay)
            ?? startOfDay
    }
}

struct DailyRefreshScheduleClaim: Hashable, Sendable {
    let claimedAt: Date
    let scheduledFor: Date
    let refreshRatingsAndReviews: Bool
}

struct DailyRefreshClaimEvaluation: Hashable, Sendable {
    let claim: DailyRefreshScheduleClaim?
    let nextCheckAt: Date?
}

struct DailyRefreshSchedulerIteration: Hashable, Sendable {
    let nextCheckAt: Date?
}

struct DailyRefreshScheduler: Sendable {
    private static let maximumSleepInterval: TimeInterval = 60 * 60

    typealias ClaimEvaluator = @Sendable (
        _ now: Date,
        _ calendar: Calendar
    ) async -> DailyRefreshClaimEvaluation
    typealias RefreshRunner = @Sendable (
        _ request: HeadlessRefreshRunRequest
    ) async -> HeadlessRefreshRunSummary
    typealias DateProvider = @Sendable () -> Date
    typealias CalendarProvider = @Sendable () -> Calendar
    typealias Sleeper = @Sendable (_ date: Date) async throws -> Void
    typealias IterationRunner = @Sendable (
        _ now: Date,
        _ calendar: Calendar
    ) async -> DailyRefreshSchedulerIteration

    private let runIteration: IterationRunner
    private let now: DateProvider
    private let calendar: CalendarProvider
    private let sleepUntil: Sleeper

    init(
        evaluateAndClaim: @escaping ClaimEvaluator,
        runHeadlessRefresh: @escaping RefreshRunner,
        now: @escaping DateProvider = { .now },
        calendar: @escaping CalendarProvider = { .current },
        sleepUntil: @escaping Sleeper = Self.liveSleep
    ) {
        self.runIteration = { date, calendar in
            let evaluation = await evaluateAndClaim(date, calendar)
            if let claim = evaluation.claim, !Task.isCancelled {
                _ = await runHeadlessRefresh(HeadlessRefreshRunRequest(
                    scheduledFor: claim.scheduledFor,
                    refreshRatingsAndReviews: claim.refreshRatingsAndReviews
                ))
            }
            return DailyRefreshSchedulerIteration(nextCheckAt: evaluation.nextCheckAt)
        }
        self.now = now
        self.calendar = calendar
        self.sleepUntil = sleepUntil
    }

    init(
        runIteration: @escaping IterationRunner,
        now: @escaping DateProvider = { .now },
        calendar: @escaping CalendarProvider = { .current },
        sleepUntil: @escaping Sleeper = Self.liveSleep
    ) {
        self.runIteration = runIteration
        self.now = now
        self.calendar = calendar
        self.sleepUntil = sleepUntil
    }

    func runSingleCheck() async -> DailyRefreshSchedulerIteration {
        await runIteration(now(), calendar())
    }

    func run() async {
        while !Task.isCancelled {
            // A refresh that has started also finishes when the window closes or the schedule changes.
            // It counts as today's refresh, so nothing would make up for it.
            let iteration = await Task { await runSingleCheck() }.value
            guard !Task.isCancelled else { return }

            guard let nextCheckAt = iteration.nextCheckAt else { return }
            let wakeAt = min(
                nextCheckAt,
                now().addingTimeInterval(Self.maximumSleepInterval)
            )
            do {
                try await sleepUntil(wakeAt)
            } catch {
                return
            }
        }
    }

    private static func liveSleep(until date: Date) async throws {
        let seconds = max(0, date.timeIntervalSinceNow)
        try await Task.sleep(for: .seconds(seconds))
    }
}
