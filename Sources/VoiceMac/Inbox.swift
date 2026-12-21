import Darwin
import Foundation
import VoiceCore

public enum InboxServerError: Error, Equatable { case alreadyRunning, pathTooLong, system(String) }
public enum InboxClientError: Error, Equatable { case notRunning, pathTooLong, noReply }

private func makeAddress(_ path: String) -> sockaddr_un? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard bytes.count < capacity else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        for (i, byte) in bytes.enumerated() { buffer[i] = byte }
        buffer[bytes.count] = 0
    }
    return address
}

private func withSockaddr<T>(_ address: inout sockaddr_un, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
}

private func setTimeouts(_ fd: Int32, seconds: Int) {
    var tv = timeval(tv_sec: seconds, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
}

/// Reads up to and including the first newline, or to end of stream. Returns nil when over `limit`.
private func readLine(_ fd: Int32, limit: Int) -> Data? {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
        let n = read(fd, &buffer, buffer.count)
        if n <= 0 { break }
        data.append(buffer, count: n)
        if data.count > limit { return nil }
        if buffer[..<n].contains(UInt8(ascii: "\n")) { break }
    }
    if let newline = data.firstIndex(of: UInt8(ascii: "\n")) { data = data.prefix(upTo: newline) }
    return data
}

private func writeAll(_ fd: Int32, _ data: Data) {
    data.withUnsafeBytes { raw in
        var offset = 0
        while offset < raw.count {
            let n = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
            if n <= 0 { break }
            offset += n
        }
    }
}

/// Local-only entry point for the `skydive-voice` command line tool. A Unix domain socket in a folder
/// only the user can open; connections from any other user are dropped. Nothing listens on the network.
public final class InboxServer: @unchecked Sendable {
    public typealias Handler = @Sendable (InboxRequest) async -> InboxReply

    private let path: String
    private let handler: Handler
    private var listener: Int32 = -1
    private let lock = NSLock()

    public init(path: String, handler: @escaping Handler) {
        self.path = path; self.handler = handler
    }

    public func start() throws {
        guard var address = makeAddress(path) else { throw InboxServerError.pathTooLong }
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)

        if FileManager.default.fileExists(atPath: path) {
            // A live server answers; a leftover file from a crash does not.
            if (try? InboxClient.send(InboxRequest(cmd: .status), path: path, timeoutSeconds: 1)) != nil { throw InboxServerError.alreadyRunning }
            unlink(path)
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw InboxServerError.system("socket: \(String(cString: strerror(errno)))") }
        let previousMask = umask(0o177)
        let bound = withSockaddr(&address) { bind(fd, $0, $1) }
        umask(previousMask)
        guard bound == 0 else { close(fd); throw InboxServerError.system("bind: \(String(cString: strerror(errno)))") }
        chmod(path, 0o600)
        guard listen(fd, 16) == 0 else { close(fd); unlink(path); throw InboxServerError.system("listen: \(String(cString: strerror(errno)))") }
        lock.lock(); listener = fd; lock.unlock()

        let thread = Thread { [weak self] in self?.acceptLoop(fd) }
        thread.name = "skydive-voice-inbox"
        thread.start()
    }

    public func stop() {
        lock.lock()
        let fd = listener
        listener = -1
        lock.unlock()
        guard fd >= 0 else { return }
        shutdown(fd, SHUT_RDWR)
        close(fd)
        unlink(path)
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                return // listener closed
            }
            setTimeouts(client, seconds: 3)
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else { close(client); continue }
            let handler = self.handler
            DispatchQueue.global(qos: .userInitiated).async {
                guard let line = readLine(client, limit: InboxProtocol.maxBytes) else {
                    Self.reply(client, InboxReply(ok: false, status: "too-large")); return
                }
                guard let request = try? InboxProtocol.decodeRequest(line) else {
                    Self.reply(client, InboxReply(ok: false, status: "malformed")); return
                }
                Task {
                    let answer = await handler(request)
                    Self.reply(client, answer)
                }
            }
        }
    }

    private static func reply(_ fd: Int32, _ reply: InboxReply) {
        if let data = try? InboxProtocol.encode(reply) { writeAll(fd, data) }
        close(fd)
    }
}

public enum InboxClient {
    public static func send(_ request: InboxRequest, path: String = InboxPaths.defaultSocketPath(), timeoutSeconds: Int = 5) throws -> InboxReply {
        try sendRaw(try InboxProtocol.encode(request), path: path, timeoutSeconds: timeoutSeconds)
    }

    public static func sendRaw(_ data: Data, path: String, timeoutSeconds: Int = 5) throws -> InboxReply {
        guard var address = makeAddress(path) else { throw InboxClientError.pathTooLong }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw InboxClientError.notRunning }
        defer { close(fd) }
        setTimeouts(fd, seconds: timeoutSeconds)
        guard withSockaddr(&address, { connect(fd, $0, $1) }) == 0 else { throw InboxClientError.notRunning }
        writeAll(fd, data)
        shutdown(fd, SHUT_WR)
        guard let line = readLine(fd, limit: InboxProtocol.maxBytes), !line.isEmpty,
              let reply = try? InboxProtocol.decodeReply(line) else { throw InboxClientError.noReply }
        return reply
    }
}
