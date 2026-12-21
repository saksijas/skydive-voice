import AppKit
import Foundation
import VoiceCore

/// End-to-end check on this Mac using only a window this process draws itself.
/// It captures that one window by its window ID and reads this process's own accessibility tree.
/// It never captures the display, another app's window or another app's accessibility tree.
@MainActor public enum SelfTest {
    static let oldLine = "Earlier note that was already here."
    static let newLines = ["The self test reply has arrived.", "Second sentence of the reply."]

    public static func run(audible: Bool) async -> Bool {
        var allPassed = true
        func report(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
            if !ok { allPassed = false }
        }
        func close(_ texts: [String], _ expected: String) -> Bool {
            texts.contains { TextKey.similarity(TextKey.key($0), TextKey.key(expected)) > 0.9 }
        }

        print("permissions: screenRecording=\(ScreenCapture.hasPermission) accessibility=\(AccessibilityReader.isTrusted)")

        // A small window owned by this process, showing fixed synthetic sentences.
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Skydive Voice self-test"
        window.level = .floating
        let label = NSTextField(wrappingLabelWithString: oldLine)
        label.font = .systemFont(ofSize: 22)
        label.frame = NSRect(x: 20, y: 20, width: 600, height: 180)
        window.contentView?.addSubview(label)
        window.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 800_000_000)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil) }

        // 1. Capture only that window and recognize its text on-device.
        let windowID = CGWindowID(window.windowNumber)
        let started = Date()
        do {
            let image = try await ScreenCapture.captureWindow(id: windowID)
            let paragraphs = LayoutGrouping.paragraphs(from: try TextRecognizer.recognize(image))
            report("capture own window + on-device OCR", close(paragraphs, oldLine),
                   String(format: "first recognition took %.1fs", Date().timeIntervalSince(started)))
        } catch {
            report("capture own window + on-device OCR", false, error.localizedDescription)
        }

        // 2. Full pipeline through the engine: baseline, new reply, settle, dedup, speech.
        final class OwnWindowSource: TextSource {
            let id: CGWindowID
            init(id: CGWindowID) { self.id = id }
            func snapshot() async throws -> [String] {
                LayoutGrouping.paragraphs(from: try TextRecognizer.recognize(try await ScreenCapture.captureWindow(id: id)))
            }
        }
        final class Recorder: SpeechProvider {
            let name = "recorder"
            let inner: LocalSpeechProvider
            var spoken: [String] = []
            init(_ inner: LocalSpeechProvider) { self.inner = inner }
            func speak(_ text: String) async throws { spoken.append(text); try await inner.speak(text) }
            func stop() { inner.stop() }
        }
        let speaker = LocalSpeechProvider()
        speaker.volume = audible ? 1 : 0
        let recorder = Recorder(speaker)
        let settings = InMemorySettingsStore()
        let clockStart = Date()
        let selection = WindowSelection(windowID: windowID, pid: getpid(), bundleID: nil, appName: "Self-test", method: .windowOCR)
        let environment = EngineEnvironment(
            settings: settings, secrets: InMemorySecretStore(), transport: URLSessionTransport(),
            makeSource: { _ in OwnWindowSource(id: windowID) },
            localSpeaker: recorder, makeCloudSpeaker: { _ in recorder },
            hasScreenRecording: { true }, hasAccessibility: { true },
            windowExists: { WindowList.info(id: $0.windowID)?.pid == $0.pid },
            clock: { Date().timeIntervalSince(clockStart) })
        let engine = VoiceEngine(environment: environment)
        engine.select(selection)
        engine.start(runLoop: false)
        await engine.tick() // baseline: the old line is visible and must not be read
        label.stringValue = oldLine + "\n\n" + newLines[0]
        window.displayIfNeeded()
        for _ in 0..<3 { try? await Task.sleep(nanoseconds: 500_000_000); await engine.tick() }
        label.stringValue = oldLine + "\n\n" + newLines.joined(separator: " ")
        window.displayIfNeeded()
        for _ in 0..<8 { try? await Task.sleep(nanoseconds: 500_000_000); await engine.tick() }
        await engine.waitUntilQuiet()
        let spokenAll = recorder.spoken.joined(separator: " ")
        report("new reply is detected and spoken", close([spokenAll], newLines.joined(separator: " ")), "\(recorder.spoken.count) utterance(s)")
        report("text visible before start is not spoken", !TextKey.key(spokenAll).contains(TextKey.key(oldLine)))
        let before = recorder.spoken.count
        for _ in 0..<4 { try? await Task.sleep(nanoseconds: 400_000_000); await engine.tick() }
        await engine.waitUntilQuiet()
        report("unchanged text is not spoken again", recorder.spoken.count == before)
        engine.stop()

        // 3. Accessibility read of this process's own window, found by its window ID and frame.
        if AccessibilityReader.isTrusted, let info = WindowList.info(id: windowID) {
            let paragraphs = (try? AccessibilityReader.paragraphs(pid: getpid(), windowFrame: info.frame)) ?? []
            report("Accessibility read of own window", paragraphs.contains { TextKey.key($0).contains(TextKey.key(newLines[0])) })
        } else {
            print("SKIP  Accessibility read of own window  (no Accessibility permission for this process)")
        }

        // 4. Closing the selected window stops reading; nothing else is read in its place.
        engine.start(runLoop: false)
        window.orderOut(nil)
        window.close()
        try? await Task.sleep(nanoseconds: 600_000_000)
        await engine.tick()
        report("closing the selected window stops reading", !engine.isReading && engine.selectionState == .windowGone)

        print(allPassed ? "SELF-TEST PASSED" : "SELF-TEST FAILED")
        return allPassed
    }
}
