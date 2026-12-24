import Darwin
import Foundation
import Testing
@testable import OpenASO

struct OpenASOMCPStdioTransportTests {
    @Test
    func messagesArriveWholeHoweverTheyAreSplit() async throws {
        let (client, server) = try connectedSockets()
        defer { close(server) }
        let transport = OpenASOMCPStdioTransport(input: server, output: server)
        try await transport.connect()
        var messages = await transport.receive().makeAsyncIterator()

        try send("{\"id\"", to: client)
        try send(":1}\n\n{\"id\":2}\n{\"i", to: client)
        #expect(try await messages.next().map { String(decoding: $0, as: UTF8.self) } == "{\"id\":1}")
        #expect(try await messages.next().map { String(decoding: $0, as: UTF8.self) } == "{\"id\":2}")

        let long = String(repeating: "é", count: 100_000)
        let sender = Thread { try? send("d\":3}\n\(long)\nunfinished", to: client); close(client) }
        sender.start()
        #expect(try await messages.next().map { String(decoding: $0, as: UTF8.self) } == "{\"id\":3}")
        #expect(try await messages.next().map { String(decoding: $0, as: UTF8.self) } == long)
        #expect(try await messages.next() == nil)
    }

    /// Replies are larger than the buffer between the processes, so each one
    /// needs several writes. The client may also have a non-blocking end.
    @Test(arguments: [false, true])
    func concurrentRepliesDoNotMix(isNonBlocking: Bool) async throws {
        let (client, server) = try connectedSockets()
        defer { close(server); close(client) }
        if isNonBlocking { #expect(fcntl(server, F_SETFL, fcntl(server, F_GETFL) | O_NONBLOCK) == 0) }
        let transport = OpenASOMCPStdioTransport(input: server, output: server)
        try await transport.connect()

        let replies = [UInt8(ascii: "a"), UInt8(ascii: "b"), UInt8(ascii: "c")].map { Data(repeating: $0, count: 700_000) }
        async let received = Task.detached { try receive(byteCount: 3 * 700_001, from: client) }.value
        try await withThrowingTaskGroup { group in
            for reply in replies { group.addTask { try await transport.send(reply) } }
            try await group.waitForAll()
        }
        let lines = try await received.split(separator: UInt8(ascii: "\n")).map { Data($0) }
        #expect(Set(lines) == Set(replies))
        #expect(lines.count == replies.count)

        await transport.disconnect()
        await #expect(throws: (any Error).self) { try await transport.send(Data("late".utf8)) }
    }
}

private func connectedSockets() throws -> (client: Int32, server: Int32) {
    var descriptors: [Int32] = [0, 0]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else { throw POSIXError(.EIO) }
    return (descriptors[0], descriptors[1])
}

private func send(_ text: String, to descriptor: Int32) throws {
    try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: Data(text.utf8))
}

private func receive(byteCount: Int, from descriptor: Int32) throws -> Data {
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
    var data = Data()
    // `read(upToCount:)` waits until it has that many bytes.
    while data.count < byteCount, let part = try handle.read(upToCount: min(4_096, byteCount - data.count)), !part.isEmpty {
        data.append(part)
    }
    return data
}
