import Foundation

/// An AI assistant that can use OpenASO.
enum MCPClient: String, CaseIterable, Identifiable {
    case codex
    case claudeCode
    case claudeDesktop
    case vsCode
    case antigravity

    var id: Self { self }

    var name: String {
        switch self {
        case .codex: "Codex"
        case .claudeCode: "Claude Code"
        case .claudeDesktop: "Claude Desktop"
        case .vsCode: "VS Code"
        case .antigravity: "Antigravity"
        }
    }

    /// The command that is missing on Macs with only the app of this assistant.
    /// The settings file is the way for them.
    var optionalCommand: String? {
        switch self {
        case .codex: "codex"
        case .antigravity: "agy"
        case .claudeCode, .claudeDesktop, .vsCode: nil
        }
    }

    var settingsFile: MCPSettingsFile? {
        switch self {
        case .codex: MCPSettingsFile(path: ".codex/config.toml", format: .toml)
        case .claudeDesktop: MCPSettingsFile(path: "Library/Application Support/Claude/claude_desktop_config.json", format: .json)
        case .antigravity: MCPSettingsFile(path: ".gemini/config/mcp_config.json", format: .json)
        case .claudeCode, .vsCode: nil
        }
    }
}

/// How to connect an assistant, in three steps.
///
/// The assistant starts OpenASO itself when it needs it. All it has to know is the path of the app.
struct MCPClientSetup {
    struct Step: Equatable {
        enum Action {
            case openTerminal, openFile, createFile
        }

        let title: String
        /// Where the settings file is, for people.
        var path: String?
        /// What the "Copy" button copies.
        var text: String?
        var note: String?
        var action: Action?
        var isDone = false
    }

    let client: MCPClient
    let executablePath: String

    /// - Parameter executablePath: The program inside the app, or `nil` if the app can't stay where it is.
    /// - Returns: `nil` if the assistant couldn't start the app from there.
    init?(client: MCPClient, executablePath: String?) {
        guard let executablePath else { return nil }
        if client == .vsCode, MCPQuoting.vsCode(executablePath) == nil { return nil }
        self.client = client
        self.executablePath = executablePath
    }

    /// - Parameters:
    ///   - inFile: Takes the way through the settings file even if there is a command.
    ///   - content: What is in the settings file already, `nil` until someone has looked.
    func steps(inFile: Bool = false, content: MCPSettingsFile.Content? = nil) -> [Step] {
        if inFile { return fileSteps(content: content) }

        let program = "\(MCPQuoting.shell(executablePath)) \(Self.argument)"
        switch client {
        case .codex:
            return [
                Self.terminalStep("codex mcp add openaso -- \(program)"),
                Step(title: "Restart Codex", note: "The ChatGPT app, the command line tool and the editor extension share this setting."),
                Self.askStep,
            ]
        case .claudeCode:
            return [
                Self.terminalStep(
                    "claude mcp add --scope user openaso -- \(program)",
                    note: """
                    If it says that openaso already exists, run “claude mcp remove openaso” first. \
                    If it can't find claude, choose Claude Desktop above. That works for Claude Code in the Claude app, too.
                    """
                ),
                Step(title: "Start a new Claude Code session", note: "Sessions that are already open can't use OpenASO yet."),
                Self.askStep,
            ]
        case .claudeDesktop:
            return fileSteps(content: content)
        case .vsCode:
            return [
                Step(title: "In VS Code, press Shift-Command-P and choose “MCP: Add Server”, then “Command (stdio)”"),
                Step(
                    title: "Copy this, paste it there and press Return",
                    text: "\(MCPQuoting.vsCode(executablePath) ?? executablePath) \(Self.argument)",
                    note: "Then enter openaso as the server ID. If VS Code asks where to add it, choose Global, then Copilot Global."
                ),
                Step(title: "Start a new chat and ask: \(Self.question)", note: Self.lastNote),
            ]
        case .antigravity:
            return [
                Self.terminalStep("agy mcp add openaso -- \(program)"),
                Step(title: "Restart Antigravity", note: "The app, the IDE and the command line tool share this setting."),
                Self.askStep,
            ]
        }
    }

