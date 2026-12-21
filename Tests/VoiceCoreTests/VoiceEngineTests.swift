import Foundation
import Testing
@testable import VoiceCore

@MainActor final class ScriptedSource: TextSource {
    var current: [String] = []
    var snapshots = 0
    func snapshot() async throws -> [String] { snapshots += 1; return current }
}

/// An engine wired entirely to fakes: in-memory stores, scripted text, silent speakers, a mock transport.
@MainActor final class Rig {
    let transport = FakeTransport()
    let secrets = InMemorySecretStore()
    let settings = InMemorySettingsStore()
    let local = FakeSpeaker("local")
    let cloud = FakeSpeaker("elevenlabs")
    var sources: [UInt32: ScriptedSource] = [:]
    var openWindows: Set<UInt32> = [7, 8]
    var now = 0.0
    var screenRecording = true
    var accessibility = true
    lazy var engine = VoiceEngine(environment: EngineEnvironment(
        settings: settings, secrets: secrets, transport: transport,
        makeSource: { [unowned self] selection in self.source(selection.windowID) },
        localSpeaker: local,
        makeCloudSpeaker: { [unowned self] _ in self.cloud },
        hasScreenRecording: { [unowned self] in self.screenRecording },
        hasAccessibility: { [unowned self] in self.accessibility },
        windowExists: { [unowned self] in self.openWindows.contains($0.windowID) },
        clock: { [unowned self] in self.now }))

    func source(_ id: UInt32) -> ScriptedSource {
        if sources[id] == nil { sources[id] = ScriptedSource() }
        return sources[id]!
    }

    func window(_ id: UInt32 = 7, _ method: WatchMethod = .windowOCR) -> WindowSelection {
        WindowSelection(windowID: id, pid: 100, bundleID: "com.example.app", appName: "Example", method: method)
    }

    /// One poll, then wait for speech to finish, then advance the clock.
    func poll() async {
        await engine.tick()
        await engine.waitUntilQuiet()
        now += 1
    }
}

@MainActor @Suite struct VoiceEngineTests {
    @Test func withNoWindowSelectedReadingCannotStart() {
        let rig = Rig()
        #expect(rig.engine.selectionState == .none)
        #expect(!rig.engine.canStart)
        rig.engine.start(runLoop: false)
        #expect(!rig.engine.isReading)
    }

    @Test func selectingAWindowThenStartingSpeaksOnlyNewText() async {
        let rig = Rig()
        rig.engine.select(rig.window())
        #expect(rig.engine.selectionState == .ready)
        rig.engine.start(runLoop: false)
        rig.source(7).current = ["Old note that was already visible."]
        await rig.poll()
        rig.source(7).current = ["Old note that was already visible.", "Click the blue button next."]
        await rig.poll(); await rig.poll(); await rig.poll(); await rig.poll()
        #expect(rig.local.spoken == ["Click the blue button next."])
    }

    @Test func aSelectionWithoutItsPermissionIsNotReady() {
        let rig = Rig()
        rig.screenRecording = false
        rig.engine.select(rig.window(7, .windowOCR))
        #expect(rig.engine.selectionState == .needsPermission(.screenRecording))
        #expect(!rig.engine.canStart)
        rig.accessibility = false
        rig.engine.select(rig.window(7, .accessibility))
        #expect(rig.engine.selectionState == .needsPermission(.accessibility))
        #expect(rig.engine.selectionText.contains("Accessibility permission"))
    }

    @Test func switchingBetweenRecognitionAndAccessibilityKeepsOneSelection() {
        let rig = Rig()
        rig.engine.select(rig.window(7, .windowOCR))
        rig.engine.select(rig.window(7, .accessibility))
        #expect(rig.settings.load().selection == rig.window(7, .accessibility))
        rig.engine.clearSelection()
        #expect(rig.settings.load().selection == nil)
        #expect(rig.engine.selectionState == .none)
    }

