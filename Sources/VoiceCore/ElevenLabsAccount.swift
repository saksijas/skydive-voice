import Foundation

/// The user-driven ElevenLabs setup flow: connect a key, agree to the disclosure, pick a voice,
/// switch cloud speech on or off, remove everything. All rules about when text may be sent live here.
public final class ElevenLabsAccount {
    public static let secretName = "elevenlabs-api-key"

    public struct Connection: Equatable, Sendable {
        public var voices: [ElevenLabsVoice]
        public var models: [ElevenLabsModel]
    }

    private let transport: HTTPTransport
    private let secrets: SecretStore
    private let settings: SettingsStore
    private let now: () -> Date

    public init(transport: HTTPTransport, secrets: SecretStore, settings: SettingsStore, now: @escaping () -> Date = Date.init) {
        self.transport = transport; self.secrets = secrets; self.settings = settings; self.now = now
    }

    public var keyAccess: SecretAccess { secrets.access(Self.secretName) }
    public var hasKey: Bool { keyAccess == .available }
    public func requestKeyAccess() -> SecretAccess { secrets.requestAccess(Self.secretName) }
    public var hasConsent: Bool { settings.load().elevenConsent?.isCurrent ?? false }
    public var hasVoice: Bool { !(settings.load().elevenVoiceID ?? "").isEmpty }
    /// True only when a key is stored, the current disclosure was agreed to and a voice is chosen.
    public var isReady: Bool { hasKey && hasConsent && hasVoice }
    /// The provider that will actually be used: cloud speech silently degrades to local when not ready.
    public var effectiveProvider: VoiceProviderKind {
        settings.load().provider == .elevenLabs && isReady ? .elevenLabs : .local
    }

    /// A client bound to the stored key and the live consent state.
    public func client() -> ElevenLabsClient {
        // Check session memory on every call so removing the key or revoking consent takes effect immediately.
        let secrets = UncheckedBox(self.secrets), settings = UncheckedBox(self.settings)
        return ElevenLabsClient(transport: transport,
                                apiKey: { secrets.value.read(Self.secretName) },
                                hasConsent: { settings.value.load().elevenConsent?.isCurrent ?? false })
    }

    /// Checks `key` by listing voices and models, and stores it only if ElevenLabs accepts it.
    /// Sends the key and nothing else.
    public func connect(key rawKey: String) async throws -> Connection {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw ElevenLabsError.missingKey }
        guard ElevenLabsClient.isPlausibleKey(key) else { throw ElevenLabsError.invalidKeyFormat }
        let probe = ElevenLabsClient(transport: transport, apiKey: { key }, hasConsent: { false })
        let voices = try await probe.listVoices()
        // A key restricted to text to speech may not be allowed to list models; that is not fatal.
        let models = (try? await probe.listModels()) ?? []
        try secrets.write(Self.secretName, value: key)
        // A newly supplied key must not inherit an old opt-in if an item went missing.
        if settings.load().provider == .elevenLabs { update { $0.provider = .local } }
        return Connection(voices: voices, models: models)
    }

    /// Reloads voices and models with the stored key.
    public func refresh() async throws -> Connection {
        let c = client()
        let voices = try await c.listVoices()
        let models = (try? await c.listModels()) ?? []
        return Connection(voices: voices, models: models)
    }

    public func grantConsent() {
        update { $0.elevenConsent = ElevenLabsConsent(disclosureVersion: ElevenLabsDisclosure.version, grantedAt: now()) }
    }

    public func revokeConsent() {
        update { $0.elevenConsent = nil; $0.provider = .local }
    }

    public func selectVoice(id: String, name: String) {
        update { $0.elevenVoiceID = id; $0.elevenVoiceName = name }
    }

    public func selectModel(id: String) {
        update { $0.elevenModelID = id }
    }

    public func setUseElevenLabs(_ on: Bool) throws {
        if on {
            guard hasKey else { throw ElevenLabsError.missingKey }
            guard hasConsent else { throw ElevenLabsError.consentRequired }
            guard hasVoice else { throw ElevenLabsError.invalidVoiceID }
        }
        update { $0.provider = on ? .elevenLabs : .local }
    }

    public func removeKey() throws {
        try secrets.delete(Self.secretName)
        update { $0.provider = .local; $0.elevenConsent = nil; $0.elevenVoiceID = nil; $0.elevenVoiceName = nil }
    }

    /// Audio for the fixed sample sentence, for the "Play Sample" button. Never sends window text, and never
    /// changes a setting: a voice can be previewed without being saved and without turning cloud speech on.
    public func sampleAudio(voiceID: String? = nil, modelID: String? = nil) async throws -> Data {
        let s = settings.load()
        return try await client().synthesize(text: ElevenLabsDisclosure.sampleSentence,
                                             voiceID: voiceID ?? s.elevenVoiceID ?? "", modelID: modelID ?? s.elevenModelID)
    }

    /// Audio for real text, using the selected voice and model.
    public func audio(for text: String) async throws -> Data {
        let s = settings.load()
        return try await client().synthesize(text: text, voiceID: s.elevenVoiceID ?? "", modelID: s.elevenModelID)
    }

    private func update(_ change: (inout AppSettings) -> Void) {
        var s = settings.load()
        change(&s)
        settings.save(s)
    }
}

/// Carries a main-thread-confined reference into a `@Sendable` closure.
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
