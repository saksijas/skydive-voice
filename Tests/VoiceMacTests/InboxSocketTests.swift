import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceMac

@Suite struct InboxSocketTests {
    final class Recorder: @unchecked Sendable {
        private let lock = NSLock(); private var items: [InboxRequest] = []
        func add(_ r: InboxRequest) { lock.lock(); items.append(r); lock.unlock() }
        var all: [InboxRequest] { lock.lock(); defer { lock.unlock() }; return items }
    }

    private func tempSocket() -> String {
        // Short path: Unix socket paths are limited to about 104 bytes.
        "/tmp/sv-test-\(UUID().uuidString.prefix(8))/inbox.sock"
    }

    @Test func clientTextReachesTheHandlerAndGetsItsReply() throws {
        let path = tempSocket()
        let recorder = Recorder()
        let server = InboxServer(path: path) { request in
            recorder.add(request)
            return InboxReply(ok: true, status: "queued")
        }
        try server.start()
        defer { server.stop(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }

        let reply = try InboxClient.send(InboxRequest(cmd: .speak, text: "Hello from a hook.\nSecond line.", source: "test"), path: path)
        #expect(reply == InboxReply(ok: true, status: "queued"))
        #expect(recorder.all == [InboxRequest(cmd: .speak, text: "Hello from a hook.\nSecond line.", source: "test")])
    }

    @Test func socketAndItsFolderAreOnlyAccessibleToTheUser() throws {
        let path = tempSocket()
        let server = InboxServer(path: path) { _ in InboxReply(ok: true, status: "ok") }
        try server.start()
        defer { server.stop(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let fm = FileManager.default
        let socketMode = (try fm.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        let folderMode = (try fm.attributesOfItem(atPath: (path as NSString).deletingLastPathComponent)[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect(socketMode & 0o077 == 0)
        #expect(folderMode & 0o077 == 0)
    }

    @Test func malformedInputGetsAnErrorReplyAndNeverReachesTheHandler() throws {
        let path = tempSocket()
        let recorder = Recorder()
        let server = InboxServer(path: path) { request in recorder.add(request); return InboxReply(ok: true, status: "queued") }
        try server.start()
        defer { server.stop(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let reply = try InboxClient.sendRaw(Data("this is not json\n".utf8), path: path)
        #expect(reply == InboxReply(ok: false, status: "malformed"))
        #expect(recorder.all.isEmpty)
    }

    @Test func clientReportsWhenTheAppIsNotRunning() {
        #expect(throws: InboxClientError.notRunning) {
            try InboxClient.send(InboxRequest(cmd: .status), path: "/tmp/sv-test-nobody-\(UUID().uuidString.prefix(8))/inbox.sock")
        }
    }

    @Test func stoppingTheServerRemovesTheSocket() throws {
        let path = tempSocket()
        let server = InboxServer(path: path) { _ in InboxReply(ok: true, status: "ok") }
        try server.start()
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: path))
        try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
    }

    @Test func secondServerOnTheSamePathIsRefused() throws {
        let path = tempSocket()
        let first = InboxServer(path: path) { _ in InboxReply(ok: true, status: "first") }
        try first.start()
        defer { first.stop(); try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent) }
        let second = InboxServer(path: path) { _ in InboxReply(ok: true, status: "second") }
        #expect(throws: InboxServerError.alreadyRunning) { try second.start() }
        #expect(try InboxClient.send(InboxRequest(cmd: .status), path: path).status == "first")
    }
}
