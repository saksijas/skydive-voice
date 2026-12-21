import AppKit
import ApplicationServices
import Foundation
import VoiceCore

public enum AccessibilityError: Error, LocalizedError, Equatable {
    case notTrusted
    case windowNotFound
    case ambiguousWindow

    public var errorDescription: String? {
        switch self {
        case .notTrusted:
            return "Accessibility permission is missing. Allow Skydive Voice in System Settings > Privacy & Security > Accessibility."
        case .windowNotFound: return VoiceEngine.windowGoneMessage
        case .ambiguousWindow:
            return "Two windows of that app share the same position, so Accessibility cannot tell them apart. Choose the window again with text recognition instead."
        }
    }
}

/// Finds the accessibility window that corresponds to a window server window, by frame.
public enum WindowMatch {
    /// Index of the only candidate within `tolerance` points of `target`. Nil when none or more than one
    /// matches: the caller then refuses instead of guessing.
    public static func index(of target: CGRect, in candidates: [CGRect], tolerance: CGFloat = 3) -> Int? {
        let matches = candidates.indices.filter { i in
            let c = candidates[i]
            return abs(c.minX - target.minX) <= tolerance && abs(c.minY - target.minY) <= tolerance
                && abs(c.width - target.width) <= tolerance && abs(c.height - target.height) <= tolerance
        }
        return matches.count == 1 ? matches[0] : nil
    }
}

/// Reads the text one window exposes through the macOS Accessibility API (the interface VoiceOver uses).
/// Strictly read-only: it never sets attributes, presses buttons or types.
public enum AccessibilityReader {
    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Opens the system prompt that leads to the Accessibility pane.
    public static func requestTrust() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Paragraphs of the one window of `pid` whose frame equals `windowFrame`.
    /// Throws when that window cannot be identified; it never reads a different window instead.
    public static func paragraphs(pid: pid_t, windowFrame: CGRect) throws -> [String] {
        guard isTrusted else { throw AccessibilityError.notTrusted }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.0)
        let windows = (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        let frames = windows.map { frame(of: $0) ?? .null }
        guard let index = WindowMatch.index(of: windowFrame, in: frames) else {
            let close = frames.filter { WindowMatch.index(of: windowFrame, in: [$0]) != nil }.count
            throw close > 1 ? AccessibilityError.ambiguousWindow : AccessibilityError.windowNotFound
        }
        var budget = 8000
        let deadline = Date().addingTimeInterval(4)
        let tree = copy(windows[index], depth: 0, budget: &budget, deadline: deadline) ?? TextNode(role: "AXWindow")
        return TextTree.paragraphs(in: tree)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var point = CGPoint.zero, size = CGSize.zero
        guard let position = attribute(window, kAXPositionAttribute), let extent = attribute(window, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(position as! AXValue, .cgPoint, &point), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    /// Copies a subtree: role, text of static-text elements, children. Bounded by node count and time.
    private static func copy(_ element: AXUIElement, depth: Int, budget: inout Int, deadline: Date) -> TextNode? {
        guard budget > 0, depth < 80, Date() < deadline else { return nil }
        budget -= 1
        let role = (attribute(element, kAXRoleAttribute) as? String) ?? "AXUnknown"
        if TextTree.skippedRoles.contains(role) { return nil }
        if role == TextTree.textRole {
            return TextNode(role: role, value: attribute(element, kAXValueAttribute) as? String)
        }
        var children: [TextNode] = []
        if let kids = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
            for kid in kids {
                if let node = copy(kid, depth: depth + 1, budget: &budget, deadline: deadline) { children.append(node) }
            }
        }
        return TextNode(role: role, children: children)
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}

/// Reads the one selected window through Accessibility. Exact text, no recognition errors, no screenshots.
@MainActor public final class AccessibilitySource: TextSource {
    private let selection: WindowSelection

    public init(selection: WindowSelection) { self.selection = selection }

    public func snapshot() async throws -> [String] {
        let selection = self.selection
        return try await Task.detached(priority: .userInitiated) {
            // The window can move, so look up its current frame by ID each time. Same ID and same process only.
            guard let info = WindowList.info(id: selection.windowID), info.pid == selection.pid else { throw AccessibilityError.windowNotFound }
            return try AccessibilityReader.paragraphs(pid: selection.pid, windowFrame: info.frame)
        }.value
    }
}
