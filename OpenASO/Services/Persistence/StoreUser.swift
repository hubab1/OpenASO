import Darwin
import Foundation

/// Something outside this process that has the database open.
enum StoreUser: Hashable, Sendable {
    /// An AI assistant that runs OpenASO's MCP server, by the name of the program if it can be found out.
    case assistant(String?)
    case copyOfOpenASO
    case dailyRefresh
    case program(String)

    /// Nil when it can't be found out.
    static func all(of storeURL: URL) async -> [StoreUser]? {
        await Task.detached(priority: .userInitiated) {
            guard let processes = try? PersistentStoreCompactor.otherProcesses(using: storeURL) else { return nil }
            var users: [StoreUser] = []
            for case let user? in processes.map({ StoreUser(processID: $0) }) where !users.contains(user) {
                users.append(user)
            }
            return users
        }.value
    }

    /// Nil when the process has ended in the meantime.
    init?(processID: pid_t, find: (pid_t) -> RunningProcess? = RunningProcess.init(id:)) {
        guard let process = find(processID) else { return nil }
        if process.arguments.contains(BackgroundRefreshRuntime.argument) {
            self = .dailyRefresh
        } else if process.arguments.contains(OpenASOExecutionMode.mcpStdioArgument) || process.fileName == "OpenASOMCP" {
            self = .assistant(Self.owner(of: process, find: find))
        } else if process.fileName == "OpenASO" {
            self = .copyOfOpenASO
        } else {
            self = .program(process.appName ?? process.fileName)
        }
    }

    /// The app a person has to quit, and the command line tool in it that started the process:
    /// "Cursor", "Claude Code in Terminal".
    private static func owner(of process: RunningProcess, find: (pid_t) -> RunningProcess?) -> String? {
        var tool: String?
        var parentID = process.parentID
        // The first process of the Mac has the number 1. The limit is for a chain that changes while it is read.
        for _ in 0..<32 {
            guard parentID > 1, let parent = find(parentID) else { break }
            if let app = parent.appName, parent.toolName == nil {
                guard let tool, !tool.hasPrefix(app) else { return app }
                return "\(tool) in \(app)"
            }
            tool = tool ?? parent.toolName
            parentID = parent.parentID
        }
        return tool
    }
}

/// One process of this Mac, as far as it can be read without special rights.
struct RunningProcess: Equatable, Sendable {
    let id: pid_t
    let parentID: pid_t
    let path: String
    let arguments: [String]

    var fileName: String { (path as NSString).lastPathComponent }

    /// The app the process belongs to. Helpers lie inside of the app that people know.
    var appName: String? {
        path.split(separator: "/").first { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
    }

    /// The assistant for the command line that this process is. Claude Code calls its
    /// file after its version, and others are scripts that Node.js runs.
    var toolName: String? {
        var files = [path, arguments.first ?? ""]
        if ["node", "bun", "deno"].contains(fileName) { files += arguments.dropFirst().prefix(1) }
        return Self.tools.first { tool in
            files.contains { file in
                tool.files.contains((file as NSString).lastPathComponent) || file.contains("/\(tool.package)/")
            }
        }?.name
    }

    private static let tools: [(files: Set<String>, package: String, name: String)] = [
        (["claude"], "claude-code", "Claude Code"),
        (["codex", "codex.js"], "@openai/codex", "Codex"),
        (["gemini", "gemini.js"], "gemini-cli", "Gemini"),
        (["cursor-agent"], "cursor-agent", "Cursor"),
        (["opencode"], "opencode-ai", "OpenCode"),
        (["copilot"], "@github/copilot", "Copilot"),
        (["agy"], "antigravity-cli", "Antigravity")
    ]
}

extension RunningProcess {
    init?(id: pid_t) {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, id]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(id, &path, UInt32(path.count))
        self.init(
            id: id, parentID: info.kp_eproc.e_ppid,
            path: String(decoding: path.prefix(Int(max(length, 0))), as: UTF8.self), arguments: Self.arguments(ofProcess: id)
        )
    }

    private static func arguments(ofProcess id: pid_t) -> [String] {
        var name = [CTL_KERN, KERN_PROCARGS2, id]
        var size = 0
        guard sysctl(&name, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&name, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        return arguments(in: bytes.prefix(size))
    }

    /// The system gives the number of arguments, the path of the program, zeros to fill up, the arguments and
    /// then the environment, which nobody here may read: it can hold keys.
    static func arguments(in bytes: some Collection<UInt8>) -> [String] {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return [] }
        let count = bytes.prefix(countSize).reversed().reduce(0) { $0 << 8 | Int($1) }
        return bytes.dropFirst(countSize)
            .drop { $0 != 0 }
            .drop { $0 == 0 }
            .split(separator: 0, maxSplits: max(count, 0), omittingEmptySubsequences: false)
            .prefix(count)
            .map { String(decoding: $0, as: UTF8.self) }
    }
}
