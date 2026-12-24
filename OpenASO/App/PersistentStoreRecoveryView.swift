import AppKit
import SwiftUI

/// Fills the window when the database does not open: what happened and what a person can do about it.
struct PersistentStoreRecoveryView: View {
    let error: PersistentStoreError
    var findUsers: @Sendable (URL) async -> [StoreUser]? = StoreUser.all(of:)
    /// Opens the database again.
    let retry: () async -> Void

    @Environment(\.openURL) private var openURL
    @State private var users: [StoreUser]?
    @State private var attempt = Attempt.none

    private enum Attempt {
        case none
        case running
        case failed
    }

    private var problem: PersistentStoreProblem { error.problem }

    private var message: String {
        problem == .inUse ? StoreInUseMessage(users: users).text : problem.advice
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: problem.systemImage)
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(problem.title)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            if problem.isAboutTheFile {
                StoreFileRow(fileURL: error.fileURL, details: error.diagnosticReport)
            }
            VStack(spacing: 12) {
                HStack(spacing: 12) { buttons }
                status
            }
        }
        .frame(maxWidth: 460)
        .padding(32)
        // No smallest height here: it would replace the one of the texts, and the window could cut them off.
        .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        .task(id: problem) {
            attempt = .none
            if problem == .inUse { await openWhenUnused() }
        }
    }

    @ViewBuilder private var buttons: some View {
        switch problem {
        case .inUse:
            quitButton
            tryAgainButton.keyboardShortcut(.defaultAction)
        case .newerVersion:
            quitButton
            Button("Download…") { openURL(Self.downloadURL) }
                .keyboardShortcut(.defaultAction)
        case .diskFull, .noPermission:
            quitButton
            tryAgainButton.keyboardShortcut(.defaultAction)
        case .damaged:
            tryAgainButton
            helpButton.keyboardShortcut(.defaultAction)
        case .other:
            helpButton
            tryAgainButton.keyboardShortcut(.defaultAction)
        }
    }

    private var quitButton: some View {
        Button("Quit OpenASO") { NSApplication.shared.terminate(nil) }
    }

    private var helpButton: some View {
        Button("Get Help") { openURL(Self.helpURL) }
            .help("Opens the list of known problems on GitHub, where you can also report a new one")
    }

    private var tryAgainButton: some View {
        Button("Try Again") { Task { await tryAgain() } }
            .disabled(attempt == .running)
    }

    /// Always one line high, so that nothing moves while the database is opened again.
    private var status: some View {
        HStack(spacing: 6) {
            switch attempt {
            case .running:
                ProgressView().controlSize(.mini)
                Text("Trying again…")
            case .failed where problem == .inUse:
                Text("Still in use. OpenASO opens by itself as soon as it can.")
            case .failed:
                Text("Tried again, but nothing has changed.")
            case .none:
                Text(problem == .inUse ? "OpenASO opens by itself as soon as it can." : " ")
                    .accessibilityHidden(problem != .inUse)
            }
        }
        .captionText()
        .frame(height: 16)
    }

    private func tryAgain() async {
        attempt = .running
        // A failed attempt is often over at once. Without a pause nobody sees that it took place.
        async let pause: Void? = try? Task.sleep(for: .seconds(1))
        await retry()
        await pause
        guard attempt == .running else { return }
        attempt = .failed
        AccessibilityNotification.Announcement("\(problem.title). \(message)").post()
    }

    /// Goes on by itself when the other programs have been closed.
    private func openWhenUnused() async {
        guard let storeURL = error.storeURL else { return }
        while !Task.isCancelled {
            let users = await findUsers(storeURL)
            if Task.isCancelled { return }
            self.users = users
            if users?.isEmpty != false, attempt != .running { await retry() }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private static let downloadURL = URL(string: "https://openaso.thirdtechapps.com/download")!
    private static let helpURL = URL(string: "https://github.com/hubab1/OpenASO/issues")!
}

/// Where the data is, and what somebody who helps needs to know.
private struct StoreFileRow: View {
    let fileURL: URL?
    let details: String

    @State private var isCopied = false

    var body: some View {
        VStack(spacing: 10) {
            if let fileURL {
                let path = (fileURL.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
                Text(path)
                    .font(.callout.monospaced())
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Place of your data")
                    .accessibilityValue(path)
            }
            HStack(spacing: 12) {
                if let fileURL {
                    Button("Show in Finder") { show(fileURL) }
                }
                Button(isCopied ? "Copied" : "Copy Details") { copyDetails() }
                    .help("Copies the technical reason, for a request for help")
            }
        }
        // A single button needs no box around it.
        .padding(fileURL == nil ? 0 : 12)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(fileURL == nil ? 0 : 0.5), in: .rect(cornerRadius: 8))
        .task(id: isCopied) {
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }

    /// Selects the file. If it doesn't exist yet, the folder that does.
    private func show(_ fileURL: URL) {
        var url = fileURL
        while !FileManager.default.fileExists(atPath: url.path), url.path != "/" {
            url.deleteLastPathComponent()
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func copyDetails() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details, forType: .string)
        isCopied = true
        AccessibilityNotification.Announcement("Copied").post()
    }
}

private extension PersistentStoreProblem {
    var systemImage: String {
        switch self {
        case .inUse: "macwindow.on.rectangle"
        case .newerVersion: "arrow.down.app"
        case .diskFull: "internaldrive"
        case .noPermission: "lock"
        case .damaged, .other: "externaldrive.badge.exclamationmark"
        }
    }

    /// The place of the file only helps when a person has to do something with it.
    var isAboutTheFile: Bool {
        switch self {
        case .noPermission, .damaged, .other: true
        case .inUse, .newerVersion, .diskFull: false
        }
    }
}

#Preview("In Use") {
    PersistentStoreRecoveryView(
        error: .inUse(storeURL: URL(filePath: "/tmp/default.store")),
        findUsers: { _ in [.assistant("Claude"), .assistant("Cursor")] }, retry: {}
    )
}

#Preview("Damaged") {
    PersistentStoreRecoveryView(
        error: .openFailed(storeURL: URL(filePath: "/tmp/default.store"), problem: .damaged, diagnosticDescription: "SQLite error 11"),
        retry: {}
    )
}