    @Test func whenTheSelectedWindowClosesReadingStopsAndNoOtherWindowIsRead() async {
        let rig = Rig()
        rig.engine.select(rig.window(7))
        rig.engine.start(runLoop: false)
        await rig.poll()
        rig.openWindows = [8] // window 7 closed; another window of the same app is still open
        rig.source(8).current = ["Text in a different window that must never be read."]
        await rig.poll(); await rig.poll(); await rig.poll()
        #expect(!rig.engine.isReading)
        #expect(rig.engine.selectionState == .windowGone)
        #expect(rig.source(8).snapshots == 0)
        #expect(rig.local.spoken.isEmpty)
        #expect(rig.engine.overallStatus.contains("no longer open"))
        #expect(!rig.engine.canStart)
    }

    @Test func choosingADifferentWindowStartsFromAFreshBaseline() async {
        let rig = Rig()
        rig.engine.select(rig.window(7))
        rig.engine.start(runLoop: false)
        await rig.poll()
        rig.source(8).current = ["Already visible in the second window."]
        rig.engine.select(rig.window(8))
        await rig.poll(); await rig.poll(); await rig.poll(); await rig.poll()
        #expect(rig.local.spoken.isEmpty)
        #expect(rig.source(8).snapshots > 0)
    }

    @Test func clearingTheSelectionWhileReadingStopsReading() async {
        let rig = Rig()
        rig.engine.select(rig.window())
        rig.engine.start(runLoop: false)
        rig.engine.clearSelection()
        #expect(!rig.engine.isReading)
    }

    @Test func explicitSpeakCommandIsSpokenAndRepeatsAreDropped() async {
        let rig = Rig()
        let first = rig.engine.handle(InboxRequest(cmd: .speak, text: "## Done\n\nThe **build** passed.", source: "cli"))
        let second = rig.engine.handle(InboxRequest(cmd: .speak, text: "## Done\n\nThe **build** passed.", source: "cli"))
        #expect(first == InboxReply(ok: true, status: "queued"))
        #expect(second.status == "duplicate")
        await rig.engine.waitUntilQuiet()
        #expect(rig.local.spoken == ["Done", "The build passed."])
    }

    @Test func textAlreadyReadFromTheWindowIsNotRepeatedWhenPushed() async {
        let rig = Rig()
        rig.engine.select(rig.window())
        rig.engine.start(runLoop: false)
        await rig.poll()
        rig.source(7).current = ["The migration finished without errors."]
        await rig.poll(); await rig.poll(); await rig.poll(); await rig.poll()
        _ = rig.engine.handle(InboxRequest(cmd: .speak, text: "The migration finished without errors. Next I will run the tests.", source: "cli"))
        await rig.engine.waitUntilQuiet()
        #expect(rig.local.spoken == ["The migration finished without errors.", "Next I will run the tests."])
    }

    @Test func stopSpeechKeepsReadingOnAndStopTurnsItOff() async {
        let rig = Rig()
        rig.engine.select(rig.window())
        rig.engine.start(runLoop: false)
        rig.local.holdOpen = true
        _ = rig.engine.handle(InboxRequest(cmd: .speak, text: "First sentence here. Second sentence here.", source: "cli"))
        while rig.local.spoken.isEmpty { await Task.yield() }
        rig.engine.stopSpeech()
        await rig.engine.waitUntilQuiet()
        #expect(rig.engine.isReading)
        #expect(rig.local.spoken.count == 1)
        rig.engine.stop()
        #expect(!rig.engine.isReading)
    }

