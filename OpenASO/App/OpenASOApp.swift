import Foundation
import SwiftData
import SwiftUI

@main
struct OpenASOApp: App {
    @State private var updaterController: SparkleUpdaterController
    @State private var launchAlert: AppLaunchAlertContext?

    @State private var startupState: OpenASOStartupState = .preparing
    @State private var isPreparingStartup = false
    @State private var preparationProgress = StoragePreparationProgress.opening

    init() {
        let executionMode = OpenASOExecutionMode(
            arguments: ProcessInfo.processInfo.arguments
        )
        if executionMode.suppressesApplicationUI {
            _ = NSApplication.shared.setActivationPolicy(.prohibited)
        }

        if executionMode == .backgroundRefresh {
            Self.runBackgroundRefreshAndExit()
        }

        if executionMode == .mcpStdio {
            switch Self.makeStartupState() {
            case .ready(_, let services):
                Self.runMCPStdioAndExit(serverProvider: services.mcpServerProvider)
            case .storeUnavailable(let error):
                Self.exitMCPStdio(with: error.diagnosticReport)
            case .preparing:
                preconditionFailure("Synchronous startup cannot return a preparing state.")
            }
        }

        // Only the graphical app looks for updates.
        _updaterController = State(initialValue: SparkleUpdaterController())
        _launchAlert = State(initialValue: nil)
    }

    private func prepareStartupIfNeeded() async {
        guard case .preparing = startupState else { return }
        await prepareStartup()
    }

    private func prepareStartup() async {
        guard !isPreparingStartup else { return }
        isPreparingStartup = true
        defer { isPreparingStartup = false }
        let (updates, continuation) = AsyncStream<StoragePreparationProgress>.makeStream(bufferingPolicy: .bufferingNewest(1))
        async let progressUpdates: Void = observePreparationProgress(updates)
        let result = await Task.detached(priority: .userInitiated) {
            () -> Result<ModelContainer, PersistentStoreError> in
            defer { continuation.finish() }
            do {
                return .success(try ModelContainerFactory.makeModelContainer(
                    isStoredInMemoryOnly: OpenASOExecutionMode.isRunningTests,
                    progress: { continuation.yield($0) }
                ))
            } catch let error as PersistentStoreError {
                return .failure(error)
            } catch {
                return .failure(.unexpected(diagnosticDescription: String(reflecting: error)))
            }
        }.value
        await progressUpdates
        switch result {
        case .success(let container):
            let services = AppServices.appLaunch(modelContainer: container)
            services.keywordWorkspaces.start()
            startupState = .ready(modelContainer: container, services: services)
        case .failure(let error):
            startupState = .storeUnavailable(error)
        }
    }

    /// The window keeps the message while the database is opened again. An attempt that takes
    /// longer does real work, such as an upgrade, and shows its progress.
    private func retryStartup() async {
        let showsProgress = Task {
            try await Task.sleep(for: .seconds(2))
            if case .storeUnavailable = startupState { startupState = .preparing }
        }
        await prepareStartup()
        showsProgress.cancel()
    }

    private func observePreparationProgress(_ updates: AsyncStream<StoragePreparationProgress>) async {
        for await progress in updates { preparationProgress = progress }
    }

    private static func makeStartupState() -> OpenASOStartupState {
        do {
            let modelContainer = try ModelContainerFactory.makeModelContainer(isStoredInMemoryOnly: false)
            let services = AppServices.appLaunch(modelContainer: modelContainer)
            return .ready(modelContainer: modelContainer, services: services)
        } catch let error as PersistentStoreError {
            return .storeUnavailable(error)
        } catch {
            return .storeUnavailable(.unexpected(
                diagnosticDescription: String(reflecting: error)
            ))
        }
    }

    private static func runBackgroundRefreshAndExit() -> Never {
        Task { @MainActor in
            Foundation.exit(await BackgroundRefreshRuntime.runOnce())
        }
        RunLoop.main.run()
        fatalError("The background refresh run loop stopped unexpectedly.")
    }

    private static func runMCPStdioAndExit(
        serverProvider: OpenASOMCPServerProvider
    ) -> Never {
        Task.detached {
            let exitCode: Int32
            do {
                try await OpenASOMCPRuntime.runStdio(serverProvider: serverProvider)
                exitCode = 0
            } catch {
                let description = (error as? PersistentStoreError)?.diagnosticReport
                    ?? String(reflecting: error)
                FileHandle.standardError.write(Data("OpenASO MCP server failed: \(description)\n".utf8))
                exitCode = 1
            }
            Foundation.exit(exitCode)
        }
        dispatchMain()
    }

    private static func exitMCPStdio(with diagnostic: String) -> Never {
        FileHandle.standardError.write(Data("OpenASO MCP server failed: \(diagnostic)\n".utf8))
        Foundation.exit(1)
    }

