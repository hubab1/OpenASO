import Foundation
import Testing
@testable import OpenASO

struct StoreUserTests {
    private static let server = "/Applications/OpenASO.app/Contents/MacOS/OpenASO"

    /// The first process has the database open, each next one is the parent of the one before.
    private func user(_ chain: (path: String, arguments: [String])...) -> StoreUser? {
        let processes = chain.enumerated().map { index, item in
            RunningProcess(
                id: pid_t(100 + index), parentID: index + 1 == chain.count ? 1 : pid_t(101 + index),
                path: item.path, arguments: item.arguments
            )
        }
        return StoreUser(processID: 100) { id in processes.first { $0.id == id } }
    }

    @Test
    func namesTheAppAroundTheHelperThatStartedTheServer() {
        #expect(user(
            (Self.server, [Self.server, "--mcp-stdio"]),
            ("/Applications/Claude.app/Contents/Helpers/disclaimer", ["disclaimer"]),
            ("/Applications/Claude.app/Contents/MacOS/Claude", ["Claude"])
        ) == .assistant("Claude"))
        #expect(user(
            (Self.server, [Self.server, "--mcp-stdio"]),
            ("/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/Cursor Helper (Plugin)", []),
            ("/Applications/Cursor.app/Contents/MacOS/Cursor", [])
        ) == .assistant("Cursor"))
    }

    @Test
    func namesACommandLineToolAndTheAppItRunsIn() {
        #expect(user(
            (Self.server, [Self.server, "--mcp-stdio"]),
            ("/usr/local/claude/versions/2.1.0", ["claude", "--resume"]),
            ("/bin/zsh", ["-zsh"]),
            ("/usr/bin/login", []),
            ("/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", ["Terminal"])
        ) == .assistant("Claude Code in Terminal"))
        #expect(user(
            (Self.server, [Self.server, "--mcp-stdio"]),
            ("/opt/homebrew/bin/node", ["node", "/opt/homebrew/bin/codex"])
        ) == .assistant("Codex"))
    }

    @Test
    func aToolInsideTheAppOfTheSameNameIsNamedOnce() {
        #expect(user(
            (Self.server, [Self.server, "--mcp-stdio"]),
            ("/Library/Claude/claude-code/2.1.0/claude.app/Contents/MacOS/claude", ["claude"]),
            ("/Applications/Claude.app/Contents/MacOS/Claude", ["Claude"])
        ) == .assistant("Claude"))
    }

    @Test
    func tellsAServerFromACopyTheDailyRefreshAndOtherPrograms() {
        #expect(user((Self.server, [Self.server, "--mcp-stdio"])) == .assistant(nil))
        #expect(user((Self.server, [Self.server])) == .copyOfOpenASO)
        #expect(user((Self.server, [Self.server, "--daily-refresh-once"])) == .dailyRefresh)
        #expect(user(
            ("/Applications/DB Browser for SQLite.app/Contents/MacOS/DB Browser for SQLite", [])
        ) == .program("DB Browser for SQLite"))
        #expect(StoreUser(processID: 100) { _ in nil } == nil)
    }

    @Test
    func readsTheArgumentsButNotTheEnvironment() {
        var bytes: [UInt8] = [2, 0, 0, 0]
        bytes += Array("/bin/tool".utf8) + [0, 0, 0]
        bytes += Array("tool".utf8) + [0] + Array("--flag".utf8) + [0]
        bytes += Array("SECRET=1".utf8) + [0]
        #expect(RunningProcess.arguments(in: bytes) == ["tool", "--flag"])
        #expect(RunningProcess.arguments(in: [1, 0]).isEmpty)
    }

    @Test
    func findsARealProcessThatHasTheFileOpen() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("OpenASO-User-\(UUID())")
        try Data(repeating: 7, count: 256 * 1_024).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await StoreUser.all(of: url) == [])

        // Fills its pipe and then keeps the file open.
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        process.arguments = [url.path]
        process.standardOutput = output
        try process.run()
        _ = output.fileHandleForReading.readData(ofLength: 1)
        #expect(await StoreUser.all(of: url) == [.program("cat")])
        let running = try #require(RunningProcess(id: process.processIdentifier))
        #expect(running.parentID == ProcessInfo.processInfo.processIdentifier)
        #expect(running.arguments == ["/bin/cat", url.path])

        // `waitUntilExit` can wait for ever, because this may no longer be the thread that started the process.
        await withCheckedContinuation { continuation in
            process.terminationHandler = { _ in continuation.resume() }
            process.terminate()
        }
        #expect(await StoreUser.all(of: url) == [])
    }

    @Test(arguments: [
        ([], "Quit the AI assistants that use it, then try again.\nYour data is safe."),
        ([.assistant(nil)], "Quit the AI assistants that use it, then try again. If that doesn’t help, restart your Mac.\nYour data is safe."),
        ([.assistant("Claude")], "Claude uses OpenASO at the moment. Quit it, then try again.\nYour data is safe."),
        ([.assistant("Claude Code in Terminal"), .assistant("Cursor"), .assistant("Claude")],
         "Claude, Cursor and Claude Code in Terminal use OpenASO at the moment. Quit them, then try again.\nYour data is safe."),
        ([.assistant("Claude"), .assistant(nil)],
         "Claude and another AI assistant use OpenASO at the moment. Quit them, then try again.\nYour data is safe."),
        ([.copyOfOpenASO], "Another copy of OpenASO is open. Quit it, then try again.\nYour data is safe."),
        ([.copyOfOpenASO, .dailyRefresh, .assistant("Claude")],
         "Claude uses OpenASO at the moment. Another copy of OpenASO is open. Quit them, then try again.\nYour data is safe."),
        ([.program("DB Browser for SQLite")],
         "DB Browser for SQLite has the file with your data open. Quit it, then try again.\nYour data is safe."),
        ([.dailyRefresh], "The daily refresh is running. OpenASO opens when it is done.\nYour data is safe.")
    ] as [([StoreUser], String)])
    func saysWhatToQuit(users: [StoreUser], text: String) {
        #expect(StoreInUseMessage(users: users).text == text)
    }

    @Test
    func saysWhatToQuitBeforeAnybodyIsKnown() {
        #expect(StoreInUseMessage(users: nil).text == PersistentStoreProblem.inUse.advice)
    }
}