    /// An engine on a scripted mock of the ElevenLabs API, sharing the rig's fake stores and speakers.
    /// What one `connectElevenLabs` call consumes: a voices page, then the model list.
    private var connectReplies: [FakeTransport.Reply] {
        [FakeTransport.json(200, #"{"voices":[{"voice_id":"a1","name":"Alpha"},{"voice_id":"b2","name":"Beta"}],"has_more":false}"#),
         FakeTransport.json(200, #"[{"model_id":"eleven_multilingual_v2","name":"Multilingual v2","can_do_text_to_speech":true}]"#)]
    }

    private func cloudEngine(_ rig: Rig, extra: [FakeTransport.Reply] = []) -> (VoiceEngine, FakeTransport) {
        let mock = FakeTransport(connectReplies + extra)
        let engine = VoiceEngine(environment: EngineEnvironment(
            settings: rig.settings, secrets: rig.secrets, transport: mock,
            makeSource: { _ in ScriptedSource() }, localSpeaker: rig.local, makeCloudSpeaker: { _ in rig.cloud },
            hasScreenRecording: { true }, hasAccessibility: { true }, windowExists: { _ in true }, clock: { 0 }))
        return (engine, mock)
    }

    @Test func connectingAgreeingAndChoosingAVoiceNeverTurnsCloudSpeechOn() async throws {
        let rig = Rig()
        let (engine, mock) = cloudEngine(rig)
        #expect(engine.cloudVoiceState == .notConnected)
        #expect(engine.elevenLabsSummary == "Not connected")
        #expect(!engine.elevenConnected)
        try await engine.connectElevenLabs(key: fakeKey)
        #expect(engine.cloudVoices.map(\.name) == ["Alpha", "Beta"])
        #expect(engine.cloudVoiceState == .needsConsent)
        engine.grantElevenLabsConsent()
        #expect(engine.elevenConnected)
        #expect(engine.cloudVoiceState == .needsVoice)
        engine.chooseElevenLabsVoice(id: "b2", name: "Beta")
        // Key stored, disclosure agreed, voice chosen: still off until the user turns it on.
        #expect(engine.cloudVoiceState == .off)
        #expect(engine.elevenLabsSummary == "Off · Beta")
        #expect(rig.settings.load().provider == .local)
        #expect(engine.voiceName == "macOS voice (on this Mac)")
        _ = engine.handle(InboxRequest(cmd: .speak, text: "Stays on this Mac.", source: "cli"))
        await engine.waitUntilQuiet()
        #expect(rig.local.spoken == ["Stays on this Mac."])
        #expect(rig.cloud.spoken.isEmpty)
        #expect(mock.requests.allSatisfy { $0.httpBody == nil }) // setup sent the key only, never any text
    }

    @Test func previewingAVoiceDoesNotTurnCloudSpeechOn() async throws {
        let rig = Rig()
        let (engine, mock) = cloudEngine(rig, extra: [.init(status: 200, body: Data([9]))])
        try await engine.connectElevenLabs(key: fakeKey)
        engine.grantElevenLabsConsent()
        engine.chooseElevenLabsVoice(id: "a1", name: "Alpha")
        _ = try await engine.account.sampleAudio()
        #expect(bodyJSON(try #require(mock.requests.last))["text"] as? String == ElevenLabsDisclosure.sampleSentence)
        #expect(engine.cloudVoiceState == .off)
        #expect(rig.settings.load().provider == .local)
    }

    @Test func cloudSpeechTurnsOnOnlyByTheExplicitSwitchAndOffAgain() async throws {
        let rig = Rig()
        let (engine, _) = cloudEngine(rig, extra: connectReplies) // this test connects twice
        try await engine.connectElevenLabs(key: fakeKey)
        engine.grantElevenLabsConsent()
        engine.chooseElevenLabsVoice(id: "b2", name: "Beta")
        try engine.setUseElevenLabs(true)
        #expect(engine.cloudVoiceState == .on)
        #expect(engine.elevenLabsSummary == "On · Beta")
        #expect(engine.voiceName == "ElevenLabs · Beta (cloud)")
        _ = engine.handle(InboxRequest(cmd: .speak, text: "Cloud please.", source: "cli"))
        await engine.waitUntilQuiet()
        #expect(rig.cloud.spoken == ["Cloud please."])
        try engine.setUseElevenLabs(false)
        #expect(engine.cloudVoiceState == .off)
        // Connecting again with a key (for example a replacement key) must not switch it back on.
        try await engine.connectElevenLabs(key: fakeKey)
        #expect(engine.cloudVoiceState == .off)
        try engine.removeElevenLabsKey()
        #expect(engine.cloudVoiceState == .notConnected)
        #expect(rig.settings.load().provider == .local)
    }

    @Test func turningCloudSpeechOnIsRefusedUntilAVoiceIsChosen() async throws {
        let rig = Rig()
        let (engine, _) = cloudEngine(rig)
        try await engine.connectElevenLabs(key: fakeKey)
        engine.grantElevenLabsConsent()
        #expect(throws: ElevenLabsError.invalidVoiceID) { try engine.setUseElevenLabs(true) }
        #expect(engine.elevenLabsSummary == "Connected · no voice chosen")
        #expect(rig.settings.load().provider == .local)
    }

    @Test func theSwitchOnDisclosureSaysWhatIsSentAndThatLabelsAndOwnTextCanBeIncluded() {
        let text = ElevenLabsDisclosure.useConfirmation
        #expect(text.contains("sent"))
        #expect(text.contains("ElevenLabs"))
        #expect(text.contains("labels"))
        #expect(text.contains("your own"))
        #expect(!ElevenLabsDisclosure.text.contains("clipboard"))
        #expect(!ElevenLabsDisclosure.text.contains("hook"))
    }

    @Test func panelSummariesAreShortStateOnlyStrings() {
        let rig = Rig()
        #expect(rig.engine.selectionSummary == "")
        rig.engine.select(rig.window(7, .windowOCR))
        #expect(rig.engine.selectionSummary == "Example · OCR")
        rig.engine.select(rig.window(7, .accessibility))
        #expect(rig.engine.selectionSummary == "Example · Accessibility")
        rig.accessibility = false
        #expect(rig.engine.selectionSummary == "Example · needs Accessibility permission")
        rig.accessibility = true
        rig.openWindows = []
        #expect(rig.engine.selectionSummary == "Example · window closed")
    }

    @Test func withoutConsentTheMacVoiceIsUsedEvenIfAKeyAndVoiceExist() async throws {
        let rig = Rig()
        try rig.secrets.write(ElevenLabsAccount.secretName, value: fakeKey)
        rig.engine.account.selectVoice(id: "a1", name: "Alpha")
        #expect(rig.engine.voiceName == "macOS voice (on this Mac)")
        #expect(throws: ElevenLabsError.consentRequired) { try rig.engine.setUseElevenLabs(true) }
        rig.engine.grantElevenLabsConsent()
        try rig.engine.setUseElevenLabs(true)
        rig.engine.revokeElevenLabsConsent()
        _ = rig.engine.handle(InboxRequest(cmd: .speak, text: "Local again now.", source: "cli"))
        await rig.engine.waitUntilQuiet()
        #expect(rig.local.spoken == ["Local again now."])
        #expect(rig.cloud.spoken.isEmpty)
        #expect(rig.engine.cloudVoiceState == .needsConsent)
    }

    @Test func cloudFailureFallsBackToTheMacVoiceAndShowsTheError() async throws {
        let rig = Rig()
        try rig.secrets.write(ElevenLabsAccount.secretName, value: fakeKey)
        rig.engine.grantElevenLabsConsent()
        rig.engine.chooseElevenLabsVoice(id: "a1", name: "Alpha")
        try rig.engine.setUseElevenLabs(true)
        rig.cloud.failWith = ElevenLabsError.http(status: 429, message: "quota exceeded")
        _ = rig.engine.handle(InboxRequest(cmd: .speak, text: "Still spoken.", source: "cli"))
        await rig.engine.waitUntilQuiet()
        #expect(rig.local.spoken == ["Still spoken."])
        #expect(rig.engine.lastError?.contains("quota exceeded") == true)
    }

    @Test func statusCommandReportsStateWithoutAnyReplyText() async {
        let rig = Rig()
        rig.engine.select(rig.window())
        rig.engine.start(runLoop: false)
        _ = rig.engine.handle(InboxRequest(cmd: .speak, text: "Secret reply content.", source: "cli"))
        let status = rig.engine.handle(InboxRequest(cmd: .status)).status
        #expect(status.contains("reading=on"))
        #expect(!status.contains("Secret"))
    }
}
