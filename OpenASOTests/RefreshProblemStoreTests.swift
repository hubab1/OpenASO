import Foundation
import Testing
@testable import OpenASO

/// The one source for the cards, the signs in the sidebar and the line above the page of an app.
@MainActor
struct RefreshProblemStoreTests {
    private let settings: AppSettingsStore
    private let store: RefreshProblemStore

    init() {
        settings = AppSettingsStore(defaults: RefreshSample.defaults())
        store = RefreshProblemStore(settings: settings)
    }

    @Test
    func aProblemStaysUntilALaterRefreshWorks() throws {
        let request = RefreshSample.request(keywords: 36)
        store.keep(RefreshSample.result(of: request, failedKeywords: 4), of: request)

        let card = try #require(RefreshProblemCard(problems: store.problems))
        #expect(card.title == "Granola")
        #expect(card.text == "4 of 36 keywords could not be updated")
        #expect(card.reasons == ["Apple is limiting requests. Try again in a few minutes."])
        #expect(card.details == "HTTP 429 from itunes.apple.com")
        #expect(card.announcement == "Granola. 4 of 36 keywords could not be updated. "
            + "Apple is limiting requests. Try again in a few minutes.")

        store.keep(RefreshSample.result(of: request), of: request)
        #expect(store.problems.isEmpty)
        #expect(RefreshProblemCard(problems: store.problems) == nil)
    }

    @Test
    func tryAgainCoversExactlyWhatFailed() {
        let request = RefreshSample.request(keywords: 3, countries: ["us", "de"], ratings: true)
        store.keep(RefreshSample.result(of: request, failedKeywords: 1, failedCountries: ["de"]), of: request)

        #expect(store.problems[1]?.failedParts == [.keywords(["1-0"]), .ratings(["de"])])
        #expect(store.problems[1]?.summary == "1 of 3 keywords and ratings in Germany could not be updated")
    }

    @Test
    func severalAppsSayHowManyWorked() throws {
        for (id, name) in [(Int64(2), "Otter: Transcribe"), (3, "Fireflies")] {
            let request = RefreshSample.request(id, name: name, keywords: 20)
            store.keep(RefreshSample.result(of: request, failedKeywords: 5), of: request)
        }
        #expect(RefreshProblemCard(problems: store.problems)?.title == "2 apps could not be updated")

        store.finishRun(appCount: 12, failedAppStoreIDs: [2, 3])
        let card = try #require(RefreshProblemCard(problems: store.problems, lastRun: store.lastRun))
        #expect(card.title == "10 apps updated, 2 failed")
        #expect(card.reasons == ["Fireflies and Otter: Apple is limiting requests. Try again in a few minutes."])
        #expect(card.details?.contains("Otter: Transcribe: 5 of 20 keywords could not be updated.") == true)
        #expect(Set(card.appStoreIDs) == [2, 3])

        store.closeCard()
        #expect(store.problems.isEmpty)
    }

    @Test
    func theReasonOfManyAppsStandsAlone() throws {
        for id in Int64(1)...4 {
            let request = RefreshSample.request(id, name: "Note Taker \(id) - Voice to Text", keywords: 2)
            store.keep(RefreshSample.result(of: request, failedKeywords: 2), of: request)
        }
        let card = try #require(RefreshProblemCard(problems: store.problems))
        #expect(card.title == "4 apps could not be updated")
        #expect(card.reasons == ["Apple is limiting requests. Try again in a few minutes."])
        #expect(card.details?.contains("Note Taker 4 - Voice to Text: 2 keywords could not be updated.") == true)
    }

    @Test
    func closingOnePageKeepsTheProblemOfTheOther() {
        let request = RefreshSample.request(keywords: 3, ratings: true)
        store.keep(RefreshSample.result(of: request, failedKeywords: 1, failedCountries: ["us"]), of: request)
        store.close(ofApp: 1, on: .keywords)
        #expect(store.problems[1]?.keywords.isEmpty == true)
        #expect(store.problems[1]?.ratings != nil)
        store.close(ofApp: 1, on: .ratings)
        #expect(store.problems.isEmpty)
    }

    @Test
    func popularityOfAllAppsHasItsOwnReason() throws {
        store.keep(popularityProblem: ErrorText("Your Apple Ads sign-in has expired."), ofApp: nil)
        let card = try #require(RefreshProblemCard(problems: store.problems, popularityProblem: store.popularityProblem))
        #expect(card.text == "Popularity could not be updated")
        #expect(card.reasons == ["Your Apple Ads sign-in has expired."])
        #expect(card.missesOnlyPopularity && card.appStoreIDs.isEmpty)
        store.keep(popularityProblem: nil, ofApp: nil)
        #expect(store.popularityProblem == nil)
    }

    // MARK: - Daily refresh

    @Test
    func failedAppsOfTheNightAreOnTheCardAndOnTheirRows() throws {
        readNight(failed: [RefreshSample.failedApp(1, "Otter"), RefreshSample.failedApp(2, "Fireflies")])

        #expect(store.problems.keys.sorted() == [1, 2])
        let daily = try #require(store.dailyProblem)
        let card = try #require(RefreshProblemCard(daily: daily, problems: store.problems))
        #expect(card.title.hasSuffix(": 8 of 10 apps updated"))
        #expect(card.reasons == ["Apple limited the requests for Otter and Fireflies."])
        #expect(daily.retry == .apps([1, 2]))
    }

    @Test
    func aClosedAppDoesNotComeBackWithTheNextTry() {
        readNight(failed: [RefreshSample.failedApp(1, "Otter"), RefreshSample.failedApp(2, "Fireflies")])
        store.close(ofApp: 1)
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(store.problems.keys.sorted() == [2])

        store.closeDailyCard()
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(store.problems.isEmpty)
        #expect(store.dailyProblem == nil)
        // Settings still says what happened.
        #expect(settings.lastBackgroundRefreshRun?.failedApps?.count == 2)
    }

    @Test
    func closingOnePageKeepsWhatTheNightSaysAboutTheOther() {
        let parts = FailedAppRefresh.Parts(keywordIDs: ["1-0"], ratingsCountries: ["de"], includesRatings: true)
        readNight(failed: [RefreshSample.failedApp(1, "Otter", parts: parts), RefreshSample.failedApp(2, "Fireflies")])
        store.close(ofApp: 1, on: .ratings)
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(store.problems[1]?.failedParts == [.keywords(["1-0"])])

        // Also after OpenASO was opened again.
        let nextStore = RefreshProblemStore(settings: settings)
        nextStore.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(nextStore.problems[1]?.failedParts == [.keywords(["1-0"])])

        nextStore.close(ofApp: 1, on: .keywords)
        nextStore.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(nextStore.problems.keys.sorted() == [2])
        #expect(settings.lastBackgroundRefreshRun?.failedApps?.count == 2)
    }

    @Test
    func anAppThatAPersonRefreshedLeavesTheResultOfTheNight() {
        let parts = FailedAppRefresh.Parts(keywordIDs: ["1-0"])
        readNight(failed: [RefreshSample.failedApp(1, "Otter", parts: parts), RefreshSample.failedApp(2, "Fireflies")])

        let request = RefreshSample.request(1, name: "Otter", keywords: 1)
        store.keep(RefreshSample.result(of: request), of: request)
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(store.problems.keys.sorted() == [2])
        #expect(settings.lastBackgroundRefreshRun?.failedApps?.map(\.appStoreID) == [2])
    }

    @Test
    func aNewerProblemWinsOverTheNightAndALaterNightClearsIt() {
        let request = RefreshSample.request(1, name: "Otter", keywords: 3)
        readNight(failed: [RefreshSample.failedApp(1, "Otter", parts: .init(keywordIDs: ["1-0"]))])
        store.keep(RefreshSample.result(of: request, failedKeywords: 2), of: request)
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(store.problems[1]?.isFromDailyRefresh == false)
        #expect(store.problems[1]?.keywords.count == 2)

        settings.recordBackgroundRefreshRun(RefreshSample.record(
            .success, planned: 10, scheduledFor: .now.addingTimeInterval(60)
        ))
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
        #expect(store.problems.isEmpty)
    }

    private func readNight(failed: [FailedAppRefresh]) {
        settings.recordBackgroundRefreshRun(RefreshSample.record(
            .partialFailure, planned: 10, failed: failed, scheduledFor: .now.addingTimeInterval(-3600)
        ))
        store.readDailyRecord(lastClaimedAt: nil, isRunning: false)
    }
}

