import Foundation
import Testing
@testable import OpenASO

@MainActor
struct KeywordResearchProjectCopyModelTests {
    // MARK: The app

    @Test
    func theOpenAppComesBeforeTheAppOfTheProjectAndTheOnlyApp() {
        let apps = [granola, minutes]

        #expect(apps.bestMatch(preferredAppStoreID: 1, bundleID: "com.example.minutes", name: "") == granola)
        #expect(apps.bestMatch(preferredAppStoreID: 9, bundleID: " COM.example.Minutes ", name: "Granola") == minutes)
        #expect(apps.bestMatch(preferredAppStoreID: nil, bundleID: "", name: "granola") == granola)
        #expect(apps.bestMatch(preferredAppStoreID: nil, bundleID: "com.example.other", name: "") == nil)
        #expect([minutes].bestMatch(preferredAppStoreID: nil, bundleID: "com.example.other", name: "") == minutes)
        #expect([].bestMatch(preferredAppStoreID: nil, bundleID: "", name: "") == nil)
    }

    @Test
    func theOtherAppHasANameOnlyWhenTheBundleIDsDiffer() async {
        let project = copyProject(bundleID: "com.example.minutes")
        func otherAppName(
            apps: [KeywordResearchCopyTargetSnapshot],
            projectAppName: String = "",
            compatibility: KeywordResearchBundleCompatibility = .mismatch
        ) async -> String? {
            let model = makeModel(project: project, apps: apps, preferredAppStoreID: 1, projectAppName: projectAppName) { target in
                copyPreview(project: project, target: target, ["notes"], compatibility: compatibility)
            }
            await model.loadEverything()
            return model.otherAppName
        }

        #expect(await otherAppName(apps: [granola, minutes]) == "Minutes")
        #expect(await otherAppName(apps: [granola], projectAppName: "Fireflies") == "Fireflies")
        #expect(await otherAppName(apps: [granola]) == "com.example.minutes")
        #expect(await otherAppName(apps: [granola], projectAppName: "Granola") == "com.example.minutes")
        #expect(await otherAppName(apps: [granola, minutes], compatibility: .unavailable) == nil)
    }

    // MARK: The list

    @Test
    func allNewKeywordsHaveATickAndTheMostPopularComeFirst() async {
        let project = copyProject()
        let model = makeModel(project: project, apps: [granola]) { target in
            copyPreview(
                project: project, target: target, ["standup notes", "meeting notes", "dictation", "ai notes"],
                existing: ["dictation"], popularity: ["meeting notes": 63, "standup notes": 20, "dictation": 80]
            )
        }
        #expect(model.apps == nil)

        await model.loadEverything()

        #expect(model.selectedApp == granola)
        #expect(model.newKeywords.map(\.keyword.term) == ["meeting notes", "standup notes", "ai notes"])
        #expect(model.existingKeywords.map(\.keyword.term) == ["dictation"])
        #expect(model.tickedCount == 3)
        #expect(model.canCopy)

        model.setTicked(false, for: model.newKeywords)
        #expect(model.tickedCount == 0)
        #expect(!model.canCopy)
    }

    @Test
    func keywordsSelectedInTheProjectAreOnTopAndTheOnlyOnesWithATick() async {
        let project = copyProject()
        let model = makeModel(project: project, apps: [granola], keywordIDs: [keywordID("ai notes"), keywordID("dictation")]) {
            copyPreview(
                project: project, target: $0, ["meeting notes", "ai notes", "dictation"],
                existing: ["dictation"], popularity: ["meeting notes": 63]
            )
        }

        await model.loadEverything()

        #expect(model.newKeywords.map(\.keyword.term) == ["ai notes", "meeting notes"])
        #expect(model.newKeywords.filter(model.isTicked).map(\.keyword.term) == ["ai notes"])
        #expect(!model.hasOnlyExistingSelection)
    }

    @Test
    func aSelectionThatTheAppHasAlreadyIsPointedOut() async {
        let project = copyProject()
        let model = makeModel(project: project, apps: [granola], keywordIDs: [keywordID("dictation")]) {
            copyPreview(project: project, target: $0, ["meeting notes", "dictation"], existing: ["dictation"])
        }

        await model.loadEverything()

        #expect(model.hasOnlyExistingSelection)
        #expect(!model.canCopy)
    }

