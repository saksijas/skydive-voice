import Foundation
import Testing
@testable import VoiceCore

@Suite struct ElevenLabsClientTests {
    private func client(_ transport: FakeTransport, key: String? = fakeKey, consent: Bool = true) -> ElevenLabsClient {
        ElevenLabsClient(transport: transport, apiKey: { key }, hasConsent: { consent })
    }

    @Test func synthesizeWithoutConsentSendsNothing() async {
        let transport = FakeTransport()
        await #expect(throws: ElevenLabsError.consentRequired) {
            try await client(transport, consent: false).synthesize(text: "Hello", voiceID: "voice123", modelID: "eleven_multilingual_v2")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func synthesizeWithoutKeySendsNothing() async {
        let transport = FakeTransport()
        await #expect(throws: ElevenLabsError.missingKey) {
            try await client(transport, key: nil).synthesize(text: "Hello", voiceID: "voice123", modelID: "m")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func synthesizeSendsTheDocumentedRequest() async throws {
        let transport = FakeTransport([.init(status: 200, body: Data([1, 2, 3]))])
        let audio = try await client(transport).synthesize(text: "Hello there", voiceID: "voice123", modelID: "eleven_multilingual_v2")
        #expect(audio == Data([1, 2, 3]))
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.scheme == "https")
        #expect(request.url?.host == "api.elevenlabs.io")
        #expect(request.url?.path == "/v1/text-to-speech/voice123")
        #expect(queryItems(request)["output_format"] == "mp3_44100_128")
        #expect(request.value(forHTTPHeaderField: "xi-api-key") == fakeKey)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = bodyJSON(request)
        #expect(body["text"] as? String == "Hello there")
        #expect(body["model_id"] as? String == "eleven_multilingual_v2")
        #expect(Set(body.keys) == ["text", "model_id"])
    }

    @Test func voiceIDThatIsNotAPlainIdentifierIsRejectedBeforeAnyRequest() async {
        let transport = FakeTransport()
        await #expect(throws: ElevenLabsError.invalidVoiceID) {
            try await client(transport).synthesize(text: "Hello", voiceID: "../v1/user", modelID: "m")
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func keyWithWhitespaceOrControlCharactersIsRejectedBeforeAnyRequest() async {
        let transport = FakeTransport()
        await #expect(throws: ElevenLabsError.invalidKeyFormat) {
            try await client(transport, key: "abc\r\nX-Injected: 1").listVoices()
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func listVoicesFollowsPaginationAndSendsOnlyTheKey() async throws {
        let transport = FakeTransport([
            FakeTransport.json(200, #"{"voices":[{"voice_id":"a1","name":"Alpha","category":"premade","labels":{"accent":"british"}}],"has_more":true,"next_page_token":"tok2","total_count":2}"#),
            FakeTransport.json(200, #"{"voices":[{"voice_id":"b2","name":"Beta"}],"has_more":false,"total_count":2}"#),
        ])
        let voices = try await client(transport, consent: false).listVoices()
        #expect(voices.map(\.id) == ["a1", "b2"])
        #expect(voices[0].name == "Alpha")
        #expect(voices[0].category == "premade")
        try #require(transport.requests.count == 2)
        #expect(transport.requests[0].url?.path == "/v2/voices")
        #expect(transport.requests[0].httpMethod == "GET")
        #expect(transport.requests[0].httpBody == nil)
        #expect(queryItems(transport.requests[0])["page_size"] == "100")
        #expect(queryItems(transport.requests[0])["next_page_token"] == nil)
        #expect(queryItems(transport.requests[1])["next_page_token"] == "tok2")
        #expect(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "xi-api-key") == fakeKey })
    }

    @Test func listModelsKeepsOnlyTextToSpeechModels() async throws {
        let transport = FakeTransport([FakeTransport.json(200, #"""
        [{"model_id":"eleven_multilingual_v2","name":"Multilingual v2","can_do_text_to_speech":true,"maximum_text_length_per_request":10000},
         {"model_id":"eleven_english_sts_v2","name":"Speech to speech","can_do_text_to_speech":false}]
        """#)])
        let models = try await client(transport).listModels()
        #expect(models == [ElevenLabsModel(id: "eleven_multilingual_v2", name: "Multilingual v2", maxCharacters: 10000)])
        #expect(transport.requests.first?.url?.path == "/v1/models")
    }

    @Test func rejectedKeyBecomesUnauthorizedWithServerMessage() async {
        let transport = FakeTransport([FakeTransport.json(401, #"{"detail":{"status":"invalid_api_key","message":"Invalid API key"}}"#)])
        await #expect(throws: ElevenLabsError.unauthorized("Invalid API key")) {
            try await client(transport).listVoices()
        }
    }

    @Test func otherFailuresCarryStatusAndMessage() async {
        let transport = FakeTransport([FakeTransport.json(429, #"{"detail":"Too many requests"}"#)])
        await #expect(throws: ElevenLabsError.http(status: 429, message: "Too many requests")) {
            try await client(transport).synthesize(text: "Hi", voiceID: "voice123", modelID: "m")
        }
    }

    @Test func errorTextNeverContainsTheKey() async {
        let transport = FakeTransport([FakeTransport.json(400, #"{"detail":"bad key \#(fakeKey) supplied"}"#)])
        do {
            _ = try await client(transport).listVoices()
            Issue.record("expected an error")
        } catch {
            #expect(!"\(error)".contains(fakeKey))
            #expect(!error.localizedDescription.contains(fakeKey))
        }
    }

    @Test func emptyTextIsNotSent() async {
        let transport = FakeTransport()
        await #expect(throws: ElevenLabsError.emptyText) {
            try await client(transport).synthesize(text: "  \n ", voiceID: "voice123", modelID: "m")
        }
        #expect(transport.requests.isEmpty)
    }
}
