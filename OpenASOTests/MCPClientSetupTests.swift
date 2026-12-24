import Foundation
import Testing
@testable import OpenASO

struct MCPClientSetupTests {
    private static let path = "/Applications/OpenASO.app/Contents/MacOS/OpenASO"
    private static let oddPath = #"/Applications/Sam's "best" $HOME \ apps/OpenASO 2.app/Contents/MacOS/OpenASO"#

    @Test
    func terminalCommandsAddOpenASOForAllProjects() throws {
        #expect(try copiedText(.codex) == "codex mcp add openaso -- \(Self.path) --mcp-stdio")
        #expect(try copiedText(.claudeCode) == "claude mcp add --scope user openaso -- \(Self.path) --mcp-stdio")
        #expect(try copiedText(.antigravity) == "agy mcp add openaso -- \(Self.path) --mcp-stdio")
    }

    @Test
    func visualStudioCodeAsksForTheBareCommand() throws {
        #expect(try copiedText(.vsCode) == "\(Self.path) --mcp-stdio")
    }

    @Test(arguments: [MCPClient.claudeDesktop, .antigravity])
    func jsonFilesGetAServerWithACommand(client: MCPClient) throws {
        #expect(try copiedText(client, inFile: true, content: .empty) == """
        {
          "mcpServers": {
            "openaso": {
              "command": "/Applications/OpenASO.app/Contents/MacOS/OpenASO",
              "args": ["--mcp-stdio"]
            }
          }
        }
        """)
    }

    @Test
    func codexFileGetsATable() throws {
        #expect(try copiedText(.codex, inFile: true, content: .otherSettings) == """
        [mcp_servers.openaso]
        command = "/Applications/OpenASO.app/Contents/MacOS/OpenASO"
        args = ["--mcp-stdio"]
        """)
    }

    @Test
    func claudeDesktopAlwaysGoesThroughItsFile() throws {
        let setup = try #require(MCPClientSetup(client: .claudeDesktop, executablePath: Self.path))
        #expect(setup.steps() == setup.steps(inFile: true))
        #expect(setup.steps()[0].path == "~/Library/Application Support/Claude/claude_desktop_config.json")
    }

    @Test(arguments: [MCPSettingsFile.Content.missing, .otherSettings, .unreadable, .blocked])
    func claudeDesktopHasToQuitBeforeItsFileChanges(content: MCPSettingsFile.Content) throws {
        let steps = try #require(MCPClientSetup(client: .claudeDesktop, executablePath: Self.path)).steps(content: content)
        #expect(steps[0].title.hasPrefix("Quit Claude"))
        #expect(steps[0].note?.contains("Claude > Quit Claude") == true)
        #expect(steps[2].title.hasPrefix("Open Claude again"))
    }

    @Test
    func theCodexFileIsAlsoForPeopleWhoOnlyHaveTheChatGPTApp() throws {
        let setup = try #require(MCPClientSetup(client: .codex, executablePath: Self.path))
        #expect(setup.steps(inFile: true)[2].title.hasPrefix("Restart Codex or the ChatGPT app"))
    }

    @Test(arguments: MCPClient.allCases)
    func everyAssistantHasThreeStepsAndEndsWithTheQuestion(client: MCPClient) throws {
        let setup = try #require(MCPClientSetup(client: client, executablePath: Self.path))
        for steps in client.settingsFile == nil ? [setup.steps()] : [setup.steps(), setup.steps(inFile: true)] {
            #expect(steps.count == 3)
            #expect(steps.count { $0.text != nil } == 1)
            #expect(steps[2].title.contains("“List my tracked OpenASO apps.”"))
        }
    }

    @Test
    func onlyAssistantsWithTwoWaysNameACommandThatMayBeMissing() {
        let withBoth = MCPClient.allCases.filter { $0.optionalCommand != nil }
        #expect(withBoth == [.codex, .antigravity])
        #expect(withBoth.allSatisfy { $0.settingsFile != nil })
    }

    @Test(arguments: [MCPClient.codex, .claudeCode, .antigravity], [path, oddPath])
    func theShellHandsOverThePathUnchanged(client: MCPClient, path: String) throws {
        let command = try copiedText(client, path: path)
        let words = try shellWords(command)
        #expect(Array(words.suffix(4)) == ["openaso", "--", path, "--mcp-stdio"])
    }

    @Test
    func settingsFilesKeepSpacesAndQuotationMarksInThePath() throws {
        let json = try copiedText(.claudeDesktop, path: Self.oddPath, inFile: true, content: .empty)
        #expect(try openASOEntry(in: json)?["command"] as? String == Self.oddPath)

        let toml = try copiedText(.codex, path: Self.oddPath, inFile: true, content: .empty)
        #expect(toml.contains(
            #"command = "/Applications/Sam's \"best\" $HOME \\ apps/OpenASO 2.app/Contents/MacOS/OpenASO""#
        ))
    }

    @Test
    func visualStudioCodeGetsAPathWithSpacesInQuotationMarks() throws {
        let path = "/Applications/App Store Tools/OpenASO.app/Contents/MacOS/OpenASO"
        let text = try copiedText(.vsCode, path: path)
        // The rule by which VS Code takes the line apart.
        let words = text.matches(of: /(?:[^\s"]+|"[^"]*")+/).map { String($0.output).replacing("\"", with: "") }
        #expect(words == [path, "--mcp-stdio"])
    }

    @Test
    func noStepsForAPathThatWouldNotWork() {
        #expect(MCPClient.allCases.allSatisfy { MCPClientSetup(client: $0, executablePath: nil) == nil })
        #expect(MCPClientSetup(client: .vsCode, executablePath: Self.oddPath) == nil)
    }

    @Test
    func theAppHasToLeaveDiskImagesAndTheFolderForNewDownloads() {
        #expect(!MCPAppLocation.isTemporary(Self.path, isOnReadOnlyVolume: false))
        #expect(MCPAppLocation.isTemporary("/Volumes/OpenASO/OpenASO.app/Contents/MacOS/OpenASO", isOnReadOnlyVolume: true))
        #expect(MCPAppLocation.isTemporary(
            "/private/var/folders/x/T/AppTranslocation/1F2E/d/OpenASO.app/Contents/MacOS/OpenASO", isOnReadOnlyVolume: false
        ))
    }

    // MARK: - What is in the file already

    @Test
    func pastingAfterTheFirstBraceKeepsTheOtherSettings() throws {
        let preferences = "{\n  \"preferences\": { \"menuBarEnabled\": true }\n}"
        let added = try preferences.pasting(copiedText(.claudeDesktop, inFile: true, content: .otherSettings), after: "{")
        #expect(try openASOEntry(in: added)?["command"] as? String == Self.path)
        #expect(try settings(in: added)["preferences"] != nil)
    }

    @Test(arguments: [(#"{ "mcpServers": { "context7": { "command": "npx" } } }"#, 1), (#"{ "mcpServers": {} }"#, 0)])
    func pastingWhereTheStepSaysKeepsTheOtherServers(file: String, count: Int) throws {
        let setup = try #require(MCPClientSetup(client: .claudeDesktop, executablePath: Self.path))
        let step = setup.steps(content: .otherServers(count: count))[1]
        let place = #""mcpServers": {"#
        #expect(step.title.contains(place))

        let added = try file.pasting(#require(step.text), after: place)
        #expect(try openASOEntry(in: added)?["command"] as? String == Self.path)
        #expect((try settings(in: added)["mcpServers"] as? [String: Any])?.count == count + 1)
    }

    @Test(arguments: MCPClient.allCases.filter { $0.settingsFile != nil })
    func nothingToCopyOnceOpenASOIsInTheFile(client: MCPClient) throws {
        let setup = try #require(MCPClientSetup(client: client, executablePath: Self.path))
        let done = setup.steps(inFile: true, content: .openASO(isUpToDate: true))
        #expect(done[1].isDone)
        #expect(done.allSatisfy { $0.text == nil })

        let old = setup.steps(inFile: true, content: .openASO(isUpToDate: false))
        #expect(old[1].title.contains("replace the"))
        #expect(old[1].text != nil)
    }

    @Test(arguments: MCPClient.allCases.filter { $0.settingsFile != nil })
    func aBlockedFileIsNotCalledDamagedAndKeepsItsOtherParts(client: MCPClient) throws {
        let steps = try #require(MCPClientSetup(client: client, executablePath: Self.path)).steps(inFile: true, content: .blocked)
        #expect(steps[0].action == .openFile)
        #expect(steps[0].note?.contains("macOS doesn't let OpenASO look into this file") == true)
        #expect(steps[0].note?.contains("comma") == false)
        #expect(steps[1].note?.contains("already has") == true)
    }

    @Test
    func aMissingFileCanBeCreated() throws {
        let setup = try #require(MCPClientSetup(client: .antigravity, executablePath: Self.path))
        #expect(setup.steps(inFile: true, content: .missing)[0].action == .createFile)
        #expect(setup.steps(inFile: true, content: .empty)[0].action == .openFile)
    }

    // MARK: - Helpers

    private func copiedText(
        _ client: MCPClient, path: String = path, inFile: Bool = false, content: MCPSettingsFile.Content? = nil
    ) throws -> String {
        let setup = try #require(MCPClientSetup(client: client, executablePath: path))
        return try #require(setup.steps(inFile: inFile, content: content).compactMap(\.text).first)
    }

    private func settings(in json: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }

    private func openASOEntry(in json: String) throws -> [String: Any]? {
        (try settings(in: json)["mcpServers"] as? [String: Any])?["openaso"] as? [String: Any]
    }

    /// The words of a command as a real shell takes them apart.
    private func shellWords(_ command: String) throws -> [String] {
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/zsh")
        shell.arguments = ["-f", "-c", "print -rl -- \(command)"]
        let output = Pipe()
        shell.standardOutput = output
        try shell.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }
}

private extension String {
    func pasting(_ text: String, after place: String) throws -> String {
        let place = try #require(range(of: place))
        return replacingCharacters(in: place.upperBound..<place.upperBound, with: text)
    }
}
