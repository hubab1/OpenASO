import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordRankingChecksModelTests {
    private typealias Check = KeywordRankingCrawlSummary

    private let newer = Check.sample("newer", checkedAt: Date(timeIntervalSince1970: 2_000))
    private let older = Check.sample("older", checkedAt: Date(timeIntervalSince1970: 1_000))

    /// The saved checks, and how often the App Store was asked.
    private final class Store {
        var saved: [Check] = []
        var checkCount = 0
    }

    private func source(_ store: Store, check: @escaping @MainActor () async throws -> Void = {})
        -> KeywordRankingChecksModel.Source {
        KeywordRankingChecksModel.Source { store.saved } check: {
            store.checkCount += 1
            try await check()
        }
    }

    @Test
    func theNewestSavedCheckIsShownWithoutAskingTheAppStore() async {
        let store = Store()
        store.saved = [older, newer]
        let model = KeywordRankingChecksModel()
        #expect(model.checks == nil)

        await model.load(from: source(store))

        #expect(model.checks == [newer, older])
        #expect(model.shown == newer)
        #expect(store.checkCount == 0)
    }

    @Test
    func theCheckOfThePageBehindTheSheetIsThereAtOnceAndNeverGetsLost() async {
        let model = KeywordRankingChecksModel(knownCheck: older)
        #expect(model.shown == older)

        let store = Store()
        store.saved = [newer]
        await model.load(from: source(store))
        #expect(model.checks == [newer, older])

        store.saved = [older, newer]
        await model.load(from: source(store))
        #expect(model.checks == [newer, older])
    }

    @Test
    func aKeywordWithoutACheckIsCheckedOnceWhenTheSheetOpens() async throws {
        let store = Store()
        let model = KeywordRankingChecksModel()
        let source = source(store) { store.saved = [newer] }

        await model.load(from: source)
        #expect(model.isChecking)
        try await eventually { !model.isChecking }
        #expect(model.shown == newer)

        store.saved = []
        await model.load(from: source)
        #expect(!model.isChecking)
        #expect(store.checkCount == 1)
    }

    @Test
    func anOlderCheckStaysOpenUntilAPersonGoesBackOrChecksAgain() async throws {
        let store = Store()
        store.saved = [older, newer]
        let model = KeywordRankingChecksModel()
        await model.load(from: source(store))

        model.show(checkWithID: older.id)
        #expect(model.olderCheck == older)
        await model.load(from: source(store))
        #expect(model.shown == older)
        model.showNewest()
        #expect(model.shown == newer)

        // Choosing the newest one in the menu does the same as the button.
        model.show(checkWithID: older.id)
        model.show(checkWithID: newer.id)
        #expect(model.olderCheck == nil)

        model.show(checkWithID: older.id)
        let latest = Check.sample("latest", checkedAt: Date(timeIntervalSince1970: 3_000))
        model.check(with: source(store) { store.saved.append(latest) })
        try await eventually { !model.isChecking }
        #expect(model.olderCheck == nil)
        #expect(model.shown == latest)
    }

    @Test
    func aFailedCheckKeepsTheOldOneAndSaysWhy() async throws {
        let store = Store()
        store.saved = [newer]
        let model = KeywordRankingChecksModel()
        await model.load(from: source(store))

        model.check(with: source(store) { throw OpenASOError.networkUnavailable })
        // A second press while it runs does nothing.
        model.check(with: source(store) { throw OpenASOError.rateLimited })
        try await eventually { !model.isChecking }

        #expect(store.checkCount == 1)
        #expect(model.shown == newer)
        #expect(model.error == ErrorText(OpenASOError.networkUnavailable))
        model.closeError()
        #expect(model.error == nil)
    }

    @Test
    func aStoppedCheckIsNoError() async throws {
        let store = Store()
        let model = KeywordRankingChecksModel()

        await model.load(from: source(store) { try await Task.sleep(for: .seconds(60)) })
        model.stopChecking()
        try await eventually { !model.isChecking }

        #expect(model.error == nil)
        #expect(model.checks == [])
        #expect(model.shown == nil)
    }

    @Test
    func aStoreThatCannotBeReadIsAnErrorAndStartsNoCheck() async {
        let model = KeywordRankingChecksModel()

        await model.load(from: KeywordRankingChecksModel.Source {
            throw OpenASOError.unexpectedResponse
        } check: {
            Issue.record("Nobody knows yet whether a check is needed")
        })

        #expect(model.checks == nil)
        #expect(!model.isChecking)
        #expect(model.error == ErrorText(OpenASOError.unexpectedResponse))
    }
}
