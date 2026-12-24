import Foundation
import Testing
@testable import OpenASO

struct PrivateKeyFileTests {
    @Test
    func readsAKeyFile() throws {
        let key = "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n"

        #expect(try PrivateKeyFile.text(at: file("AuthKey_2X9R4HXF34.p8", key)) == key)
    }

    @Test
    func refusesFilesWithoutAPrivateKey() throws {
        let publicKey = try file("public-key.pem", "-----BEGIN PUBLIC KEY-----\nabc\n-----END PUBLIC KEY-----")
        let large = try file("large.pem", "BEGIN PRIVATE KEY" + String(repeating: "a", count: 70_000))

        #expect(throws: PrivateKeyFile.ReadingError.noPrivateKey) { try PrivateKeyFile.text(at: publicKey) }
        #expect(throws: PrivateKeyFile.ReadingError.tooLarge) { try PrivateKeyFile.text(at: large) }
    }

    @Test
    func aFileThatCannotBeReadIsNamed() {
        let url = URL(filePath: "/missing/AuthKey_2X9R4HXF34.p8")
        let missing = PrivateKeyFile.problem(CocoaError(.fileReadNoSuchFile), at: url)
        let wrong = PrivateKeyFile.problem(PrivateKeyFile.ReadingError.noPrivateKey, at: url)

        #expect(missing.message.contains("couldn't read “AuthKey_2X9R4HXF34.p8”"))
        #expect(wrong.message.contains("“AuthKey_2X9R4HXF34.p8” contains no private key"))
    }

    @Test
    func onlyThePathOfAKeyFileIsReadAsAFile() {
        #expect(PrivateKeyFile.url(from: "/Volumes/Keys/AuthKey_2X9R4HXF34.p8\n")?.lastPathComponent
            == "AuthKey_2X9R4HXF34.p8")
        #expect(PrivateKeyFile.url(from: "file:///Volumes/Keys/private-key.pem")?.path() == "/Volumes/Keys/private-key.pem")
        #expect(PrivateKeyFile.url(from: "/Volumes/Keys/notes.txt") == nil)
        #expect(PrivateKeyFile.url(from: "private-key.pem") == nil)
        #expect(PrivateKeyFile.url(from: "-----BEGIN PRIVATE KEY-----\n/a.pem") == nil)
        #expect(PrivateKeyFile.url(from: "") == nil)
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "OpenASO-PrivateKeyFileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
