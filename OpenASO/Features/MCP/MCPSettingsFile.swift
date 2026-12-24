import Foundation

/// The settings file of an assistant, for people who add OpenASO by hand.
struct MCPSettingsFile {
    enum Format {
        case json, toml
    }

    /// What is in the file already. It decides what to paste, and where.
    enum Content: Equatable {
        case missing
        /// Nothing, or only the outer braces.
        case empty
        case otherSettings
        /// A part for MCP servers, but without OpenASO.
        case otherServers(count: Int)
        /// `isUpToDate` is false for another path of the app, for a URL and for a server that is switched off.
        case openASO(isUpToDate: Bool)
        /// The file is damaged.
        case unreadable
        /// The file is there, but OpenASO may not look into it. macOS 27 can refuse that without asking anybody.
        case blocked
    }

    /// From the home folder, such as ".codex/config.toml".
    let path: String
    let format: Format

    func url(in home: URL) -> URL {
        home.appending(path: path)
    }

    /// Looks only for the parts that matter for adding OpenASO.
    @concurrent
    func content(in home: URL, executablePath: String) async -> Content {
        do {
            let data = try Data(contentsOf: url(in: home))
            return format == .toml
                ? Self.tomlContent(String(decoding: data, as: UTF8.self), executablePath: executablePath)
                : Self.jsonContent(data, executablePath: executablePath)
        } catch CocoaError.fileReadNoSuchFile {
            return .missing
        } catch {
            return .blocked
        }
    }

    /// Makes an empty file, and its folder if needed. Never touches a file that is there.
    func create(in home: URL) throws {
        let url = url(in: home)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((format == .json ? "{}\n" : "").utf8).write(to: url, options: .withoutOverwriting)
    }

    private static func jsonContent(_ data: Data, executablePath: String) -> Content {
        if data.allSatisfy({ Character(UnicodeScalar($0)).isWhitespace }) { return .empty }
        guard let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unreadable }
        if settings.isEmpty { return .empty }
        guard let part = settings["mcpServers"] else { return .otherSettings }
        guard let servers = part as? [String: Any] else { return .unreadable }
        guard let openASO = servers["openaso"] else { return .otherServers(count: servers.count) }
        let entry = openASO as? [String: Any]
        return .openASO(
            isUpToDate: entry?["command"] as? String == executablePath
                && entry?["args"] as? [String] == [OpenASOExecutionMode.mcpStdioArgument]
                && entry?["disabled"] as? Bool != true
        )
    }

    private static func tomlContent(_ text: String, executablePath: String) -> Content {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.isEmpty { return .empty }
        guard let start = lines.firstIndex(of: "[mcp_servers.openaso]") else { return .otherSettings }
        let entry = lines[(start + 1)...].prefix { !$0.hasPrefix("[") }
        return .openASO(
            isUpToDate: entry.contains("command = \(MCPQuoting.json(executablePath))")
                && entry.contains("args = [\"\(OpenASOExecutionMode.mcpStdioArgument)\"]")
                && !entry.contains("enabled = false")
        )
    }
}
