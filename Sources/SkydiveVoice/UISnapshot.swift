import AppKit
import SwiftUI
import VoiceCore
import VoiceMac

/// Development check for the host wiring: feeds made-up engine state through the same `publish` the app uses
/// and draws the Settings panel into PNG files. Nothing is shown on or captured from the screen, and the
/// engine runs on in-memory stores and a transport that refuses every request (no Keychain, no network).
@MainActor enum UISnapshot {
    @MainActor final class SilentSpeaker: SpeechProvider {
        let name = "Preview"
        var messages: [String] = []
        func speak(_ text: String) async throws { messages.append(text) }
        func stop() {}
    }

    struct OfflineTransport: HTTPTransport {
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.notConnectedToInternet) }
    }

    static func write(to directory: String) async -> Bool {
        _ = NSApplication.shared
        let settings = InMemorySettingsStore(), secrets = InMemorySecretStore()
        let local = SilentSpeaker()
        let sample = "The sample task is complete. All checks passed."
        var windowOpen = true
        let engine = VoiceEngine(environment: EngineEnvironment(
            settings: settings, secrets: secrets, transport: OfflineTransport(),
            makeSource: { _ in fatalError("the snapshot never reads a window") },
            localSpeaker: local, makeCloudSpeaker: { _ in SilentSpeaker() },
            hasScreenRecording: { true }, hasAccessibility: { true }, windowExists: { _ in windowOpen }, clock: { 0 }))

        var ok = true
        func shot(_ name: String, exerciseSend: Bool = false) {
            let model = VoicePanelModel()
            model.message.engine = engine
            model.setupAvailable = [.skydive, .elevenLabs]
            model.onReading = { _ in }; model.onStop = {}; model.onSetup = { _ in }
            AppController.publish(engine, into: model)
            print("\(name): status=\"\(model.status)\" voice=\"\(model.voiceName)\" window=\"\(model.connections[.skydive] ?? "")\" "
                  + "elevenLabs=\"\(model.connections[.elevenLabs] ?? "")\" elevenConnected=\(model.elevenConnected) canStart=\(model.canStart)")
            // Light appearance on an opaque background, so the file is readable whatever the system appearance is.
            let view = NSHostingView(rootView: VoicePanel(model: model).background(Color.white).environment(\.colorScheme, .light))
            view.appearance = NSAppearance(named: .aqua)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            if exerciseSend {
                model.message.focus()
                guard let editor = window.firstResponder as? NSTextView else { ok = false; return }
                editor.insertText(sample, replacementRange: NSRange(location: 0, length: 0))
                view.layoutSubtreeIfNeeded()
            }
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { ok = false; return }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
            do { try bitmap.representation(using: .png, properties: [:])?.write(to: url) } catch { ok = false }
            if exerciseSend {
                guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: 0, windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                    isARepeat: false, keyCode: 36), window.performKeyEquivalent(with: event) else { ok = false; return }
            }
        }

        shot("1-nothing-configured", exerciseSend: true)
        await engine.waitUntilQuiet()
        guard local.messages == [sample], !engine.isReading else { return false }
        engine.select(WindowSelection(windowID: 1, pid: 1, bundleID: "com.example.app", appName: "Example", method: .windowOCR))
        try? secrets.write(ElevenLabsAccount.secretName, value: "made_up_key_for_snapshot")
        engine.grantElevenLabsConsent()
        engine.chooseElevenLabsVoice(id: "b2", name: "Beta")
        shot("2-window-chosen-voice-saved-cloud-off")
        try? engine.setUseElevenLabs(true)
        shot("3-cloud-on")
        windowOpen = false
        shot("4-window-closed")
        return ok
    }
}
