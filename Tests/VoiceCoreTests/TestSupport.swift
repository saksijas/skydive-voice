import Foundation
@testable import VoiceCore

/// Records every request and answers from a script. No network is ever touched in tests.
final class FakeTransport: HTTPTransport, @unchecked Sendable {
    struct Reply { var status: Int; var body: Data }
    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var replies: [Reply]
    var failure: Error?

    init(_ replies: [Reply] = []) { self.replies = replies }
    static func json(_ status: Int = 200, _ json: String) -> Reply { Reply(status: status, body: Data(json.utf8)) }

    var requests: [URLRequest] { lock.lock(); defer { lock.unlock() }; return _requests }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        _requests.append(request)
        let reply = replies.isEmpty ? Reply(status: 200, body: Data()) : replies.removeFirst()
        lock.unlock()
        if let failure { throw failure }
        return (reply.body, HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: nil)!)
    }
}

func bodyJSON(_ request: URLRequest) -> [String: Any] {
    guard let data = request.httpBody, let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return obj
}

func queryItems(_ request: URLRequest) -> [String: String] {
    let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
}

/// Obviously fake, never a real credential.
let fakeKey = "test_fake_key_0000"