    @Test
    func ticksStayWhenAnotherAppIsChosen() async throws {
        let project = copyProject()
        let model = makeModel(project: project, apps: [granola, minutes], preferredAppStoreID: granola.appStoreID) { target in
            copyPreview(
                project: project, target: target, ["ai notes", "dictation", "meeting notes"],
                existing: target == granola ? ["dictation"] : []
            )
        }
        await model.loadEverything()
        model.setTicked(false, for: [try #require(model.newKeywords.first)])

        model.selectedAppStoreID = minutes.appStoreID
        #expect(model.newKeywords.isEmpty)
        await model.load()

        #expect(model.newKeywords.filter(model.isTicked).map(\.keyword.term) == ["dictation", "meeting notes"])
    }

    @Test
    func aLateListOfAnotherAppIsIgnored() async {
        let project = copyProject()
        let answers = ControlledOperation<KeywordResearchProjectCopyPreview>()
        let model = makeModel(project: project, apps: [granola, minutes], preferredAppStoreID: granola.appStoreID) { _ in
            try await answers.call()
        }
        await model.load()
        let first = Task { await model.load() }
        await answers.waitForCallCount(1)
        model.selectedAppStoreID = minutes.appStoreID
        let second = Task { await model.load() }
        await answers.waitForCallCount(2)

        await answers.succeed(at: 1, with: copyPreview(project: project, target: minutes, ["ai notes"]))
        await second.value
        await answers.succeed(at: 0, with: copyPreview(project: project, target: granola, ["dictation"]))
        await first.value

        #expect(model.preview?.target == minutes)
        #expect(model.newKeywords.map(\.keyword.term) == ["ai notes"])
    }

    @Test
    func aFailedListCanBeLoadedAgain() async {
        let project = copyProject()
        let attempts = Recorder<Int64>()
        let model = makeModel(project: project, apps: [granola]) { target in
            await attempts.record(target.appStoreID)
            if await attempts.values.count == 1 { throw SecretTestError(message: "disk error") }
            return copyPreview(project: project, target: target, ["ai notes"])
        }

        await model.loadEverything()
        #expect(model.problem == .loadingFailed(ErrorText("disk error")))
        #expect(!model.canCopy)

        await model.load()
        #expect(model.problem == nil)
        #expect(model.canCopy)
    }

    @Test
    func anAppThatWasAddedIsChosenAtOnce() async {
        let project = copyProject()
        let sidebar = Recorder<KeywordResearchCopyTargetSnapshot>()
        let model = KeywordResearchProjectCopyModel(project: project, dependencies: dependencies(
            loadApps: { await sidebar.values },
            preview: { target in copyPreview(project: project, target: target, ["ai notes"]) }
        ))
        await model.loadEverything()
        #expect(model.apps == [])
        #expect(model.selectedApp == nil)

        await sidebar.record(granola)
        await model.reloadApps()

        #expect(model.selectedApp == granola)
    }

    // MARK: Copying

    @Test
    func onlyTickedKeywordsAreCopiedAndTheirRanksChecked() async {
        let project = copyProject()
        let copies = Recorder<KeywordResearchProjectCopyPreview>()
        let check = ControlledOperation<KeywordResearchPostCopyRefreshSummary>()
        let checks = Recorder<KeywordResearchPostCopyRefreshPlan>()
        let model = makeModel(project: project, apps: [granola], keywordIDs: [keywordID("ai notes")]) { target in
            copyPreview(project: project, target: target, ["ai notes", "meeting notes", "dictation"], existing: ["dictation"])
        } copy: { preview in
            await copies.record(preview)
            return copyResult(preview)
        } refresh: { plan in
            await checks.record(plan)
            return try await check.call()
        }
        await model.loadEverything()

        await model.copy()
        await model.copy()

        #expect(await copies.values.map { $0.items.map(\.keyword.term) } == [["ai notes"]])
        #expect(model.result?.totalKeywordCount == 1)
        #expect(model.rankCheck == .running)
        await check.waitForCallCount(1)
        #expect(await checks.values == [
            KeywordResearchPostCopyRefreshPlan(target: granola, trackIdentityKeys: ["1-ai notes"], storefronts: ["us"]),
        ])

        await check.succeed(at: 0, with: KeywordResearchPostCopyRefreshSummary())
        await waitUntil { model.rankCheck == .finished }
    }

    @Test
    func aFailedRankCheckIsRepeatedWithoutCopyingAgain() async {
        let project = copyProject()
        let copies = Recorder<KeywordResearchProjectCopyPreview>()
        let check = ControlledOperation<KeywordResearchPostCopyRefreshSummary>()
        let model = makeModel(project: project, apps: [granola]) { target in
            copyPreview(project: project, target: target, ["ai notes", "meeting notes"])
        } copy: { preview in
            await copies.record(preview)
            return copyResult(preview)
        } refresh: { _ in
            try await check.call()
        }
        await model.loadEverything()
        await model.copy()

        await check.waitForCallCount(1)
        await check.succeed(at: 0, with: KeywordResearchPostCopyRefreshSummary(failedCount: 1, error: ErrorText("Offline")))
        await waitUntil { model.rankCheck == .failed(count: 1, ErrorText("Offline")) }

        model.checkRanks()
        #expect(model.rankCheck == .running)
        await check.waitForCallCount(2)
        await check.fail(at: 0, with: OpenASOError.networkUnavailable)
        await waitUntil { model.rankCheck == .failed(count: 2, ErrorText(OpenASOError.networkUnavailable)) }
        #expect(await copies.values.count == 1)
    }