struct DailyRefreshProblemTests {
    private let otter = RefreshSample.failedApp(1, "Otter")

    @Test
    func theCardNamesTheNightOnlyWhenItWasNight() {
        #expect(problem(hour: 5)?.title == "Last night: 8 of 10 apps updated")
        #expect(problem(hour: 23, day: 23)?.title == "Last night: 8 of 10 apps updated")
        #expect(problem(hour: 14, day: 23)?.title == "Daily refresh: 8 of 10 apps updated")
        #expect(problem(hour: 5, day: 21)?.title == "Daily refresh: 8 of 10 apps updated")
    }

    @Test
    func aNightWithoutProblemsShowsNothing() {
        for disposition in [HeadlessRefreshRunDisposition.success, .noWork, .cancelled] {
            #expect(read(RefreshSample.record(disposition, planned: 10, scheduledFor: RefreshSample.at(hour: 5))) == nil)
        }
        #expect(read(nil) == nil)
    }

    @Test
    func anInterruptedNightCanBeTriedAgainOnceItNoLongerRuns() {
        let record = RefreshSample.record(.success, planned: 10, scheduledFor: RefreshSample.at(day: 23, hour: 5))
        let claimed = RefreshSample.at(hour: 5)
        #expect(read(record, claimedAt: claimed)?.title == "Last night: not finished")
        #expect(read(record, claimedAt: claimed)?.retry == .allApps)
        #expect(read(record, claimedAt: claimed, isRunning: true) == nil)

        var closed = record
        closed.closedAt = RefreshSample.at(hour: 8)
        #expect(read(closed, claimedAt: claimed) == nil)
    }

