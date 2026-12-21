import Foundation
import Testing
@testable import VoiceCore

@Suite struct ElevenLabsAccountTests {
    private let voicesPage = FakeTransport.json(200, #"{"voices":[{"voice_id":"a1","name":"Alpha"}],"has_more":false}"#)
    private let modelsPage = FakeTransport.json(200, #"[{"model_id":"eleven_multilingual_v2","name":"Multilingual v2","can_do_text_to_speech":true}]"#)

    private func make(_ replies: [FakeTransport.Reply]) -> (ElevenLabsAccount, FakeTransport, InMemorySecretStore, InMemorySettingsStore) {
        let transport = FakeTransport(replies)
        let secrets = InMemorySecretStore()
        let settings = InMemorySettingsStore()
        let account = ElevenLabsAccount(transport: transport, secrets: secrets, settings: settings, now: { Date(timeIntervalSince1970: 1_800_000_000) })
        return (account, transport, secrets, settings)
    }

    @Test func connectVerifiesKeyThenStoresItOnlyInTheSecretStore() async throws {
        let (account, transport, secrets, settings) = make([voicesPage, modelsPage])
        let result = try await account.connect(key: "  \(fakeKey)\n")
        #expect(result.voices.map(\.id) == ["a1"])
        #expect(result.models.map(\.id) == ["eleven_multilingual_v2"])
        #expect(secrets.read(ElevenLabsAccount.secretName) == fakeKey)
        let stored = String(decoding: try JSONEncoder().encode(settings.load()), as: UTF8.self)
        #expect(!stored.contains(fakeKey))
        #expect(transport.requests.allSatisfy { $0.httpBody == nil })
    }

    @Test func connectWithRejectedKeyStoresNothing() async {
        let (account, _, secrets, _) = make([FakeTransport.json(401, #"{"detail":{"message":"Invalid API key"}}"#)])
        await #expect(throws: ElevenLabsError.unauthorized("Invalid API key")) {
            try await account.connect(key: fakeKey)
        }
        #expect(secrets.read(ElevenLabsAccount.secretName) == nil)
        #expect(!account.hasKey)
    }

    @Test func cannotSwitchToElevenLabsWithoutConsentKeyAndVoice() async throws {
        let (account, _, _, settings) = make([voicesPage, modelsPage])
        #expect(throws: ElevenLabsError.missingKey) { try account.setUseElevenLabs(true) }
        _ = try await account.connect(key: fakeKey)
        #expect(throws: ElevenLabsError.consentRequired) { try account.setUseElevenLabs(true) }
        account.grantConsent()
        #expect(throws: ElevenLabsError.invalidVoiceID) { try account.setUseElevenLabs(true) }
        account.selectVoice(id: "a1", name: "Alpha")
        try account.setUseElevenLabs(true)
        #expect(settings.load().provider == .elevenLabs)
        #expect(settings.load().elevenConsent == ElevenLabsConsent(disclosureVersion: ElevenLabsDisclosure.version, grantedAt: Date(timeIntervalSince1970: 1_800_000_000)))
    }

    @Test func revokingConsentSwitchesBackToLocalSpeech() async throws {
        let (account, _, _, settings) = make([voicesPage, modelsPage])
        _ = try await account.connect(key: fakeKey)
        account.grantConsent(); account.selectVoice(id: "a1", name: "Alpha")
        try account.setUseElevenLabs(true)
        account.revokeConsent()
        #expect(settings.load().provider == .local)
        #expect(settings.load().elevenConsent == nil)
        #expect(!account.isReady)
    }

    @Test func newKeyCannotSilentlyResumeAnOldCloudPreference() async throws {
        let (account, _, _, settings) = make([voicesPage, modelsPage])
        account.selectVoice(id: "synthetic", name: "Bella")
        account.grantConsent()
        var saved = settings.load()
        saved.provider = .elevenLabs
        settings.save(saved)
        _ = try await account.connect(key: fakeKey)
        #expect(account.effectiveProvider == .local)
        #expect(settings.load().elevenVoiceName == "Bella")
    }

    @Test func removingTheKeyDeletesItAndTurnsCloudSpeechOff() async throws {
        let (account, _, secrets, settings) = make([voicesPage, modelsPage])
        _ = try await account.connect(key: fakeKey)
        account.grantConsent(); account.selectVoice(id: "a1", name: "Alpha")
        try account.setUseElevenLabs(true)
        try account.removeKey()
        #expect(secrets.read(ElevenLabsAccount.secretName) == nil)
        #expect(settings.load().provider == .local)
        #expect(settings.load().elevenConsent == nil)
        #expect(settings.load().elevenVoiceID == nil)
    }

    @Test func consentForAnOlderDisclosureIsNotEnough() async throws {
        let (account, _, _, settings) = make([voicesPage, modelsPage])
        _ = try await account.connect(key: fakeKey)
        var s = settings.load()
        s.elevenConsent = ElevenLabsConsent(disclosureVersion: ElevenLabsDisclosure.version - 1, grantedAt: Date())
        s.elevenVoiceID = "a1"
        s.provider = .elevenLabs
        settings.save(s)
        #expect(!account.isReady)
        #expect(account.effectiveProvider == .local)
    }

    @Test func testVoiceSendsOnlyTheFixedSampleSentence() async throws {
        let (account, transport, _, _) = make([voicesPage, modelsPage, .init(status: 200, body: Data([9]))])
        _ = try await account.connect(key: fakeKey)
        account.grantConsent(); account.selectVoice(id: "a1", name: "Alpha")
        let audio = try await account.sampleAudio()
        #expect(audio == Data([9]))
        #expect(bodyJSON(try #require(transport.requests.last))["text"] as? String == ElevenLabsDisclosure.sampleSentence)
    }

    @Test func previewingAnotherVoiceChangesNoSetting() async throws {
        let (account, transport, _, settings) = make([voicesPage, modelsPage, .init(status: 200, body: Data([9]))])
        _ = try await account.connect(key: fakeKey)
        account.grantConsent(); account.selectVoice(id: "a1", name: "Alpha")
        let before = settings.load()
        _ = try await account.sampleAudio(voiceID: "b2")
        let request = try #require(transport.requests.last)
        #expect(request.url?.path.hasSuffix("/b2") == true)
        #expect(bodyJSON(request)["text"] as? String == ElevenLabsDisclosure.sampleSentence)
        #expect(settings.load() == before)
        #expect(account.effectiveProvider == .local)
    }

    @Test func settingsDecodeWithDefaultsWhenFieldsAreMissing() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"provider":"elevenLabs"}"#.utf8))
        #expect(s.provider == .elevenLabs)
        #expect(s.selection == nil)
        #expect(s.elevenModelID == "eleven_multilingual_v2")
        #expect(s.elevenConsent == nil)
        #expect(AppSettings().provider == .local)
    }

    @Test func userDefaultsStoreRoundTrips() {
        let suite = "skydive-voice-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        var s = store.load()
        #expect(s == AppSettings())
        s.pollInterval = 2.5
        s.selection = WindowSelection(windowID: 42, pid: 7, bundleID: "com.example.app", appName: "Example", method: .accessibility)
        store.save(s)
        #expect(UserDefaultsSettingsStore(defaults: defaults).load() == s)
    }
}
