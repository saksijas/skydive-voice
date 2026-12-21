import AppKit
import Testing
import VoiceCore
@testable import VoiceMac

private struct NoNetwork: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        Issue.record("Unexpected network attempt")
        throw URLError(.notConnectedToInternet)
    }
}

@MainActor final class SilentRecorder: SpeechProvider {
    let name = "Mock"
    var messages: [String] = []
    func speak(_ text: String) async throws { messages.append(text) }
    func stop() {}
}

@MainActor final class MessageFixture {
    let local = SilentRecorder()
    let cloud = SilentRecorder()
    let engine: VoiceEngine
    let view: DirectMessageView
    let window: NSWindow

    init(secrets: SecretStore = InMemorySecretStore()) {
        _ = NSApplication.shared
        engine = VoiceEngine(environment: EngineEnvironment(
            settings: InMemorySettingsStore(), secrets: secrets, transport: NoNetwork(),
            makeSource: { _ in fatalError("Direct messages must not open a source") },
            localSpeaker: local, makeCloudSpeaker: { [cloud] _ in cloud },
            hasScreenRecording: { Issue.record("Unexpected capture check"); return false },
            hasAccessibility: { Issue.record("Unexpected accessibility check"); return false },
            windowExists: { _ in Issue.record("Unexpected window lookup"); return false }, clock: { 0 }))
        view = DirectMessageView()
        view.engine = engine
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 404, height: 116),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        view.focus()
    }

    func type(_ text: String) {
        view.editor.insertText(text, replacementRange: NSRange(location: 0, length: view.editor.string.utf16.count))
    }
}

@Suite @MainActor struct DirectMessageTests {
    @Test func explicitButtonUsesLocalWithoutWindowAndSuppressesDuplicates() async {
        let f = MessageFixture()
        let before = f.engine.settings
        #expect(f.window.firstResponder === f.view.editor)
        #expect(f.view.editor.frame.width > 300)
        #expect(f.view.editor.frame.height >= 60)
        f.type("  \n")
        #expect(!f.view.send.isEnabled)
        f.type("Synthetic **update**.\nSecond line.")
        #expect(f.view.send.isEnabled)
        #expect(f.local.messages.isEmpty)
        f.view.send.performClick(nil)
        await f.engine.waitUntilQuiet()
        // The speech chunker joins short sentences with a space.
        #expect(f.local.messages == ["Synthetic update. Second line."])
        #expect(f.view.editor.string.isEmpty)
        #expect(!f.view.send.isEnabled)
        f.type("Synthetic **update**.\nSecond line.")
        f.view.send.performClick(nil)
        await f.engine.waitUntilQuiet()
        #expect(f.local.messages.count == 1)
        #expect(f.view.feedback.stringValue.contains("Already"))
        #expect(f.cloud.messages.isEmpty)
        #expect(!f.engine.isReading)
        #expect(f.engine.settings == before)
    }

    @Test func shortcutPreservesSelectedBellaAndDormantWindow() async throws {
        let f = MessageFixture()
        try f.engine.environment.secrets.write(ElevenLabsAccount.secretName, value: "synthetic")
        f.engine.grantElevenLabsConsent()
        f.engine.chooseElevenLabsVoice(id: "example-bella", name: "Bella")
        try f.engine.setUseElevenLabs(true)
        f.engine.select(WindowSelection(windowID: 8, pid: 9, bundleID: nil, appName: "Example", method: .windowOCR))
        let before = f.engine.settings
        f.type("A synthetic reply.")
        let shortcut = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        #expect(f.window.performKeyEquivalent(with: shortcut))
        await f.engine.waitUntilQuiet()
        #expect(f.local.messages.isEmpty)
        #expect(f.cloud.messages == ["A synthetic reply."])
        #expect(f.engine.voiceName.contains("Bella"))
        #expect(!f.engine.isReading)
        #expect(f.engine.settings == before)
    }

    @Test func draftCanBeDiscardedWithoutSendingOrEnablingCloud() async {
        let f = MessageFixture()
        f.engine.chooseElevenLabsVoice(id: "example-bella", name: "Bella")
        let before = f.engine.settings
        f.type("Discard this draft.")
        f.view.reset()
        #expect(f.view.editor.string.isEmpty)
        f.type("Local message.")
        f.view.send.performClick(nil)
        await f.engine.waitUntilQuiet()
        #expect(f.cloud.messages.isEmpty)
        #expect(f.local.messages == ["Local message."])
        #expect(f.engine.settings == before)
    }
}
