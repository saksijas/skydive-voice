import Foundation

/// One request to the running app over its local Unix socket.
public struct InboxRequest: Codable, Equatable, Sendable {
    public enum Command: String, Codable, Sendable {
        case speak, status
        case stopSpeaking = "stop-speaking"
    }
    public var v: Int = InboxProtocol.version
    public var cmd: Command
    public var text: String?
    public var source: String?
    public init(cmd: Command, text: String? = nil, source: String? = nil) {
        self.cmd = cmd; self.text = text; self.source = source
    }
}

public struct InboxReply: Codable, Equatable, Sendable {
    public var ok: Bool
    public var status: String
    public init(ok: Bool, status: String) { self.ok = ok; self.status = status }
}

public enum InboxProtocolError: Error, Equatable { case tooLarge, malformed, unsupportedVersion }

/// Wire format: one JSON object per line, one request and one reply per connection.
public enum InboxProtocol {
    public static let version = 1
    public static let maxBytes = 262_144

    public static func encode(_ request: InboxRequest) throws -> Data { try line(request) }
    public static func encode(_ reply: InboxReply) throws -> Data { try line(reply) }

    public static func decodeRequest(_ data: Data) throws -> InboxRequest {
        guard data.count <= maxBytes else { throw InboxProtocolError.tooLarge }
        struct Version: Decodable { let v: Int? }
        guard let version = try? JSONDecoder().decode(Version.self, from: data) else { throw InboxProtocolError.malformed }
        guard (version.v ?? self.version) == self.version else { throw InboxProtocolError.unsupportedVersion }
        guard let request = try? JSONDecoder().decode(InboxRequest.self, from: data) else { throw InboxProtocolError.malformed }
        return request
    }

    public static func decodeReply(_ data: Data) throws -> InboxReply {
        guard data.count <= maxBytes else { throw InboxProtocolError.tooLarge }
        guard let reply = try? JSONDecoder().decode(InboxReply.self, from: data) else { throw InboxProtocolError.malformed }
        return reply
    }

    private static func line<T: Encodable>(_ value: T) throws -> Data {
        var data = try JSONEncoder().encode(value) // JSONEncoder escapes newlines inside strings
        data.append(UInt8(ascii: "\n"))
        return data
    }
}

public enum InboxPaths {
    /// Unix socket paths are limited to about 104 bytes on macOS.
    static let maxSocketPathBytes = 100

    public static func socketPath(appSupport: String, tmp: String, uid: UInt32) -> String {
        let preferred = appSupport + "/SkydiveVoice/inbox.sock"
        if preferred.utf8.count <= maxSocketPathBytes { return preferred }
        return tmp + "/skydive-voice-\(uid)/inbox.sock"
    }

    /// `SKYDIVE_VOICE_SOCKET` overrides the location (used to test without touching a running app).
    public static func defaultSocketPath() -> String {
        if let override = ProcessInfo.processInfo.environment["SKYDIVE_VOICE_SOCKET"], !override.isEmpty { return override }
        let appSupport = NSSearchPathForDirectoriesInDomains(.applicationSupportDirectory, .userDomainMask, true).first
            ?? (NSHomeDirectory() + "/Library/Application Support")
        return socketPath(appSupport: appSupport, tmp: "/tmp", uid: getuid())
    }
}
