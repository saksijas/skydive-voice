import AppKit
import Foundation
import VoiceCore

/// The real macOS pieces behind the engine: Keychain, URLSession, ScreenCaptureKit, Vision, Accessibility, AVFoundation.
@MainActor public enum LiveEnvironment {
    public static func make(settings: SettingsStore, localSpeaker: LocalSpeechProvider) -> EngineEnvironment {
        let started = Date()
        return EngineEnvironment(
            settings: settings,
            secrets: KeychainSecretStore(),
            transport: URLSessionTransport(),
            makeSource: { selection in
                switch selection.method {
                case .accessibility: return AccessibilitySource(selection: selection)
                case .windowOCR: return SelectedWindowOCRSource(windowID: selection.windowID)
                }
            },
            localSpeaker: localSpeaker,
            makeCloudSpeaker: { ElevenLabsSpeechProvider(account: $0) },
            hasScreenRecording: { ScreenCapture.hasPermission },
            hasAccessibility: { AccessibilityReader.isTrusted },
            windowExists: { WindowList.info(id: $0.windowID)?.pid == $0.pid },
            clock: { Date().timeIntervalSince(started) })
    }
}
