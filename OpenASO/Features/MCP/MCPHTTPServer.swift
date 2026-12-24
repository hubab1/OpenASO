import Foundation

/// The server for assistants that ask for a URL: its texts and its port.
enum MCPHTTPServer {
    static func url(port: Int) -> String {
        "http://127.0.0.1:\(port)/mcp"
    }

    /// The port in a text field, or `nil` if it can't be used.
    static func port(in text: String) -> Int? {
        guard let port = Int(text.trimmingCharacters(in: .whitespaces)),
              (MCPServerPort.minimum...MCPServerPort.maximum).contains(port) else { return nil }
        return port
    }

    /// How an assistant gets to know the URL.
    static func setup(for client: MCPClient, url: String) -> (instruction: String, command: String?) {
        switch client {
        case .codex:
            (terminalInstruction, "codex mcp add openaso --url \(url)")
        case .claudeCode:
            (terminalInstruction, "claude mcp add --scope user --transport http openaso \(url)")
        case .claudeDesktop:
            ("Claude Desktop needs the setup above.", nil)
        case .vsCode:
            ("In VS Code, choose “MCP: Add Server”, then “HTTP”, and paste the URL.", nil)
        case .antigravity:
            (terminalInstruction, "agy mcp add openaso \(url)")
        }
    }

    private static let terminalInstruction = "Paste the URL where your assistant asks for it, or run this in Terminal:"
}

extension OpenASOMCPServerController.State {
    /// A few words for the sheet and the sidebar.
    var title: String {
        switch self {
        case .stopped: "Off"
        case .starting: "Starting…"
        case .running(let url): url.port.map { "Running on port \($0)" } ?? "Running"
        case .stopping: "Stopping…"
        case .failed: "Couldn't start"
        }
    }

    /// Why the server isn't there. The controller only has a technical text, and it is nearly always about the port.
    var failure: ErrorText? {
        guard case .failed(let details) = self else { return nil }
        return ErrorText("The HTTP server couldn't start. Another app may be using its port.", details: details)
    }
}