    private func fileSteps(content: MCPSettingsFile.Content?) -> [Step] {
        guard let file = client.settingsFile else { return [] }
        // Claude writes to this file, too. Versions before 6.28899 (November 2026) remove a server that was added while they ran.
        let quitsFirst = client == .claudeDesktop

        var notes: [String] = []
        if content == .missing { notes.append("This file isn't there yet.") }
        if content == .unreadable { notes.append("OpenASO can't read this file. A comma or a bracket may be missing in it.") }
        if content == .blocked { notes.append("macOS doesn't let OpenASO look into this file. You can open and change it yourself.") }
        if quitsFirst { notes.append("Choose Claude > Quit Claude. If you only close the window, Claude can undo your change.") }

        let restart = switch client {
        case .claudeDesktop: "Open Claude again"
        // Codex is also a part of the ChatGPT app. People without the command use it there.
        case .codex: "Restart Codex or the ChatGPT app"
        default: "Restart \(client.name)"
        }
        return [
            Step(
                title: quitsFirst ? "Quit Claude, then open its settings file" : "Open the \(client.name) settings file",
                path: "~/" + file.path,
                note: notes.isEmpty ? nil : notes.joined(separator: "\n"),
                action: content == .missing ? .createFile : .openFile
            ),
            file.format == .toml ? tomlStep(content: content) : jsonStep(content: content),
            Step(title: "\(restart) and ask: \(Self.question)", note: Self.lastNote),
        ]
    }

    private func tomlStep(content: MCPSettingsFile.Content?) -> Step {
        let openASO = """
        [mcp_servers.openaso]
        command = \(MCPQuoting.json(executablePath))
        args = ["\(Self.argument)"]
        """
        return switch content {
        case .openASO(isUpToDate: true):
            Self.doneStep
        case .openASO(isUpToDate: false):
            Step(title: "Copy this, replace the [mcp_servers.openaso] part of the file with it and save", text: openASO)
        case .blocked:
            Step(
                title: "Copy this, paste it at the end of the file and save",
                text: openASO,
                note: "If the file already has an [mcp_servers.openaso] part, replace that part instead."
            )
        default:
            Step(title: "Copy this, paste it at the end of the file and save", text: openASO)
        }
    }

    private func jsonStep(content: MCPSettingsFile.Content?) -> Step {
        let openASO = """
        "openaso": {
          "command": \(MCPQuoting.json(executablePath)),
          "args": ["\(Self.argument)"]
        }
        """
        let servers = "\"mcpServers\": {\n\(openASO.indented)\n}"
        let wholeFile = "{\n\(servers.indented)\n}"

        return switch content {
        case .missing, .empty:
            Step(title: "Copy this, replace everything in the file with it and save", text: wholeFile)
        case .otherSettings:
            Step(
                title: "Copy this, paste it right after the first { in the file and save",
                text: servers + ",",
                note: "Leave the rest of the file as it is."
            )
        case .otherServers(let count):
            Step(
                title: #"Copy this, paste it right after "mcpServers": { in the file and save"#,
                text: count == 0 ? openASO : openASO + ",",
                note: "Leave the rest of the file as it is."
            )
        case .openASO(isUpToDate: false):
            Step(
                title: "Copy this, replace the “openaso” part of the file with it and save",
                text: openASO,
                note: "If there is a comma after the old part, keep it."
            )
        case .openASO(isUpToDate: true):
            Self.doneStep
        case .unreadable, .blocked, nil:
            Step(
                title: "Copy this, add it to the file and save",
                text: wholeFile,
                note: """
                If the file has other settings, keep them. If it already has an “mcpServers” part, add only the “openaso” part to it.
                """
            )
        }
    }

    private static let argument = OpenASOExecutionMode.mcpStdioArgument
    private static let question = "“List my tracked OpenASO apps.”"
    private static let lastNote =
        "Allow OpenASO if it asks. If it names your apps, you are done. You don't have to start anything in OpenASO."
    private static let askStep = Step(title: "Ask: \(question)", note: lastNote)
    private static let doneStep = Step(title: "OpenASO is in the file", isDone: true)

    private static func terminalStep(_ command: String, note: String? = nil) -> Step {
        Step(
            title: "Copy this, paste it into a new Terminal window and press Return",
            text: command,
            note: note,
            action: .openTerminal
        )
    }
}

private extension String {
    var indented: String {
        split(separator: "\n").map { "  " + $0 }.joined(separator: "\n")
    }
}
