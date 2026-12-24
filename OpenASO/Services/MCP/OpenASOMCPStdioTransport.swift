import Darwin
import Foundation
import MCP

/// Exchanges newline-delimited messages over standard input and output.
///
/// The SDK's `StdioTransport` asks for input a hundred times a second, even
/// when nobody uses the server, and pauses for 10 ms each time a large reply
/// fills the client's buffer. It can also mix the bytes of two replies. Here a
/// thread waits inside `read`, which costs nothing, and a serial queue writes
/// one whole message after the other.
actor OpenASOMCPStdioTransport: Transport {
    nonisolated let logger = StdioTransport().logger

    private let input: Int32
    private let output: Int32
    private let writeQueue = DispatchQueue(label: "com.thirdtech.openaso.mcp.stdout", qos: .userInitiated)
    private let messages: AsyncThrowingStream<Data, any Error>
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    private var isConnected = false

    init(input: Int32 = STDIN_FILENO, output: Int32 = STDOUT_FILENO) {
        self.input = input
        self.output = output
        (messages, continuation) = AsyncThrowingStream.makeStream()
    }

    func connect() async throws {
        guard !isConnected else { return }
        isConnected = true
        // The thread ends when the client closes the input.
        let reader = Thread { [input, continuation] in
            Self.forwardMessages(from: input, to: continuation)
        }
        reader.name = "OpenASO MCP input"
        reader.qualityOfService = .userInitiated
        reader.start()
    }

    func disconnect() async {
        isConnected = false
        continuation.finish()
    }

    func receive() -> AsyncThrowingStream<Data, any Error> { messages }

    func send(_ message: Data) async throws {
        guard isConnected else { throw MCPError.transportError(POSIXError(.ENOTCONN)) }
        try await withCheckedThrowingContinuation { (written: CheckedContinuation<Void, any Error>) in
            writeQueue.async { [output] in
                written.resume(with: Result { try Self.write(message + [Self.newline], to: output) })
            }
        }
    }

    private static let newline = UInt8(ascii: "\n")

    private static func forwardMessages(
        from input: Int32, to continuation: AsyncThrowingStream<Data, any Error>.Continuation
    ) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1_024)
        var message = Data()
        while true {
            let count = read(input, &buffer, buffer.count)
            guard count > 0 else {
                if count < 0, canContinue(input, waitingFor: POLLIN) { continue }
                break
            }
            var rest = buffer[..<count]
            while let end = rest.firstIndex(of: newline) {
                message.append(contentsOf: rest[..<end])
                if !message.isEmpty { continuation.yield(message) }
                message = Data()
                rest = rest[(end + 1)...]
            }
            message.append(contentsOf: rest)
        }
        continuation.finish()
    }

    private static func write(_ data: Data, to output: Int32) throws {
        try data.withUnsafeBytes { bytes in
            var rest = bytes[...]
            while !rest.isEmpty {
                let count = Darwin.write(output, UnsafeRawBufferPointer(rebasing: rest).baseAddress, rest.count)
                if count >= 0 {
                    rest = rest.dropFirst(count)
                } else if !canContinue(output, waitingFor: POLLOUT) {
                    throw MCPError.transportError(POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO))
                }
            }
        }
    }

    /// Whether to repeat a call that failed. The client may have made its end
    /// non-blocking, which also applies here. Then this waits until it is ready.
    private static func canContinue(_ descriptor: Int32, waitingFor event: Int32) -> Bool {
        switch errno {
        case EINTR:
            return true
        case EAGAIN:
            var request = pollfd(fd: descriptor, events: Int16(event), revents: 0)
            _ = poll(&request, 1, -1)
            return true
        default:
            return false
        }
    }
}
