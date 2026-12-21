import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceMac

// Audio tests run at volume 0: they exercise the real synthesizer and player without making sound.
@MainActor @Suite(.serialized) struct SpeechTests {
    @Test func localSpeechSpeaksAndReturnsWhenFinished() async throws {
        let speaker = LocalSpeechProvider()
        speaker.volume = 0
        let started = Date()
        try await speaker.speak("Test.")
        #expect(Date().timeIntervalSince(started) < 15)
    }

    @Test func stoppingLocalSpeechEndsItEarly() async throws {
        let speaker = LocalSpeechProvider()
        speaker.volume = 0
        let long = Array(repeating: "This is a long sentence that takes a while to say.", count: 30).joined(separator: " ")
        let started = Date()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            speaker.stop()
        }
        try await speaker.speak(long)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test func audioPlayerPlaysAudioDataToTheEnd() async throws {
        let player = AudioDataPlayer()
        player.volume = 0
        try await player.play(SyntheticAudio.wav(seconds: 0.3))
    }

    @Test func audioPlayerRejectsDataThatIsNotAudio() async {
        let player = AudioDataPlayer()
        await #expect(throws: AudioPlaybackError.self) { try await player.play(Data("not audio".utf8)) }
    }

    @Test func localVoicesAreAvailableOnThisMac() {
        #expect(!LocalSpeechProvider.voices().isEmpty)
    }
}

@Suite struct KeychainTests {
    // Opt-in (SKYDIVE_VOICE_KEYCHAIN_TEST=1): writes a dummy value under a throwaway service name
    // in the login keychain and deletes it again. Never touches the app's real item.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKYDIVE_VOICE_KEYCHAIN_TEST"] == "1"))
    func keychainStoresReadsUpdatesAndDeletes() throws {
        let store = KeychainSecretStore(service: "skydive-voice-tests-\(UUID().uuidString)")
        defer { try? store.delete("item") }
        #expect(store.read("item") == nil)
        try store.write("item", value: "dummy-value-1")
        #expect(store.read("item") == "dummy-value-1")
        try store.write("item", value: "dummy-value-2")
        #expect(store.read("item") == "dummy-value-2")
        try store.delete("item")
        #expect(store.read("item") == nil)
    }
}