    @Test
    func failedResearchKeywordsPointToTheirPage() {
        let record = RefreshSample.record(
            .partialFailure, planned: 10, research: .init(planned: 8, completed: 8, failed: 3),
            scheduledFor: RefreshSample.at(hour: 5)
        )
        #expect(read(record)?.title == "Last night: 3 keywords could not be checked")
        #expect(read(record)?.retry == nil)
    }

    private func problem(hour: Int, day: Int = 24) -> DailyRefreshProblem? {
        read(RefreshSample.record(
            .partialFailure, planned: 10, failed: [otter, RefreshSample.failedApp(2, "Fireflies")],
            scheduledFor: RefreshSample.at(day: day, hour: hour)
        ))
    }

    private func read(
        _ record: BackgroundRefreshRunRecord?, claimedAt: Date? = nil, isRunning: Bool = false
    ) -> DailyRefreshProblem? {
        DailyRefreshProblem(
            record: record, lastClaimedAt: claimedAt, isRunning: isRunning, now: RefreshSample.at(hour: 9),
            calendar: RefreshSample.calendar
        )
    }
}

struct ActivityCardReasonsTests {
    @Test
    func aLongTextWaitsBehindDetailsInsteadOfBeingCut() {
        let long = String(repeating: "Apple is limiting requests. ", count: 8)
        #expect(ActivityCardReasons(["Short."], details: nil).shown == ["Short."])
        #expect(ActivityCardReasons(["Short."], details: nil).details == nil)
        let reasons = ActivityCardReasons(["Short.", long], details: "HTTP 429")
        #expect(reasons.shown == ["Short."])
        #expect(reasons.details == "\(long)\nHTTP 429")
    }

    @Test
    func theFirstReasonShowsHoweverLongItIs() {
        let long = String(repeating: "Apple is limiting requests. ", count: 8)
        let reasons = ActivityCardReasons([long, "Short."], details: "HTTP 429")
        #expect(reasons.shown == [long])
        #expect(reasons.details == "Short.\nHTTP 429")
    }
}
