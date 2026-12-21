import AppKit
import SwiftUI
import VoiceCore
import VoiceMac

/// Host wiring: owns the engine, the menu bar item with its menu, and the Settings window that shows the
/// panel from `UI/`. The panel only displays state and requests changes; decisions are made here or in the engine.
@MainActor final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private(set) var engine: VoiceEngine!
    private let panelModel = VoicePanelModel()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var inbox: InboxServer?
    private var refreshTimer: Timer?
    private lazy var dialogs = SetupDialogs(controller: self)
    private var signalSources: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine = CommandLineTool.makeEngine()
        engine.onChange = { [weak self] in self?.sync() }

        // The menu opens on either click and is rebuilt each time it opens (see `menuNeedsUpdate`).
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Skydive Voice")
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        panelModel.message.engine = engine
        panelModel.onReading = { [weak self] on in self?.setReading(on) }
        panelModel.onStop = { [weak self] in self?.engine.stopSpeech() }
        panelModel.onSetup = { [weak self] service in
            switch service {
            case .skydive: self?.dialogs.chooseWindow()
            case .elevenLabs: self?.dialogs.elevenLabs()
            }
        }
        panelModel.setupAvailable = [.skydive, .elevenLabs]

        // Quit cleanly (remove the socket, stop speech) when asked to terminate from outside.
        for number in [SIGTERM, SIGINT] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
        startInbox()
        // Permissions and the chosen window can change outside this app; re-read state regularly.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sync() }
        }
        if engine.settings.selection?.method == .windowOCR { warmUpRecognition() }
        if engine.settings.startReadingOnLaunch { engine.start() }
        sync()
        // First launch: nothing is chosen yet, so show Settings once instead of leaving only an icon.
        if engine.settings.selection == nil { showSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine?.stop()
        inbox?.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    /// Copies confirmed engine state into the panel's model. The panel never holds reply text.
    func sync() {
        guard let engine else { return }
        if let local = engine.environment.localSpeaker as? LocalSpeechProvider {
            local.voiceID = engine.settings.localVoiceID
            local.rate = engine.settings.localRate
        }
        Self.publish(engine, into: panelModel)
        statusItem?.button?.image = NSImage(systemSymbolName: engine.isReading ? "waveform.circle.fill" : "waveform",
                                            accessibilityDescription: engine.isReading ? "Skydive Voice, reading" : "Skydive Voice")
    }

    /// Everything the panel shows comes from here: short state strings only, no disclosures, no reply text.
    static func publish(_ engine: VoiceEngine, into model: VoicePanelModel) {
        func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<VoicePanelModel, T>, _ value: T) {
            if model[keyPath: keyPath] != value { model[keyPath: keyPath] = value }
        }
        set(\.isReading, engine.isReading)
        set(\.canStart, engine.canStart)
        set(\.status, engine.overallStatus)
        set(\.voiceName, engine.voiceName)
        set(\.needsUnlock, engine.cloudVoiceState == .unavailable || (engine.cloudVoiceState == .locked && engine.hasSavedCloudSetup))
        set(\.elevenConnected, engine.elevenConnected)
        set(\.connections, [.skydive: engine.selectionSummary, .elevenLabs: engine.elevenLabsSummary])
    }

    func warmUpRecognition() {
        Task { await OCRWarmUp.run() }
    }

    private func setReading(_ on: Bool) {
        if on { engine.start() } else { engine.stop() }
        sync()
    }

    private func startInbox() {
        let engineBox = WeakEngine(engine)
        let server = InboxServer(path: InboxPaths.defaultSocketPath()) { request in
            await MainActor.run { engineBox.engine?.handle(request) ?? InboxReply(ok: false, status: "unavailable") }
        }
        do {
            try server.start()
            inbox = server
        } catch InboxServerError.alreadyRunning {
            let alert = NSAlert()
            alert.messageText = "Skydive Voice is already running."
            alert.informativeText = "Look for its icon in the menu bar."
            alert.runModal()
            NSApp.terminate(nil)
        } catch {
            // The app still reads the chosen window; only the `skydive-voice` command line tool is unavailable.
            NSLog("Skydive Voice: local command socket unavailable: %@", "\(error)")
        }
    }

    // MARK: - Menu bar menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        sync()
        menu.removeAllItems()
        func add(_ title: String, _ action: Selector?, key: String = "", enabled: Bool = true, checked: Bool = false) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = action == nil ? nil : self
            item.isEnabled = enabled && action != nil
            item.state = checked ? .on : .off
            menu.addItem(item)
        }
        add("Speak Text…", #selector(showMessage))
        add(engine.overallStatus, nil)
        add("Read Window", #selector(toggleReading), enabled: engine.canStart || engine.isReading, checked: engine.isReading)
        add("Stop Speech", #selector(stopSpeech), enabled: engine.isSpeaking)
        menu.addItem(.separator())
        add("Window: \(engine.selectionSummary.isEmpty ? "none chosen" : engine.selectionSummary)", nil)
        add("Choose Window…", #selector(chooseWindow))
        menu.addItem(.separator())
        add("Voice: \(engine.voiceName)", nil)
        add("ElevenLabs: \(engine.elevenLabsSummary)", nil)
        let setup = panelModel.needsUnlock ? "Unlock ElevenLabs…" : engine.elevenConnected ? "Choose ElevenLabs Voice…" : "Connect ElevenLabs…"
        add(setup, #selector(setUpElevenLabs), enabled: engine.cloudVoiceState != .unlocking)
        let cloud = engine.cloudVoiceState
        if engine.settings.provider == .elevenLabs && cloud != .on {
            add("Turn Off Saved ElevenLabs Preference", #selector(disableSavedCloud))
        } else {
            add("Use ElevenLabs for Speech…", #selector(toggleElevenLabs), enabled: cloud == .on || cloud == .off, checked: cloud == .on)
        }
        if engine.account.hasKey { add("Remove ElevenLabs Key…", #selector(removeElevenLabsKey)) }
        menu.addItem(.separator())
        add("Settings…", #selector(showSettings), key: ",")
        let quit = NSMenuItem(title: "Quit Skydive Voice", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func toggleReading() { setReading(!engine.isReading) }
    @objc private func stopSpeech() { engine.stopSpeech() }
    @objc private func chooseWindow() { dialogs.chooseWindow() }
    @objc private func setUpElevenLabs() { dialogs.elevenLabs() }
    @objc private func disableSavedCloud() { dialogs.setUseElevenLabs(false) }
    @objc private func toggleElevenLabs() { dialogs.setUseElevenLabs(engine.cloudVoiceState != .on) }
    @objc private func removeElevenLabsKey() { dialogs.removeElevenLabsKey() }

    @objc private func showMessage() {
        showSettings()
        panelModel.message.focus()
    }

    func windowWillClose(_ notification: Notification) {
        panelModel.message.reset()
    }

    /// One reusable Settings window hosting the panel.
    @objc func showSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: VoicePanel(model: panelModel))
            host.sizingOptions = [.preferredContentSize] // the window follows the panel as status text changes
            let window = NSWindow(contentViewController: host)
            window.delegate = self
            window.title = "Skydive Voice Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        sync()
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

/// Lets the socket thread reach the main-actor engine without keeping it alive.
final class WeakEngine: @unchecked Sendable {
    @MainActor weak var engine: VoiceEngine?
    @MainActor init(_ engine: VoiceEngine) { self.engine = engine }
}
