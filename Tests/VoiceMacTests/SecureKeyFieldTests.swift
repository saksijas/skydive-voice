import AppKit
import Testing
@testable import VoiceMac

/// Intercept the action at the control, before it reaches AppKit's secure editor.
@MainActor private final class KeyFieldSpy: SecureKeyField {
    var pasteCount = 0

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        guard action == #selector(NSText.paste(_:)), let editor = currentEditor(),
              target as? NSText === editor else { return false }
        pasteCount += 1
        return true
    }
}

@MainActor @Suite struct SecureKeyFieldTests {
    private func event(_ modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: 0, context: nil, characters: "v",
            charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9))
    }

    @Test func focusedCommandVTargetsSecureEditorOnce() throws {
        _ = NSApplication.shared
        let field = KeyFieldSpy(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        let alert = NSAlert()
        alert.accessoryView = field
        alert.layout()
        try #require(alert.window.makeFirstResponder(field))
        try #require(field.currentEditor() != nil)
        let shortcut = try event(.command)
        #expect(alert.window.performKeyEquivalent(with: shortcut))
        #expect(field.pasteCount == 1)
    }

    @Test func otherModifiersAndUnfocusedFieldDoNotPaste() throws {
        _ = NSApplication.shared
        let field = KeyFieldSpy(frame: NSRect(x: 0, y: 0, width: 440, height: 24))
        let alert = NSAlert()
        alert.accessoryView = field
        alert.layout()
        try #require(alert.window.makeFirstResponder(field))
        try #require(field.currentEditor() != nil)
        for flags: NSEvent.ModifierFlags in [[], [.command, .shift], [.command, .option], [.command, .control]] {
            _ = field.performKeyEquivalent(with: try event(flags))
        }
        alert.window.makeFirstResponder(nil)
        let shortcut = try event(.command)
        #expect(!field.performKeyEquivalent(with: shortcut))
        #expect(field.pasteCount == 0)
    }
}