    @Test(arguments: [
        KeywordResearchProjectCopyError.stalePreview,
        KeywordResearchProjectCopyError.staleTarget(1),
        KeywordResearchProjectStoreError.staleProjectRevision(UUID()),
    ] as [any Error])
    func anOutdatedListIsLoadedAgainAndKeepsItsTicks(error: any Error) async throws {
        let project = copyProject()
        let loads = Recorder<Int64>()
        let model = makeModel(project: project, apps: [granola]) { target in
            await loads.record(target.appStoreID)
            let isFirst = await loads.values.count == 1
            return copyPreview(
                project: project, target: target,
                isFirst ? ["ai notes", "meeting notes"] : ["ai notes", "meeting notes", "new idea"]
            )
        } copy: { _ in
            throw error
        }
        await model.loadEverything()
        model.setTicked(false, for: [try #require(model.newKeywords.first)])

        await model.copy()

        #expect(model.problem == .changedMeanwhile)
        #expect(model.result == nil)
        #expect(model.newKeywords.map(\.keyword.term) == ["ai notes", "meeting notes", "new idea"])
        #expect(model.newKeywords.filter(model.isTicked).map(\.keyword.term) == ["meeting notes"])
        #expect(model.canCopy)
    }

    @Test
    func anOutdatedListIsNotKeptWhenLoadingItAgainFails() async {
        let project = copyProject()
        let loads = Recorder<Int64>()
        let model = makeModel(project: project, apps: [granola]) { target in
            await loads.record(target.appStoreID)
            if await loads.values.count == 2 { throw SecretTestError(message: "disk error") }
            return copyPreview(project: project, target: target, ["ai notes"])
        } copy: { _ in
            throw KeywordResearchProjectCopyError.stalePreview
        }
        await model.loadEverything()

        await model.copy()

        #expect(model.problem == .loadingFailed(ErrorText("disk error")))
        #expect(model.newKeywords.isEmpty)
        #expect(!model.canCopy)
    }

    @Test
    func aDeletedAppIsNamedAndAnotherOneCanBeChosen() async {
        let project = copyProject()
        let loads = Recorder<Int>()
        let model = KeywordResearchProjectCopyModel(project: project, preferredAppStoreID: 1, dependencies: dependencies(
            loadApps: {
                await loads.record(1)
                return await loads.values.count == 1 ? [granola, minutes] : [minutes]
            },
            preview: { target in copyPreview(project: project, target: target, ["ai notes"]) },
            copy: { _ in throw KeywordResearchProjectCopyError.targetNotFound(1) }
        ))
        await model.loadEverything()

        await model.copy()

        #expect(model.problem == .appRemoved(name: "Granola"))
        #expect(model.selectedApp == minutes)
        await model.load()
        #expect(model.problem == .appRemoved(name: "Granola"))
        #expect(model.newKeywords.map(\.keyword.term) == ["ai notes"])
    }

    @Test
    func aDeletedProjectAndAFailedCopyAreToldApart() async {
        let project = copyProject()
        for (error, problem) in [
            (KeywordResearchProjectStoreError.projectNotFound(project.id), .projectDeleted),
            (SecretTestError(message: "disk full"), .copyingFailed(ErrorText("disk full"))),
        ] as [(any Error, KeywordResearchProjectCopyModel.Problem)] {
            let model = makeModel(project: project, apps: [granola]) { target in
                copyPreview(project: project, target: target, ["ai notes"])
            } copy: { _ in
                throw error
            }
            await model.loadEverything()

            await model.copy()

            #expect(model.problem == problem)
            #expect(!model.isCopying)
        }
    }
}

private extension KeywordResearchProjectCopyModel {
    /// Does what the window does when it opens: the apps first, then the list of the chosen app.
    func loadEverything() async {
        await load()
        await load()
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<1_000 where !condition() {
        try? await Task.sleep(for: .milliseconds(5))
    }
    #expect(condition())
}

private typealias CopyRefresh = @MainActor @Sendable (
    KeywordResearchPostCopyRefreshPlan
) async throws -> KeywordResearchPostCopyRefreshSummary

@MainActor
private func makeModel(
    project: KeywordResearchProjectSnapshot,
    apps: [KeywordResearchCopyTargetSnapshot],
    keywordIDs: Set<UUID>? = nil,
    preferredAppStoreID: Int64? = nil,
    projectAppName: String = "",
    preview: @escaping @Sendable (KeywordResearchCopyTargetSnapshot) async throws -> KeywordResearchProjectCopyPreview,
    copy: @escaping @Sendable (KeywordResearchProjectCopyPreview) async throws -> KeywordResearchProjectCopyResult = { copyResult($0) },
    refresh: @escaping CopyRefresh = { _ in KeywordResearchPostCopyRefreshSummary() }
) -> KeywordResearchProjectCopyModel {
    KeywordResearchProjectCopyModel(
        project: project,
        keywordIDs: keywordIDs,
        preferredAppStoreID: preferredAppStoreID,
        projectAppName: projectAppName,
        dependencies: dependencies(loadApps: { apps }, preview: preview, copy: copy, refresh: refresh)
    )
}

private func dependencies(
    loadApps: @escaping @Sendable () async throws -> [KeywordResearchCopyTargetSnapshot],
    preview: @escaping @Sendable (KeywordResearchCopyTargetSnapshot) async throws -> KeywordResearchProjectCopyPreview,
    copy: @escaping @Sendable (KeywordResearchProjectCopyPreview) async throws -> KeywordResearchProjectCopyResult = { copyResult($0) },
    refresh: @escaping CopyRefresh = { _ in KeywordResearchPostCopyRefreshSummary() }
) -> KeywordResearchProjectCopyDependencies {
    KeywordResearchProjectCopyDependencies(
        loadApps: loadApps,
        loadPreview: { _, appStoreID in
            try await preview(appStoreID == granola.appStoreID ? granola : minutes)
        },
        copy: copy,
        refreshCopiedKeywords: refresh
    )
}

private let granola = copyTarget(1, name: "Granola - AI Meeting Notes", bundleID: "com.example.granola")
private let minutes = copyTarget(2, name: "Minutes: AI Meeting Note Taker", bundleID: "com.example.minutes")

private func copyProject(bundleID: String? = nil) -> KeywordResearchProjectSnapshot {
    KeywordResearchProjectSnapshot(
        id: UUID(),
        incarnationID: UUID(),
        name: "Next release",
        bundleID: bundleID,
        defaultStorefront: "us",
        defaultPlatform: .iphone,
        notes: "",
        createdAt: testDate,
        updatedAt: testDate
    )
}

private func copyTarget(_ appStoreID: Int64, name: String, bundleID: String?) -> KeywordResearchCopyTargetSnapshot {
    KeywordResearchCopyTargetSnapshot(
        persistentIdentifierToken: Data("\(appStoreID)".utf8),
        appStoreID: appStoreID,
        createdAt: testDate,
        name: name,
        bundleID: bundleID,
        subtitle: nil,
        sellerName: nil,
        iconURLString: nil,
        defaultPlatform: .iphone
    )
}

/// The same keyword has the same ID in every list of a test.
private func keywordID(_ term: String) -> UUID {
    var bytes = Array(term.utf8.prefix(16))
    bytes += Array(repeating: 0, count: 16 - bytes.count)
    return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
}

private func copyPreview(
    project: KeywordResearchProjectSnapshot,
    target: KeywordResearchCopyTargetSnapshot,
    _ terms: [String],
    existing: Set<String> = [],
    popularity: [String: Int] = [:],
    compatibility: KeywordResearchBundleCompatibility = .matches
) -> KeywordResearchProjectCopyPreview {
    KeywordResearchProjectCopyPreview(
        project: project,
        target: target,
        bundleCompatibility: compatibility,
        items: terms.map { term in
            KeywordResearchProjectCopyItem(
                keyword: makeKeyword(id: keywordID(term), incarnationID: keywordID(term), project: project, term: term),
                trackIdentityKey: "\(target.appStoreID)-\(term)",
                disposition: existing.contains(term) ? .alreadyPresent : .add,
                popularity: popularity[term]
            )
        }
    )
}

private func copyResult(_ preview: KeywordResearchProjectCopyPreview) -> KeywordResearchProjectCopyResult {
    KeywordResearchProjectCopyResult(
        project: preview.project,
        target: preview.target,
        trackIdentityKeys: preview.trackIdentityKeys,
        insertedTrackIdentityKeys: preview.trackIdentityKeys,
        alreadyPresentTrackIdentityKeys: [],
        convergedCompletedCopy: false
    )
}
