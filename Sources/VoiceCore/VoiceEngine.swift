import Combine
import Foundation

public enum PermissionKind: String, Sendable { case screenRecording, accessibility }

public enum SelectionState: Equatable, Sendable {
    case none
    case ready
    case needsPermission(PermissionKind)
    /// The chosen window was closed. Reading stops; no other window is read instead.
    case windowGone
}

public enum CloudVoiceState: Equatable, Sendable {
    case locked, unlocking, unavailable
    case notConnected   // no key stored
    case needsConsent   // key stored, disclosure not agreed to
    case needsVoice     // key and consent, no voice chosen
    case off            // ready, but the macOS voice is in use
    case on             // spoken text is sent to ElevenLabs
}

/// Everything the engine needs from the outside world. The app supplies the real macOS pieces;
/// tests supply fakes, so no test touches the screen, the network or the Keychain.
@MainActor public struct EngineEnvironment {
    public var settings: SettingsStore
    public var secrets: SecretStore
    public var transport: HTTPTransport
    public var makeSource: (WindowSelection) -> TextSource
    public var localSpeaker: SpeechProvider
    public var makeCloudSpeaker: (ElevenLabsAccount) -> SpeechProvider
    public var hasScreenRecording: () -> Bool
    public var hasAccessibility: () -> Bool
    /// True while the selected window is still open and owned by the same process.
    public var windowExists: (WindowSelection) -> Bool
    public var clock: () -> Double

    public init(settings: SettingsStore, secrets: SecretStore, transport: HTTPTransport,
                makeSource: @escaping (WindowSelection) -> TextSource, localSpeaker: SpeechProvider,
                makeCloudSpeaker: @escaping (ElevenLabsAccount) -> SpeechProvider,
                hasScreenRecording: @escaping () -> Bool, hasAccessibility: @escaping () -> Bool,
                windowExists: @escaping (WindowSelection) -> Bool, clock: @escaping () -> Double) {
        self.settings = settings; self.secrets = secrets; self.transport = transport
        self.makeSource = makeSource; self.localSpeaker = localSpeaker; self.makeCloudSpeaker = makeCloudSpeaker
        self.hasScreenRecording = hasScreenRecording; self.hasAccessibility = hasAccessibility
        self.windowExists = windowExists; self.clock = clock
    }
}

/// The app without its windows: the one selected window, the reading switch, deduplication and speech.
/// The host observes it and calls its methods; nothing here draws anything.
@MainActor public final class VoiceEngine: ObservableObject {
    nonisolated public static let windowGoneMessage = "The selected window is no longer open. Choose a window again in Settings."

    public let environment: EngineEnvironment
    public let account: ElevenLabsAccount

    @Published public private(set) var isReading = false
    @Published public private(set) var isSpeaking = false
    @Published public private(set) var lastError: String?
    /// Voices and models loaded from ElevenLabs after connecting (empty until then).
    @Published public private(set) var cloudVoices: [ElevenLabsVoice] = []
    @Published public private(set) var cloudModels: [ElevenLabsModel] = []
    /// Called after any state change, for hosts that mirror state into their own model.
    public var onChange: (() -> Void)?

    private var queue: SpeechQueue!
    private var cloudSpeaker: SpeechProvider?
    private var pipeline: (selection: WindowSelection, pipeline: WatchPipeline)?
    private var ledger = SpokenLedger()
    private var pushDeduper = PushDeduper()
    private var loop: Task<Void, Never>?

