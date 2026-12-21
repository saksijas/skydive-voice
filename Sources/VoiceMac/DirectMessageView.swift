import AppKit
import VoiceCore

/// A transient, explicit input. Never watches the clipboard or starts a window reader.
@MainActor public final class DirectMessageView: NSView, NSTextViewDelegate {
    public weak var engine: VoiceEngine?
    let editor = NSTextView()
    let send = NSButton(title: "Send & Speak", target: nil, action: nil)
    let feedback = NSTextField(labelWithString: "")

    public init() {
        super.init(frame: .zero)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.textContainerInset = NSSize(width: 6, height: 6)
        editor.font = .systemFont(ofSize: NSFont.systemFontSize)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.setAccessibilityLabel("Text to speak")
        editor.delegate = self
        scroll.documentView = editor

        send.target = self
        send.action = #selector(submit)
        send.keyEquivalent = "\r"
        send.keyEquivalentModifierMask = [.command]
        send.toolTip = "Send and speak (⌘Return)"
        feedback.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        feedback.textColor = .secondaryLabelColor
        feedback.lineBreakMode = .byTruncatingTail
        feedback.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [scroll, feedback, send] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: send.topAnchor, constant: -6),
            send.bottomAnchor.constraint(equalTo: bottomAnchor),
            send.trailingAnchor.constraint(equalTo: trailingAnchor),
            feedback.leadingAnchor.constraint(equalTo: leadingAnchor),
            feedback.trailingAnchor.constraint(lessThanOrEqualTo: send.leadingAnchor, constant: -6),
            feedback.centerYAnchor.constraint(equalTo: send.centerYAnchor)
        ])
        reset()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    public func focus() { window?.makeFirstResponder(editor) }

    public func reset() {
        editor.string = ""
        feedback.stringValue = "Type a message here. ⌘Return to send."
        send.isEnabled = false
    }

    public func textDidChange(_ notification: Notification) {
        send.isEnabled = !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        feedback.stringValue = "⌘Return to send"
    }

    @objc private func submit() {
        guard let engine else { return }
        switch engine.speak(text: editor.string, source: "direct-ui") {
        case "queued":
            reset()
            feedback.stringValue = "Queued for speech."
        case "duplicate":
            feedback.stringValue = "Already sent recently."
        case "nothing-new":
            feedback.stringValue = "No new speakable text."
        default:
            feedback.stringValue = "Enter text to speak."
        }
        focus()
    }
}
