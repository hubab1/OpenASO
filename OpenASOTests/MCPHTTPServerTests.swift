import Foundation
import Testing
@testable import OpenASO

struct MCPHTTPServerTests {
    private static let url = "http://127.0.0.1:8765/mcp"

    @Test
    func commandsHandOverTheURL() {
        #expect(MCPHTTPServer.url(port: 8765) == Self.url)
        #expect(command(.codex) == "codex mcp add openaso --url \(Self.url)")
        #expect(command(.claudeCode) == "claude mcp add --scope user --transport http openaso \(Self.url)")
        #expect(command(.antigravity) == "agy mcp add openaso \(Self.url)")
    }

    @Test
    func claudeDesktopIsSentToTheSetupThatWorks() {
        let setup = MCPHTTPServer.setup(for: .claudeDesktop, url: Self.url)
        #expect(setup.command == nil)
        #expect(setup.instruction == "Claude Desktop needs the setup above.")
    }

    @Test(arguments: [
        ("8765", 8765), (" 1024 ", 1024), ("65535", 65535),
        ("", nil), ("1023", nil), ("65536", nil), ("51,626", nil), ("http", nil),
    ] as [(String, Int?)])
    func acceptsOnlyPortsThatTheServerCanUse(text: String, port: Int?) {
        #expect(MCPHTTPServer.port(in: text) == port)
    }

    @Test @MainActor
    func stateNamesThePortWithoutSeparatorsAndTheReasonOfAFailure() throws {
        let url = try #require(URL(string: "http://127.0.0.1:51626/mcp"))
        #expect(OpenASOMCPServerController.State.running(url).title == "Running on port 51626")
        #expect(OpenASOMCPServerController.State.running(url).failure == nil)
        #expect(OpenASOMCPServerController.State.stopped.title == "Off")

        let failure = OpenASOMCPServerController.State.failed("Address already in use").failure
        #expect(failure?.message.contains("Another app may be using its port") == true)
        #expect(failure?.details == "Address already in use")
    }

    private func command(_ client: MCPClient) -> String? {
        MCPHTTPServer.setup(for: client, url: Self.url).command
    }
}
