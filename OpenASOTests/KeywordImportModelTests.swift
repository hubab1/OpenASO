import Foundation
import SwiftData
import Testing
@testable import OpenASO

@MainActor
struct KeywordImportModelTests {
    private let modelStore: BackgroundModelStore
    private let app = makeTrackedApp(1)

    init() throws {
        modelStore = BackgroundModelStore(
            modelContainer: try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: true)
        )
        let modelContext = ModelContext(modelStore.modelContainer)
        modelContext.insert(app)
        try insertKeyword("budget", of: app, in: modelContext).notes = "old"
        try modelContext.save()
    }

    @Test
    func aFileWithoutCountriesWaitsForThem() async throws {
        let model = try await model(for: "money\nphoto\n")
        #expect(model.phase == .ready)
        #expect(model.needsCountries)
        #expect(model.needsDevice)
        #expect(!model.canSave)

        model.choices.countries = ["us", "de"]
        // The numbers still belong to the choices before.
        #expect(!model.canSave)
        await model.prepare()
        #expect(model.canSave)
        #expect(model.plan?.actionTitle == "Import 4 Keywords")
    }

    @Test
    func tooManyCountriesCanBeTakenAwayAgain() async throws {
        let model = try await model(for: (1...1_000).map { "keyword \($0)" }.joined(separator: "\n"))
        model.choices.countries = Set(StorefrontCatalog.definitions.map(\.code))
        await model.prepare()
        #expect(model.phase == .ready)
        #expect(model.error != nil)
        #expect(!model.canSave)

        model.choices.countries = ["us"]
        await model.prepare()
        #expect(model.error == nil)
        #expect(model.canSave)
    }

    @Test
    func aFileThatCannotBeUsedSaysWhy() async throws {
        let model = try await model(for: "Name;Rang\nfocus;3\n")
        #expect(model.phase == .unreadable(ErrorText(
            "This file has the columns Name and Rang. OpenASO needs a column Keyword."
        )))

        let missing = KeywordImportModel(
            fileURL: URL(filePath: "/missing.csv"), app: AppDetailRefreshAppSnapshot(app), modelStore: modelStore
        )
        await missing.prepare()
        guard case .unreadable(let error) = missing.phase else {
            Issue.record("A missing file was read.")
            return
        }
        #expect(error.message == "This file could not be read.")
        #expect(error.details != nil)
    }

    @Test
    func differentNotesAreUpdatedOnlyWhenChosen() async throws {
        let model = try await model(for: "Keyword,Country,Device,Note\nbudget,us,iPhone,new\n")
        #expect(!model.needsDevice)
        #expect(!model.canSave)
        model.updatesNotes = true
        #expect(model.canSave)

        let record = await withCheckedContinuation { continuation in
            model.save { continuation.resume(returning: $0) }
        }
        #expect(record.message == "1 note updated")
        #expect(model.phase == .finished)
    }

    private func model(for text: String) async throws -> KeywordImportModel {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).csv")
        try Data(text.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = KeywordImportModel(fileURL: url, app: AppDetailRefreshAppSnapshot(app), modelStore: modelStore)
        await model.prepare()
        return model
    }
}
