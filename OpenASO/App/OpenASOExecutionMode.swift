import Foundation

enum OpenASOExecutionMode: Equatable, Sendable {
    static let mcpStdioArgument = "--mcp-stdio"
    /// Tests run inside the app, on the Mac of a developer who may have data in it.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    case graphical
    case mcpStdio
    case backgroundRefresh

    init(arguments: [String]) {
        if arguments.contains(BackgroundRefreshRuntime.argument) {
            self = .backgroundRefresh
        } else if arguments.contains(Self.mcpStdioArgument) {
            self = .mcpStdio
        } else {
            self = .graphical
        }
    }

    var suppressesApplicationUI: Bool {
        self != .graphical
    }
}
