import AppKit
import SwiftUI

/// The numbered steps for one assistant, with the buttons that open Terminal or the settings file.
struct MCPSetupStepsView: View {
    let setup: MCPClientSetup
    let home: URL

    @State private var inFile = false
    @State private var fileContent: MCPSettingsFile.Content?
    @State private var createError: ErrorText?

    /// The settings file, if the steps shown go through it.
    private var file: MCPSettingsFile? {
        inFile || setup.client.optionalCommand == nil ? setup.client.settingsFile : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if file != nil, fileContent == nil {
                DelayedProgressView()
                    .frame(maxWidth: .infinity)
            } else {
                steps
            }
        }
        .task(id: inFile) { await lookAtFile() }
        // People come back from their editor to see what is next.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await lookAtFile() }
        }
    }

    private var steps: some View {
        ForEach(Array(setup.steps(inFile: inFile, content: fileContent).enumerated()), id: \.offset) { index, step in
            MCPSetupStepView(number: index + 1, step: step, perform: perform) {
                if index == 0 {
                    otherWay
                }
            }
        }
    }

    @ViewBuilder
    private var otherWay: some View {
        if let command = setup.client.optionalCommand {
            HStack(spacing: 4) {
                Text(inFile ? "Do you have the \(command) command?" : "No \(command) command on this Mac?")
                    .captionText()
                Button(inFile ? "Use Terminal Instead" : "Use the Settings File Instead") { inFile.toggle() }
                    .buttonStyle(.link)
                    .font(.subheadline)
            }
        }
        if let createError, fileContent == .missing {
            MessageRow(error: createError)
        }
    }

    private func lookAtFile() async {
        fileContent = await file?.content(in: home, executablePath: setup.executablePath)
    }

    private func perform(_ action: MCPClientSetup.Step.Action) {
        switch action {
        case .openTerminal:
            // A folder makes Terminal open a new window. The one in front may be busy with an assistant.
            open(home, withAppID: "com.apple.Terminal")
        case .createFile:
            createFile()
        case .openFile:
            openFile()
        }
    }

    private func createFile() {
        do {
            try file?.create(in: home)
            createError = nil
            openFile()
        } catch {
            createError = ErrorText(
                "The file couldn't be created. Check that its folder isn't locked and try again.",
                details: error.localizedDescription
            )
        }
        Task { await lookAtFile() }
    }

    private func openFile() {
        guard let url = file?.url(in: home) else { return }
        if NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        } else {
            // On most Macs no app is in charge of files such as config.toml.
            open(url, withAppID: "com.apple.TextEdit")
        }
    }

    private func open(_ url: URL, withAppID appID: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appID) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

private struct MCPSetupStepView<Footnote: View>: View {
    let number: Int
    let step: MCPClientSetup.Step
    let perform: (MCPClientSetup.Step.Action) -> Void
    @ViewBuilder var footnote: Footnote

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            marker
                .frame(width: 14, alignment: .leading)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.title)
                            .accessibilityLabel("Step \(number)\(step.isDone ? ", done" : ""): \(step.title)")
                        if let path = step.path {
                            Text(path)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(.caption)
                                .textSelection(.enabled)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 0)

                    if let action = step.action {
                        Button(action.title) { perform(action) }
                    }
                }
                if let text = step.text {
                    MCPCopyBox(copyName: "Copy", text: text, isMain: true)
                        .padding(.vertical, 4)
                }
                if let note = step.note {
                    let caption = Text(note).captionText().fixedSize(horizontal: false, vertical: true)
                    if step.text == nil {
                        caption
                    } else {
                        // It can name a second command. Other notes have line breaks, and macOS 27 cuts
                        // the last line of a small text with line breaks if people can select it.
                        caption.textSelection(.enabled)
                    }
                }
                footnote
            }
        }
    }

    @ViewBuilder
    private var marker: some View {
        if step.isDone {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.positive)
        } else {
            Text(String(number))
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(.caption)
        }
    }
}

private extension MCPClientSetup.Step.Action {
    var title: String {
        switch self {
        case .openTerminal: "Open Terminal"
        case .openFile: "Open File"
        case .createFile: "Create File"
        }
    }
}
