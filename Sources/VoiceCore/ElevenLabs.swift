import Foundation

/// The only way this module reaches the network. Tests substitute a recording fake.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// Plain HTTPS through an ephemeral session: no cookies, no cache, no credential storage.
public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession
    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ElevenLabsError.invalidResponse }
        return (data, http)
    }
}

public struct ElevenLabsVoice: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var name: String
    public var category: String?
    public init(id: String, name: String, category: String? = nil) { self.id = id; self.name = name; self.category = category }
}

public struct ElevenLabsModel: Equatable, Sendable, Identifiable, Codable {
    public var id: String
    public var name: String
    public var maxCharacters: Int?
    public init(id: String, name: String, maxCharacters: Int?) { self.id = id; self.name = name; self.maxCharacters = maxCharacters }
}

public enum ElevenLabsError: Error, Equatable, LocalizedError {
    case consentRequired, missingKey, invalidKeyFormat, invalidVoiceID, emptyText, invalidResponse
    case unauthorized(String)
    case http(status: Int, message: String)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .consentRequired: return "ElevenLabs is not enabled: agree to the disclosure in Settings first."
        case .missingKey: return "No ElevenLabs API key is stored."
        case .invalidKeyFormat: return "That does not look like an API key (it contains spaces or line breaks)."
        case .invalidVoiceID: return "No ElevenLabs voice is selected."
        case .emptyText: return "There is no text to speak."
        case .invalidResponse: return "ElevenLabs returned a response this app does not understand."
        case .unauthorized(let message): return "ElevenLabs rejected the API key: \(message)"
        case .http(let status, let message): return "ElevenLabs error \(status): \(message)"
        case .network(let message): return "Could not reach ElevenLabs: \(message)"
        }
    }
}

/// What the user is shown, and must agree to, before any response text leaves the Mac.
public enum ElevenLabsDisclosure {
    /// Bump when the text below changes in meaning; earlier consent then no longer counts.
    public static let version = 1
    public static let host = "api.elevenlabs.io"
    public static let sampleSentence = "This is Skydive Voice, speaking with your ElevenLabs voice."
    /// Shown before a key is accepted.
    public static let text = """
    ElevenLabs is optional and stays off until you turn it on yourself. Entering a key or choosing a \
    voice does not turn it on.

    With ElevenLabs turned on, the text this app reads aloud is sent over the internet to ElevenLabs \
    (api.elevenlabs.io) to be turned into audio. That text comes from the one window you chose. It can \
    include that window's labels and your own messages, and private or confidential content.

    • ElevenLabs processes that text under its own terms and privacy policy and may keep it in your \
    ElevenLabs history. This app does not ask for zero-retention mode, which ElevenLabs offers to \
    enterprise customers only.
    • Each request uses characters from your ElevenLabs plan. Playing a voice sample sends one fixed \
    sentence, never text from a window.
    • Screen capture and text recognition happen only on this Mac. Images are never sent anywhere.
    • Your API key is stored in the macOS Keychain and is sent only to api.elevenlabs.io.
    • With ElevenLabs off (the default), speech is made on this Mac and nothing is sent.

    You can turn it off or remove the key at any time from the menu bar icon.
    """

    /// Shown every time the user turns cloud speech on.
    public static let useConfirmation = """
    From now on, every sentence this app reads aloud is sent to ElevenLabs (api.elevenlabs.io) to be \
    turned into audio. Text read from the chosen window can include that window's labels and your own \
    messages, not only replies. ElevenLabs may keep the text in your account history, and each request \
    uses characters from your plan.

    Capture and text recognition stay on this Mac. You can switch back to the macOS voice at any time.
    """
}

public struct ElevenLabsConsent: Codable, Equatable, Sendable {
    public var disclosureVersion: Int
    public var grantedAt: Date
    public init(disclosureVersion: Int, grantedAt: Date) { self.disclosureVersion = disclosureVersion; self.grantedAt = grantedAt }
    public var isCurrent: Bool { disclosureVersion == ElevenLabsDisclosure.version }
}

/// Minimal client for the documented ElevenLabs REST API:
/// `GET /v2/voices`, `GET /v1/models`, `POST /v1/text-to-speech/{voice_id}` with the `xi-api-key` header.
public final class ElevenLabsClient: Sendable {
    public static let defaultBaseURL = URL(string: "https://\(ElevenLabsDisclosure.host)")!
    public static let outputFormat = "mp3_44100_128"

    private let transport: HTTPTransport
    private let baseURL: URL
    private let apiKey: @Sendable () -> String?
    private let hasConsent: @Sendable () -> Bool