    public init(environment: EngineEnvironment) {
        self.environment = environment
        self.account = ElevenLabsAccount(transport: environment.transport, secrets: environment.secrets, settings: environment.settings)
        self.queue = SpeechQueue(primary: { [unowned self] in self.currentSpeaker() }, fallback: environment.localSpeaker)
        queue.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .started: self.isSpeaking = true
            case .failed(let message): self.lastError = message
            case .idle: self.isSpeaking = false
            }
            self.changed()
        }
    }

    public var settings: AppSettings { environment.settings.load() }

    public func updateSettings(_ change: (inout AppSettings) -> Void) {
        var s = settings
        change(&s)
        environment.settings.save(s)
        if isReading && !canStart { stop() }
        changed()
    }

    private func changed() {
        objectWillChange.send()
        onChange?()
    }

    // MARK: - The selected window

    public var selectionState: SelectionState {
        guard let selection = settings.selection else { return .none }
        switch selection.method {
        case .windowOCR: if !environment.hasScreenRecording() { return .needsPermission(.screenRecording) }
        case .accessibility: if !environment.hasAccessibility() { return .needsPermission(.accessibility) }
        }
        return environment.windowExists(selection) ? .ready : .windowGone
    }

    /// Chooses the one window to read. Replaces any earlier choice.
    public func select(_ selection: WindowSelection) {
        lastError = nil
        updateSettings { $0.selection = selection }
    }

    public func clearSelection() {
        updateSettings { $0.selection = nil }
    }

    // MARK: - Reading switch

    public var canStart: Bool { selectionState == .ready }

    /// `runLoop: false` lets tests drive polling with `tick()`.
    public func start(runLoop: Bool = true) {
        guard canStart, !isReading else { return }
        isReading = true
        lastError = nil
        pipeline = nil // fresh baseline: what is visible now is not read
        if runLoop {
            loop = Task { @MainActor [weak self] in
                while let self, self.isReading, !Task.isCancelled {
                    await self.tick()
                    try? await Task.sleep(nanoseconds: UInt64(self.settings.pollInterval * 1_000_000_000))
                }
            }
        }
        changed()
    }

    /// Turns reading off and silences everything queued.
    public func stop() {
        isReading = false
        loop?.cancel()
        loop = nil
        pipeline = nil
        queue.stopAll()
        changed()
    }

    /// Silences the current and queued speech; reading stays on.
    public func stopSpeech() {
        queue.stopAll()
    }

    public func waitUntilQuiet() async { await queue.waitUntilIdle() }

    /// One poll of the selected window. If that window is gone, reading stops: nothing else is read in its place.
    public func tick() async {
        guard isReading else { return }
        let s = settings
        guard let selection = s.selection, selectionState == .ready else {
            let gone = selectionState == .windowGone
            stop()
            if gone { lastError = Self.windowGoneMessage; changed() }
            return
        }
        if pipeline?.selection != selection {
            let made = WatchPipeline(source: environment.makeSource(selection), config: s.trackerConfig, clock: environment.clock) { [weak self] sentence in
                self?.deliver([sentence], source: "window")
            }
            pipeline = (selection, made)
        }
        guard let current = pipeline?.pipeline else { return }
        await current.step()
        if let error = current.lastError, error != lastError {
            lastError = error
            changed()
        }
    }

    private func deliver(_ sentences: [String], source: String) {
        let fresh = ledger.filterNew(sentences, source: source, at: environment.clock())
        guard !fresh.isEmpty else { return }
        queue.enqueue(fresh.joined(separator: "\n"))
    }

    // MARK: - Local command socket (the `skydive-voice` command line tool)

    public func handle(_ request: InboxRequest) -> InboxReply {
        switch request.cmd {
        case .status:
            return InboxReply(ok: true, status: "reading=\(isReading ? "on" : "off") speaking=\(isSpeaking ? "yes" : "no") "
                              + "window=\(settings.selection == nil ? "none" : "selected") voice=\(account.effectiveProvider.rawValue) queued=\(queue.pendingCount)")
        case .stopSpeaking:
            stopSpeech()
            return InboxReply(ok: true, status: "stopped")
        case .speak:
            return InboxReply(ok: true, status: speak(text: request.text ?? "", source: request.source ?? "cli"))
        }
    }

    /// Speaks text the user handed over explicitly. Returns "queued", "duplicate", "nothing-new" or "empty".
    public func speak(text: String, source: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "empty" }
        guard pushDeduper.shouldSpeak(text, at: environment.clock()) else { return "duplicate" }
        let speakable = SpeechText.speakable(fromMarkdown: text, codeBlocks: settings.codeBlocks)
        let units = Segmenter.units(from: speakable.components(separatedBy: "\n"))
        let fresh = ledger.filterNew(units, source: "push:\(source)", at: environment.clock())
        guard !fresh.isEmpty else { return "nothing-new" }
        queue.enqueue(fresh.joined(separator: "\n"))
        return "queued"
    }

    // MARK: - Status text (never contains reply text)

    /// What is selected, which permission it needs and what it cannot do. Empty when nothing is selected.
    public var selectionText: String {
        guard let selection = settings.selection else { return "" }
        switch selectionState {
        case .none: return ""
        case .needsPermission(.screenRecording):
            return "\(selection.appName) window chosen. Needs Screen Recording permission (System Settings › Privacy & Security), then reopen the app."
        case .needsPermission(.accessibility):
            return "\(selection.appName) window chosen. Needs Accessibility permission (System Settings › Privacy & Security)."
        case .windowGone:
            return "The chosen \(selection.appName) window is closed. Choose a window again; no other window is read instead."
        case .ready:
            switch selection.method {
            case .windowOCR:
                return "Reading one \(selection.appName) window with text recognition on this Mac. Labels in that window are read too, and recognition can misread words."
            case .accessibility:
                return "Reading one \(selection.appName) window through Accessibility. All new text in that window is read, including your own messages."
            }
        }
    }

    /// Short state for the Settings row, for example "Example · OCR". Fixed disclosures are shown by the panel.
    public var selectionSummary: String {
        guard let selection = settings.selection else { return "" }
        switch selectionState {
        case .none: return ""
        case .needsPermission(.screenRecording): return "\(selection.appName) · needs Screen Recording permission"
        case .needsPermission(.accessibility): return "\(selection.appName) · needs Accessibility permission"
        case .windowGone: return "\(selection.appName) · window closed"
        case .ready: return "\(selection.appName) · \(selection.method == .windowOCR ? "OCR" : "Accessibility")"
        }
    }

    /// Short state for the Settings row: "Not connected", "Off · Beta", "On · Beta".
    public var elevenLabsSummary: String {
        let voice = settings.elevenVoiceName ?? "voice"
        switch cloudVoiceState {
        case .locked: return settings.elevenVoiceName.map { "Locked · \($0) saved" } ?? "Keychain not checked"
        case .unlocking: return "Waiting for Keychain"
        case .unavailable: return "Key unavailable · macOS voice"
        case .notConnected: return "Not connected"
        case .needsConsent: return "Key stored · disclosure not agreed"
        case .needsVoice: return "Connected · no voice chosen"
        case .off: return "Off · \(voice)"
        case .on: return "On · \(voice)"
        }
    }

    /// One line for the whole app.
    public var overallStatus: String {
        if let lastError { return lastError }
        if isSpeaking { return "Speaking." }
        if isReading { return "Waiting for a new reply." }
        switch selectionState {
        case .none: return "Ready for a message."
        case .needsPermission: return "The chosen window is waiting for a macOS permission."
        case .windowGone: return Self.windowGoneMessage
        case .ready: return "Ready for a message. Window reading is off."
        }
    }

    // MARK: - Voice

    private func currentSpeaker() -> SpeechProvider {
        guard account.effectiveProvider == .elevenLabs else { return environment.localSpeaker }
        if cloudSpeaker == nil { cloudSpeaker = environment.makeCloudSpeaker(account) }
        return cloudSpeaker ?? environment.localSpeaker
    }

    public var voiceName: String {
        guard account.effectiveProvider == .elevenLabs else { return "macOS voice (on this Mac)" }
        return "ElevenLabs · \(settings.elevenVoiceName ?? "voice") (cloud)"
    }

    public var hasSavedCloudSetup: Bool {
        settings.elevenVoiceID != nil || settings.elevenConsent != nil || settings.provider == .elevenLabs
    }

    public var cloudVoiceState: CloudVoiceState {
        switch account.keyAccess {
        case .unchecked: return .locked
        case .requesting: return .unlocking
        case .unavailable: return .unavailable
        case .missing: return .notConnected
        case .available: break
        }
        guard account.hasConsent else { return .needsConsent }
        guard account.hasVoice else { return .needsVoice }
        return settings.provider == .elevenLabs ? .on : .off
    }

    /// A key is stored and the current disclosure was agreed to: the next step is choosing a voice.
    public var elevenConnected: Bool { account.hasKey && account.hasConsent }

    /// Verifies and stores the key, then loads voices and models. Sends the key only.
    public func connectElevenLabs(key: String) async throws {
        let connection = try await account.connect(key: key)
        cloudVoices = connection.voices
        cloudModels = connection.models
        changed()
    }

    public func reloadElevenLabsVoices() async throws {
        let connection = try await account.refresh()
        cloudVoices = connection.voices
        cloudModels = connection.models
        changed()
    }

    /// Remembers which voice to use. Never turns cloud speech on: that takes `setUseElevenLabs(true)`.
    public func chooseElevenLabsVoice(id: String, name: String) {
        account.selectVoice(id: id, name: name)
        changed()
    }

    public func grantElevenLabsConsent() { account.grantConsent(); changed() }
    public func revokeElevenLabsConsent() { account.revokeConsent(); changed() }
    public func selectElevenLabsModel(id: String) { account.selectModel(id: id); changed() }
    public func setUseElevenLabs(_ on: Bool) throws { try account.setUseElevenLabs(on); changed() }
    public func removeElevenLabsKey() throws {
        try account.removeKey()
        cloudVoices = []; cloudModels = []
        changed()
    }
}
