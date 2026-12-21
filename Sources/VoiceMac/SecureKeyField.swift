import AppKit

/// The menu-bar app has no main Edit menu to dispatch Command-V. Keep this
/// shortcut local to the focused secure field and let AppKit handle the paste.
@MainActor public class SecureKeyField: NSSecureTextField {
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              event.modifierFlags.intersection([.command, .option, .control, .shift, .function]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "v" else {
            return super.performKeyEquivalent(with: event)
        }
        guard isEnabled, isEditable, let editor = currentEditor(), window?.firstResponder === editor else {
            return false
        }
        return sendAction(#selector(NSText.paste(_:)), to: editor)
    }
}
