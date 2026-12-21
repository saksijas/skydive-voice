import AppKit
import VoiceCore
import VoiceMac

/// Setup flows behind the Settings buttons and the menu bar menu, built from standard system alerts only.
/// Each dialog states what will happen and its limits before anything changes. Visual design lives in `UI/`.
@MainActor final class SetupDialogs {
    static let skydiveBundleID = "com.openai.sky.dive"

    private unowned let controller: AppController
    private var engine: VoiceEngine { controller.engine }
    private var samplePlayer: AudioDataPlayer?

    init(controller: AppController) { self.controller = controller }

    private func show(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private func labeled(_ text: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: text)
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 62).isActive = true
        let row = NSStackView(views: [label, control])
        row.orientation = .horizontal
        return row
    }

    private func column(_ views: [NSView], width: CGFloat) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = true
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        stack.layoutSubtreeIfNeeded()
        stack.frame = NSRect(origin: .zero, size: NSSize(width: width, height: stack.fittingSize.height))
        return stack
    }

    // MARK: - The window to read

    /// Lets the user pick exactly one open window and how to read it. Only window metadata is listed here
    /// (app name, title, size); nothing is captured or read until reading is switched on.
    func chooseWindow() {
        NSApp.activate(ignoringOtherApps: true)
        var windows: [(info: WindowInfo, bundleID: String?)] = WindowList.onScreen().map {
            ($0, NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier)
        }
        // Skydive first, then by app name.
        windows.sort { a, b in
            let aFirst = a.bundleID == Self.skydiveBundleID, bFirst = b.bundleID == Self.skydiveBundleID
            if aFirst != bFirst { return aFirst }
            return a.info.appName.localizedCaseInsensitiveCompare(b.info.appName) == .orderedAscending
        }
        let current = engine.settings.selection
        guard !windows.isEmpty else {
            show("No windows to choose from", "Open the window you want read aloud (for example a Skydive reply), then choose again.")
            return
        }

        let windowPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        for (index, entry) in windows.enumerated() {
            let size = "\(Int(entry.info.frame.width))×\(Int(entry.info.frame.height))"
            windowPopup.addItem(withTitle: "\(index + 1). \(entry.info.appName) — \(entry.info.title ?? "untitled window") (\(size))")
        }
        if let index = windows.firstIndex(where: { $0.info.id == current?.windowID && $0.info.pid == current?.pid }) {
            windowPopup.selectItem(at: index)
        }
        let methodPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        methodPopup.addItems(withTitles: ["Text recognition (OCR) — needs Screen Recording", "Accessibility — needs Accessibility"])
        if current?.method == .accessibility { methodPopup.selectItem(at: 1) }

        let alert = NSAlert()
        alert.messageText = "Choose the window to read aloud"
        alert.informativeText = """
        Skydive Voice reads this one window and nothing else. If the window closes, reading stops; no other window is read in its place.

        • Text recognition takes pictures of only that window and reads them on this Mac. It also reads the window's labels and your own text, and can misread words.
        • Accessibility reads the text the app exposes, without pictures. Many apps expose little or nothing; if nothing is read, use text recognition.

        Only new text is read aloud. Text already visible when you switch reading on is skipped. macOS shows window titles here only after Screen Recording is allowed.
        """
        alert.accessoryView = column([labeled("Window", windowPopup), labeled("Read by", methodPopup)], width: 440)
        alert.addButton(withTitle: "Read This Window")
        alert.addButton(withTitle: "Cancel")
        if current != nil { alert.addButton(withTitle: "Stop Reading a Window") }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let entry = windows[max(windowPopup.indexOfSelectedItem, 0)]
            let method: WatchMethod = methodPopup.indexOfSelectedItem == 1 ? .accessibility : .windowOCR
            engine.select(WindowSelection(windowID: entry.info.id, pid: entry.info.pid, bundleID: entry.bundleID,
                                          appName: entry.info.appName, method: method))
            explainPermissionIfNeeded()
            if method == .windowOCR { controller.warmUpRecognition() }
        case .alertThirdButtonReturn:
            engine.clearSelection()
        default: break
        }
        controller.sync()
    }

    /// When the chosen way of reading lacks its macOS permission, ask macOS to show its own prompt.
    /// The user grants it in System Settings; this app cannot and does not grant it itself.
    private func explainPermissionIfNeeded() {
        guard case .needsPermission(let kind) = engine.selectionState else { return }
        switch kind {
        case .screenRecording:
            ScreenCapture.requestPermission()
            show("Screen Recording permission needed",
                 "Allow Skydive Voice under System Settings › Privacy & Security › Screen & System Audio Recording, then quit and reopen Skydive Voice. Pictures of the chosen window stay on this Mac.")
        case .accessibility:
            AccessibilityReader.requestTrust()
            show("Accessibility permission needed",
                 "Allow Skydive Voice under System Settings › Privacy & Security › Accessibility. Skydive Voice only reads text; it never clicks or types.")
        }
    }

    // MARK: - ElevenLabs

    /// The Settings button: connect when there is no key or agreement yet, otherwise choose a voice.
    func elevenLabs() {
        NSApp.activate(ignoringOtherApps: true)
        let account = engine.account
        if account.keyAccess == .requesting { return }
        if account.keyAccess == .unchecked || account.keyAccess == .unavailable {
            let resume = engine.settings.provider == .elevenLabs && account.hasConsent && account.hasVoice
            if engine.hasSavedCloudSetup || account.keyAccess == .unavailable {
                let alert = NSAlert()
                alert.messageText = "Unlock ElevenLabs for this session?"
                alert.informativeText = "Skydive Voice will ask Keychain once and hold the key in memory until quit or removal. " +
                    (resume ? "This resumes your saved voice. Spoken text goes to ElevenLabs and can include labels and your own messages."
                            : "Speech stays on this Mac until you enable ElevenLabs.")
                alert.addButton(withTitle: "Cancel")
                alert.addButton(withTitle: resume ? "Unlock and Resume" : "Unlock")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
            }
            let result = account.requestKeyAccess()
            controller.sync()
            switch result {
            case .unavailable:
                show("Keychain access unavailable", "Speech stays on this Mac. Your settings are unchanged. Choose Unlock to try again.")
                return
            case .available where account.hasConsent && account.hasVoice: return
            case .unchecked, .requesting: return
            default: break
            }
        }
        if account.keyAccess == .missing { connectKey() }
        else if !engine.account.hasConsent { askConsent() }
        else { chooseVoice() }
    }

    /// Disclosure, agreement and the key in one dialog. Nothing is sent before "Agree and Connect",
    /// and connecting does not turn cloud speech on.
    private func connectKey() {
        let alert = NSAlert()
        alert.messageText = "Connect ElevenLabs"
        alert.informativeText = ElevenLabsDisclosure.text
        let field = SecureKeyField(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        field.placeholderString = "Paste your ElevenLabs API key"
        alert.accessoryView = field
        alert.addButton(withTitle: "Agree and Connect")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let key = field.stringValue
        field.stringValue = ""
        Task { @MainActor in
            do {
                try await self.engine.connectElevenLabs(key: key) // sends the key only
                self.engine.grantElevenLabsConsent()
                self.controller.sync()
                self.chooseVoice()
            } catch {
                self.show("ElevenLabs did not accept the key", "\(error.localizedDescription)\n\nNothing was stored.")
            }
            self.controller.sync()
        }
    }

    private func askConsent() {
        let alert = NSAlert()
        alert.messageText = "ElevenLabs: please read before continuing"
        alert.informativeText = ElevenLabsDisclosure.text
        alert.addButton(withTitle: "Agree")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        engine.grantElevenLabsConsent()
        controller.sync()
        chooseVoice()
    }

    /// Pick a voice and model, optionally hear a fixed sample sentence. Saving a voice does not turn cloud
    /// speech on; that is the separate checkbox here and the menu item, both confirmed by `setUseElevenLabs`.
    private func chooseVoice() {
        Task { @MainActor in
            if self.engine.cloudVoices.isEmpty {
                do { try await self.engine.reloadElevenLabsVoices() } catch { self.show("Could not load voices", error.localizedDescription); return }
            }
            let voices = self.engine.cloudVoices
            guard !voices.isEmpty else { self.show("No voices", "This ElevenLabs account has no voices available to the key."); return }
            self.runVoiceDialog(voices: voices, models: self.engine.cloudModels,
                                voiceID: self.engine.settings.elevenVoiceID, modelID: self.engine.settings.elevenModelID,
                                wantsOn: self.engine.cloudVoiceState == .on)
        }
    }

    private func runVoiceDialog(voices: [ElevenLabsVoice], models: [ElevenLabsModel], voiceID: String?, modelID: String, wantsOn: Bool) {
        let voicePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        voicePopup.addItems(withTitles: voices.enumerated().map { "\($0 + 1). \($1.name)\($1.category.map { " (\($0))" } ?? "")" })
        if let index = voices.firstIndex(where: { $0.id == voiceID }) { voicePopup.selectItem(at: index) }
        let modelPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        modelPopup.addItems(withTitles: models.isEmpty ? [modelID] : models.enumerated().map { "\($0 + 1). \($1.name)" })
        if let index = models.firstIndex(where: { $0.id == modelID }) { modelPopup.selectItem(at: index) }
        let useBox = NSButton(checkboxWithTitle: "Use ElevenLabs for speech (sends spoken text to ElevenLabs)", target: nil, action: nil)
        useBox.state = wantsOn ? .on : .off

        let alert = NSAlert()
        alert.messageText = "Choose an ElevenLabs voice"
        alert.informativeText = """
        Saving a voice does not turn ElevenLabs on. Speech stays on this Mac until you tick the box below and confirm.

        “Play Sample” sends one fixed sentence to ElevenLabs, never anything from a window:
        “\(ElevenLabsDisclosure.sampleSentence)”
        """
        alert.accessoryView = column([labeled("Voice", voicePopup), labeled("Model", modelPopup), useBox], width: 440)
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Play Sample")
        alert.addButton(withTitle: "Cancel")
        let response = alert.runModal()
        guard response != .alertThirdButtonReturn else { return }
        let voice = voices[max(voicePopup.indexOfSelectedItem, 0)]
        let model = models.isEmpty ? modelID : models[max(modelPopup.indexOfSelectedItem, 0)].id
        let boxOn = useBox.state == .on

        if response == .alertSecondButtonReturn {
            // Preview only: nothing is saved and nothing is switched on.
            Task { @MainActor in
                do {
                    let audio = try await self.engine.account.sampleAudio(voiceID: voice.id, modelID: model)
                    let player = AudioDataPlayer()
                    self.samplePlayer = player
                    try await player.play(audio)
                } catch { self.show("Sample failed", error.localizedDescription) }
                self.runVoiceDialog(voices: voices, models: models, voiceID: voice.id, modelID: model, wantsOn: boxOn)
            }
            return
        }
        engine.chooseElevenLabsVoice(id: voice.id, name: voice.name)
        engine.selectElevenLabsModel(id: model)
        if boxOn != (engine.cloudVoiceState == .on) { setUseElevenLabs(boxOn) }
        controller.sync()
    }

    /// Changing the saved preference to cloud requires explicit confirmation.
    func setUseElevenLabs(_ on: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        if on {
            let alert = NSAlert()
            alert.messageText = "Send spoken text to ElevenLabs?"
            alert.informativeText = ElevenLabsDisclosure.useConfirmation
            alert.addButton(withTitle: "Keep macOS Voice")
            alert.addButton(withTitle: "Use ElevenLabs")
            guard alert.runModal() == .alertSecondButtonReturn else { controller.sync(); return }
        }
        do { try engine.setUseElevenLabs(on) } catch { show("ElevenLabs", error.localizedDescription) }
        controller.sync()
    }

    func removeElevenLabsKey() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Remove the ElevenLabs key?"
        alert.informativeText = "The key is deleted from your Keychain, your agreement and voice choice are cleared, and speech returns to the macOS voice."
        alert.addButton(withTitle: "Remove Key")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            do { try engine.removeElevenLabsKey() }
            catch { show("Could not remove the key", "Keychain did not confirm removal. Your settings are unchanged.") }
        }
        controller.sync()
    }
}
