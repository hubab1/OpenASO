import Foundation
import Observation

/// The import of one file, from reading it to saving its keywords.
@Observable
@MainActor
final class KeywordImportModel: Identifiable {
    enum Phase: Equatable {
        case reading
        case unreadable(ErrorText)
        /// The plan shows what will happen.
        case ready
        case saving
        case cancelling
        case finished
    }

    let fileURL: URL
    let app: AppDetailRefreshAppSnapshot

    private(set) var phase = Phase.reading
    private(set) var file: KeywordFile?
    private(set) var plan: KeywordImportPlan?
    private(set) var savedCount = 0
    /// What went wrong with the last try to plan or to save.
    private(set) var error: ErrorText?
    var choices: KeywordImportPlan.Choices
    var updatesNotes = false

    /// Whether some rows don't name their device.
    private(set) var needsDevice = false

    @ObservationIgnored private let modelStore: BackgroundModelStore?
    @ObservationIgnored private var savingTask: Task<Void, Never>?

    init(fileURL: URL, app: AppDetailRefreshAppSnapshot, modelStore: BackgroundModelStore?) {
        self.fileURL = fileURL
        self.app = app
        self.modelStore = modelStore
        choices = KeywordImportPlan.Choices(appStoreID: app.appStoreID, platform: app.defaultPlatform)
    }

    var needsCountries: Bool { file?.needsCountries == true }
    var skippedRows: [KeywordFile.SkippedRow] { file?.skippedRows ?? [] }

    /// False while the numbers for the last choice are still being counted.
    var canSave: Bool {
        guard phase == .ready, let plan, plan.choices == choices else { return false }
        return plan.changesSomething(updatesNotes: updatesNotes)
    }

    // MARK: - Reading

    /// Reads the file once, and works out what its import does with the choices.
    func prepare() async {
        guard let modelStore, phase == .reading || phase == .ready else { return }
        do {
            let file = if let file { file } else { try await Self.read(fileURL) }
            self.file = file
            needsDevice = file.keywords.contains { $0.platform.isEmpty }
            let choices = choices
            let plan = try await modelStore.read { try KeywordImportPlan(file, choices: choices, in: $0) }
            guard choices == self.choices, phase == .reading || phase == .ready else { return }
            self.plan = plan
            error = nil
            phase = .ready
        } catch is CancellationError {
            return
        } catch let error as KeywordImportError where file?.needsCountries == true {
            // Fewer countries solve it.
            plan = nil
            self.error = ErrorText(error.localizedDescription)
            phase = .ready
        } catch {
            phase = .unreadable(Self.text(of: error))
        }
    }

    @concurrent
    private static func read(_ url: URL) async throws -> KeywordFile {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        return try KeywordFile(Data(contentsOf: url))
    }

    private static func text(of error: any Error) -> ErrorText {
        switch error {
        case is CSVError, is KeywordImportError:
            return ErrorText(error.localizedDescription)
        default:
            let cause = ErrorText(error)
            return ErrorText("This file could not be read.", details: cause.details ?? cause.message)
        }
    }

    // MARK: - Saving

    /// - Parameter finish: Gets what came in, once everything is saved.
    func save(finish: @escaping (KeywordImportRecord) -> Void) {
        guard canSave, let plan, let modelStore else { return }
        phase = .saving
        savedCount = 0
        error = nil
        let updatesNotes = updatesNotes
        savingTask = Task {
            do {
                let record = try await KeywordImporter(modelStore: modelStore)
                    .run(plan, updatesNotes: updatesNotes) { savedCount = $0 }
                phase = .finished
                finish(record)
            } catch {
                let wasCancelled = phase == .cancelling
                phase = wasCancelled ? .finished : .ready
                if !wasCancelled { self.error = ErrorText(error) }
            }
            savingTask = nil
        }
    }

    /// Stops saving. What was saved already goes away again.
    func cancelSaving() {
        guard phase == .saving else { return }
        phase = .cancelling
        savingTask?.cancel()
    }
}