    /// `baseURL` exists for tests only; the app never exposes it as a setting.
    public init(transport: HTTPTransport, baseURL: URL = ElevenLabsClient.defaultBaseURL,
                apiKey: @escaping @Sendable () -> String?, hasConsent: @escaping @Sendable () -> Bool) {
        self.transport = transport; self.baseURL = baseURL; self.apiKey = apiKey; self.hasConsent = hasConsent
    }

    /// Lists the account's voices. Sends the key only, never any text.
    public func listVoices() async throws -> [ElevenLabsVoice] {
        struct Page: Decodable {
            struct Voice: Decodable { let voice_id: String; let name: String?; let category: String? }
            let voices: [Voice]; let has_more: Bool?; let next_page_token: String?
        }
        var voices: [ElevenLabsVoice] = []
        var token: String?
        for _ in 0..<20 {
            var query = [URLQueryItem(name: "page_size", value: "100")]
            if let token { query.append(URLQueryItem(name: "next_page_token", value: token)) }
            let page: Page = try await getJSON(path: "/v2/voices", query: query)
            voices += page.voices.map { ElevenLabsVoice(id: $0.voice_id, name: $0.name ?? $0.voice_id, category: $0.category) }
            guard page.has_more == true, let next = page.next_page_token, !next.isEmpty else { break }
            token = next
        }
        return voices
    }

    /// Lists models that can do text to speech. Sends the key only.
    public func listModels() async throws -> [ElevenLabsModel] {
        struct Model: Decodable {
            let model_id: String; let name: String?; let can_do_text_to_speech: Bool?
            let maximum_text_length_per_request: Int?
        }
        let models: [Model] = try await getJSON(path: "/v1/models", query: [])
        return models.filter { $0.can_do_text_to_speech ?? false }
            .map { ElevenLabsModel(id: $0.model_id, name: $0.name ?? $0.model_id, maxCharacters: $0.maximum_text_length_per_request) }
    }

    /// Sends `text` to ElevenLabs and returns MP3 audio. Refuses unless the user has consented.
    public func synthesize(text: String, voiceID: String, modelID: String) async throws -> Data {
        guard hasConsent() else { throw ElevenLabsError.consentRequired }
        let key = try validatedKey()
        guard voiceID.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { throw ElevenLabsError.invalidVoiceID }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ElevenLabsError.emptyText }

        var request = try makeRequest(path: "/v1/text-to-speech/\(voiceID)",
                                      query: [URLQueryItem(name: "output_format", value: Self.outputFormat)], key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("audio/mpeg", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["text": trimmed, "model_id": modelID])
        let (data, _) = try await perform(request, key: key)
        guard !data.isEmpty else { throw ElevenLabsError.invalidResponse }
        return data
    }

    // MARK: - Plumbing

    private func validatedKey() throws -> String {
        guard let key = apiKey(), !key.isEmpty else { throw ElevenLabsError.missingKey }
        guard Self.isPlausibleKey(key) else { throw ElevenLabsError.invalidKeyFormat }
        return key
    }

    /// Printable ASCII without spaces: cannot break out of the header it is sent in.
    public static func isPlausibleKey(_ key: String) -> Bool {
        !key.isEmpty && key.count <= 512 && key.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F }
    }

    private func makeRequest(path: String, query: [URLQueryItem], key: String) throws -> URLRequest {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { throw ElevenLabsError.invalidResponse }
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw ElevenLabsError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        return request
    }

    private func getJSON<T: Decodable>(path: String, query: [URLQueryItem]) async throws -> T {
        let key = try validatedKey()
        var request = try makeRequest(path: path, query: query, key: key)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await perform(request, key: key)
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw ElevenLabsError.invalidResponse }
    }

    private func perform(_ request: URLRequest, key: String) async throws -> (Data, HTTPURLResponse) {
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as ElevenLabsError {
            throw error
        } catch {
            throw ElevenLabsError.network(Self.redact(error.localizedDescription, key: key))
        }
        guard (200..<300).contains(response.statusCode) else {
            let message = Self.redact(Self.serverMessage(data), key: key)
            if response.statusCode == 401 || response.statusCode == 403 { throw ElevenLabsError.unauthorized(message) }
            throw ElevenLabsError.http(status: response.statusCode, message: message)
        }
        return (data, response)
    }

    /// ElevenLabs errors look like `{"detail": "..."}` or `{"detail": {"status": "...", "message": "..."}}`.
    static func serverMessage(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "no details" }
        if let detail = object["detail"] as? String { return String(detail.prefix(300)) }
        if let detail = object["detail"] as? [String: Any] {
            if let message = detail["message"] as? String { return String(message.prefix(300)) }
            if let status = detail["status"] as? String { return String(status.prefix(300)) }
        }
        return "no details"
    }

    static func redact(_ message: String, key: String) -> String {
        key.isEmpty ? message : message.replacingOccurrences(of: key, with: "[key removed]")
    }
}
