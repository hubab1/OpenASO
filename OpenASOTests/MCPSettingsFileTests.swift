import Foundation
import Testing
@testable import OpenASO

struct MCPSettingsFileTests {
    private static let path = "/Applications/OpenASO.app/Contents/MacOS/OpenASO"

    @Test(arguments: [
        ("", .empty),
        (" \n", .empty),
        ("{}", .empty),
        (#"{ "preferences": {} }"#, .otherSettings),
        (#"{ "mcpServers": {} }"#, .otherServers(count: 0)),
        (#"{ "mcpServers": { "context7": { "command": "npx" } } }"#, .otherServers(count: 1)),
        (#"{ "mcpServers": { "openaso": { "command": "/Applications/OpenASO.app/Contents/MacOS/OpenASO", "args": ["--mcp-stdio"] } } }"#,
         .openASO(isUpToDate: true)),
        (#"{ "mcpServers": { "openaso": { "command": "/Applications/Old/OpenASO.app/Contents/MacOS/OpenASO", "args": ["--mcp-stdio"] } } }"#,
         .openASO(isUpToDate: false)),
        (#"{ "mcpServers": { "openaso": { "command": "/Applications/OpenASO.app/Contents/MacOS/OpenASO" } } }"#,
         .openASO(isUpToDate: false)),
        (#"{ "mcpServers": { "openaso": { "type": "http", "url": "http://127.0.0.1:51626/mcp" } } }"#, .openASO(isUpToDate: false)),
        (#"{ "mcpServers": [] }"#, .unreadable),
        (#"{ "mcpServers": { "context7": {} "#, .unreadable),
        ("[]", .unreadable),
    ] as [(String, MCPSettingsFile.Content)])
    func readsWhatIsInAJSONFile(text: String, content: MCPSettingsFile.Content) async throws {
        #expect(try await read(text, as: .json) == content)
    }

    @Test(arguments: [
        ("", .empty),
        ("model = \"gpt-6\"\n", .otherSettings),
        ("[mcp_servers.context7]\ncommand = \"npx\"\n", .otherSettings),
        ("[mcp_servers.openaso]\nenabled = true\ncommand = \"/Applications/OpenASO.app/Contents/MacOS/OpenASO\"\nargs = [\"--mcp-stdio\"]\n",
         .openASO(isUpToDate: true)),
        ("[mcp_servers.openaso]\nenabled = false\ncommand = \"/Applications/OpenASO.app/Contents/MacOS/OpenASO\"\nargs = [\"--mcp-stdio\"]\n",
         .openASO(isUpToDate: false)),
        ("[mcp_servers.openaso]\nurl = \"http://127.0.0.1:51626/mcp\"\n\n[mcp_servers.other]\ncommand = \"\(path)\"\nargs = [\"--mcp-stdio\"]\n",
         .openASO(isUpToDate: false)),
    ] as [(String, MCPSettingsFile.Content)])
    func readsWhatIsInATOMLFile(text: String, content: MCPSettingsFile.Content) async throws {
        #expect(try await read(text, as: .toml) == content)
    }

    @Test
    func theTextFromTheStepsIsRecognizedInTheFile() async throws {
        for client in MCPClient.allCases {
            guard let file = client.settingsFile else { continue }
            let setup = try #require(MCPClientSetup(client: client, executablePath: Self.path))
            let text = try #require(setup.steps(inFile: true, content: .empty)[1].text)
            #expect(try await read(text, as: file.format) == .openASO(isUpToDate: true))
        }
    }

    @Test
    func aFileThatMayNotBeReadIsNotDamaged() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = MCPSettingsFile(path: "assistant/settings", format: .json)
        try file.create(in: home)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.url(in: home).path)
        #expect(await file.content(in: home, executablePath: Self.path) == .blocked)
    }

    @Test(arguments: [MCPSettingsFile.Format.json, .toml])
    func createsAnEmptyFileButNeverReplacesOne(format: MCPSettingsFile.Format) async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = MCPSettingsFile(path: "assistant/settings", format: format)
        #expect(await file.content(in: home, executablePath: Self.path) == .missing)

        try file.create(in: home)
        #expect(await file.content(in: home, executablePath: Self.path) == .empty)

        try Data("kept".utf8).write(to: file.url(in: home))
        #expect(throws: CocoaError.self) { try file.create(in: home) }
        #expect(try String(contentsOf: file.url(in: home), encoding: .utf8) == "kept")
    }

    private func read(_ text: String, as format: MCPSettingsFile.Format) async throws -> MCPSettingsFile.Content {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let file = MCPSettingsFile(path: "settings", format: format)
        try Data(text.utf8).write(to: file.url(in: home))
        return await file.content(in: home, executablePath: Self.path)
    }
}
