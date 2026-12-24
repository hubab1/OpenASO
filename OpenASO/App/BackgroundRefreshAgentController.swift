import Foundation
import Observation
import ServiceManagement

enum BackgroundRefreshAgentStatus: String, Hashable, Sendable {
    case enabled
    case requiresApproval
    case notRegistered
    case notFound
}

@MainActor
struct BackgroundRefreshAgentServiceClient {
    let status: () async -> BackgroundRefreshAgentStatus
    let register: () async throws -> Void
    let unregister: () async throws -> Void
    let openSystemSettings: () -> Void

    /// macOS can take seconds to answer right after login, so nothing here waits on the main thread.
    static func live(plistName: String) -> Self {
        Self(
            status: {
                await Task.detached {
                    switch SMAppService.agent(plistName: plistName).status {
                    case .enabled:
                        BackgroundRefreshAgentStatus.enabled
                    case .requiresApproval:
                        .requiresApproval
                    case .notFound:
                        .notFound
                    case .notRegistered:
                        .notRegistered
                    @unknown default:
                        .notFound
                    }
                }.value
            },
            register: {
                try await Task.detached {
                    try SMAppService.agent(plistName: plistName).register()
                }.value
            },
            unregister: {
                try await Task.detached {
                    try await SMAppService.agent(plistName: plistName).unregister()
                }.value
            },
            openSystemSettings: {
                SMAppService.openSystemSettingsLoginItems()
            }
        )
    }
}

struct InAppDailyRefreshConfiguration: Hashable, Sendable {
    let schedule: DailyRefreshScheduleConfiguration
    let agentStatus: BackgroundRefreshAgentStatus?
}

@MainActor
@Observable
final class BackgroundRefreshAgentController {
    private enum DefaultsKey {
        static let registeredVersion = "dailyRefresh.agentRegisteredVersion"
    }

    private let client: BackgroundRefreshAgentServiceClient
    private let defaults: UserDefaults
    private let registrationVersion: String

    /// Nil until macOS has answered for the first time.
    private(set) var status: BackgroundRefreshAgentStatus?
    private(set) var isReconciling = false
    private(set) var lastError: ErrorText?
    private var wantsAgent = false

    /// Also true while the status is unknown. Otherwise OpenASO would start a refresh of its own that the
    /// background item is about to do.
    var isEnabled: Bool {
        status == .enabled || status == nil
    }

    convenience init(
        defaults: UserDefaults = .openASOShared,
        bundle: Bundle = .main
    ) {
        let bundleIdentifier = bundle.bundleIdentifier ?? "com.thirdtech.openaso"
        let plistName = "\(bundleIdentifier).refresh-agent.plist"
        let shortVersion = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String ?? "0"
        let buildVersion = bundle.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String ?? "0"
        self.init(
            client: .live(plistName: plistName),
            defaults: defaults,
            registrationVersion: "\(shortVersion)-\(buildVersion)"
        )
    }

    init(
        client: BackgroundRefreshAgentServiceClient,
        defaults: UserDefaults,
        registrationVersion: String
    ) {
        self.client = client
        self.defaults = defaults
        self.registrationVersion = registrationVersion
    }

    func refreshStatus() async {
        status = await client.status()
    }

    func reconcile(isEnabled: Bool) async {
        wantsAgent = isEnabled
        guard !isReconciling else { return }
        isReconciling = true
        defer { isReconciling = false }

        // The switch may be turned again while macOS still works on the last change. The last wish counts.
        var isApplied: Bool?
        while isApplied != wantsAgent {
            isApplied = wantsAgent
            await apply(isEnabled: wantsAgent)
        }
    }

    /// Publishes only the final status. A half-finished change would start a refresh inside OpenASO.
    private func apply(isEnabled: Bool) async {
        lastError = nil
        do {
            if isEnabled {
                try await registerIfNeeded()
            } else {
                try await unregister()
            }
        } catch {
            lastError = ErrorText(
                "macOS didn't accept the background item of OpenASO.",
                details: error.localizedDescription
            )
        }
        await refreshStatus()
    }

    private func registerIfNeeded() async throws {
        var current = await client.status()
        if current == .enabled {
            guard defaults.string(forKey: DefaultsKey.registeredVersion) != registrationVersion else { return }
            try await client.unregister()
            current = await client.status()
        }
        if current == .notRegistered || current == .notFound {
            try await client.register()
            defaults.set(registrationVersion, forKey: DefaultsKey.registeredVersion)
        }
    }

    private func unregister() async throws {
        let current = await client.status()
        if current == .enabled || current == .requiresApproval {
            try await client.unregister()
        }
        defaults.removeObject(forKey: DefaultsKey.registeredVersion)
    }

    func openSystemSettings() {
        client.openSystemSettings()
    }
}
