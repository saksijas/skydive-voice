import AVFoundation
import Foundation
import VoiceCore

public struct LocalVoice: Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var language: String
}

/// On-device speech with AVSpeechSynthesizer. Nothing leaves the Mac.
@MainActor public final class LocalSpeechProvider: NSObject, SpeechProvider, AVSpeechSynthesizerDelegate {
    public let name = "local"
    public var voiceID: String?
    /// 0...1, AVSpeechUtterance scale (0.5 is the system default rate).
    public var rate: Double = 0.5
    public var volume: Float = 1

    private let synthesizer = AVSpeechSynthesizer()
    private var continuation: CheckedContinuation<Void, Never>?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public static func voices() -> [LocalVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .map { LocalVoice(id: $0.identifier, name: $0.name, language: $0.language) }
            .sorted { ($0.language, $0.name) < ($1.language, $1.name) }
    }

    public func speak(_ text: String) async throws {
        finish() // never leave an earlier caller waiting
        let utterance = AVSpeechUtterance(string: text)
        if let voiceID, let voice = AVSpeechSynthesisVoice(identifier: voiceID) { utterance.voice = voice }
        utterance.rate = Float(min(max(rate, 0), 1))
        utterance.volume = volume
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            continuation = c
            synthesizer.speak(utterance)
        }
    }

    public func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        finish()
    }

    private func finish() {
        let c = continuation
        continuation = nil
        c?.resume()
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finish() }
    }
}

public enum AudioPlaybackError: Error, LocalizedError {
    case undecodable(String)
    public var errorDescription: String? {
        switch self { case .undecodable(let why): return "The audio could not be played: \(why)" }
    }
}

/// Plays audio bytes (MP3 from ElevenLabs, WAV in tests) and returns when playback ends.
@MainActor public final class AudioDataPlayer: NSObject, AVAudioPlayerDelegate {
    public var volume: Float = 1
    private var player: AVAudioPlayer?
    private var continuation: CheckedContinuation<Void, Never>?

    public func play(_ data: Data) async throws {
        stop()
        let player: AVAudioPlayer
        do { player = try AVAudioPlayer(data: data) } catch { throw AudioPlaybackError.undecodable(error.localizedDescription) }
        player.delegate = self
        player.volume = volume
        guard player.prepareToPlay() else { throw AudioPlaybackError.undecodable("unsupported format") }
        self.player = player
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            continuation = c
            if !player.play() { finish() }
        }
    }

    public func stop() {
        player?.stop()
        finish()
    }

    private func finish() {
        player = nil
        let c = continuation
        continuation = nil
        c?.resume()
    }

    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.finish() }
    }

    public nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor in self.finish() }
    }
}

/// Cloud speech: sends the text to ElevenLabs (only when the account allows it) and plays the result.
@MainActor public final class ElevenLabsSpeechProvider: SpeechProvider {
    public let name = "elevenlabs"
    private let account: ElevenLabsAccount
    private let player: AudioDataPlayer
    private var request: Task<Data, Error>?
    private var generation = 0

    public init(account: ElevenLabsAccount, player: AudioDataPlayer? = nil) {
        self.account = account; self.player = player ?? AudioDataPlayer()
    }

    public func speak(_ text: String) async throws {
        generation += 1
        let mine = generation
        let account = UncheckedSendable(self.account)
        let task = Task { try await account.value.audio(for: text) }
        request = task
        let audio = try await task.value
        guard mine == generation else { return } // stopped while the request was in flight
        try await player.play(audio)
    }

    public func stop() {
        generation += 1
        request?.cancel()
        player.stop()
    }
}

struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// A short sine tone as WAV bytes, for tests and mock ElevenLabs replies.
public enum SyntheticAudio {
    public static func wav(seconds: Double, frequency: Double = 440, sampleRate: Int = 22_050) -> Data {
        let count = Int(seconds * Double(sampleRate))
        var samples = Data(capacity: count * 2)
        for i in 0..<count {
            let value = Int16(sin(2 * .pi * frequency * Double(i) / Double(sampleRate)) * 8000)
            withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
        }
        var data = Data()
        func append32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append32(UInt32(36 + samples.count))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append32(16); append16(1); append16(1)
        append32(UInt32(sampleRate)); append32(UInt32(sampleRate * 2)); append16(2); append16(16)
        data.append(contentsOf: Array("data".utf8)); append32(UInt32(samples.count))
        data.append(samples)
        return data
    }
}