    var body: some Scene {
        // Without an ID, SwiftUI saves the size of the window and the sidebar under a name that is different
        // at every start, so both were forgotten.
        WindowGroup("OpenASO", id: "main") {
            switch startupState {
            case .preparing:
                StoragePreparationView(progress: preparationProgress)
                    .frame(idealWidth: 1440, idealHeight: 900)
                    .task { await prepareStartupIfNeeded() }
            case .ready(let modelContainer, let services):
                RootView()
                    .environment(services)
                    .modelContainer(modelContainer)
                    .frame(idealWidth: 1440, idealHeight: 900)
                    .task {
                        guard !OpenASOExecutionMode.isRunningTests else { return }
                        await services.backgroundRefreshAgentController.reconcile(
                            isEnabled: services.settingsStore.isAutomaticRefreshEnabled
                        )
                        services.analyticsService.captureLaunch()
                        launchAlert = await Self.seedStorefrontCatalogIfNeeded(using: services)
                        if let modelStore = services.backgroundModelStore {
                            await PublicReviewCopyCleanup(modelStore: modelStore).runOnce()
                        }
                    }
                    .alert(item: $launchAlert) { alert in
                        Alert(
                            title: Text(alert.title),
                            message: Text(alert.message),
                            dismissButton: .default(Text("OK"))
                        )
                    }
            case .storeUnavailable(let error):
                PersistentStoreRecoveryView(error: error, retry: retryStartup)
                    .frame(idealWidth: 680, idealHeight: 480)
            }
        }
        .defaultWindowPlacement { content, context in
            let idealSize = content.sizeThatFits(.unspecified)
            let visibleRect = context.defaultDisplay.visibleRect
            let fittedSize = CGSize(
                width: min(idealSize.width, visibleRect.width),
                height: min(idealSize.height, visibleRect.height)
            )
            return WindowPlacement(size: fittedSize)
        }

        Settings {
            switch startupState {
            case .preparing:
                StoragePreparationView(progress: preparationProgress)
                    .frame(idealWidth: 680, idealHeight: 480)
                    .task { await prepareStartupIfNeeded() }
            case .ready(let modelContainer, let services):
                SettingsView()
                    .environment(services)
                    .modelContainer(modelContainer)
            case .storeUnavailable(let error):
                PersistentStoreRecoveryView(error: error, retry: retryStartup)
                    .frame(idealWidth: 680, idealHeight: 480)
            }
        }
        .defaultWindowPlacement { content, context in
            let idealSize = content.sizeThatFits(.unspecified)
            let visibleRect = context.defaultDisplay.visibleRect
            let fittedSize = CGSize(
                width: min(idealSize.width, visibleRect.width),
                height: min(idealSize.height, visibleRect.height)
            )
            return WindowPlacement(size: fittedSize)
        }
        .commands {
            AppCommands()
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…", action: updaterController.checkForUpdates)
                    .keyboardShortcut("u", modifiers: [.command, .option])
            }
        }
    }

    private static func seedStorefrontCatalogIfNeeded(using services: AppServices) async -> AppLaunchAlertContext? {
        do {
            guard let backgroundModelStore = services.backgroundModelStore else {
                throw OpenASOError.providerUnavailable("The background model store is unavailable.")
            }

            try await services.storefrontCatalog.seedIfNeeded(using: backgroundModelStore)
            return nil
        } catch {
            OpenASOLog.appDetail.error("Country list not saved: \(error.localizedDescription, privacy: .public)")
            return AppLaunchAlertContext(
                title: "The list of countries couldn't be saved",
                message: "Quit OpenASO and open it again. Your data is safe."
            )
        }
    }
}

private enum OpenASOStartupState {
    case preparing
    case ready(modelContainer: ModelContainer, services: AppServices)
    case storeUnavailable(PersistentStoreError)
}

private struct AppLaunchAlertContext: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

private struct StoragePreparationView: View {
    let progress: StoragePreparationProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch progress {
            case .archiving(let completed, let total):
                ProgressView("Compressing your ratings…", value: Double(completed), total: Double(max(total, 1)))
                Text("\(completed.formatted()) of \(total.formatted()) ratings")
                    .captionText()
            case .packing(let share):
                ProgressView("Compressing your data…", value: share)
                Text("This happens once and can take a few minutes. Everything you collected stays.")
                    .captionText()
            case .compacting:
                ProgressView("Freeing up disk space…")
            case .waitingForClients:
                ProgressView("Waiting for another copy of OpenASO to update your data…")
            case .opening, .ready:
                DelayedProgressView(title: "Opening your workspace…")
            }
        }
        .padding(32)
        .frame(maxWidth: 440)
    }
}
