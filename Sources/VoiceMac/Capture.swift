import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import VoiceCore

public enum CaptureError: Error, LocalizedError, Equatable {
    case noPermission
    case windowNotFound
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .noPermission:
            return "Screen Recording permission is missing. Allow Skydive Voice in System Settings > Privacy & Security > Screen & System Audio Recording, then quit and reopen it."
        case .windowNotFound: return VoiceEngine.windowGoneMessage
        case .failed(let why): return "Screen capture failed: \(why)"
        }
    }
}

/// Metadata about one on-screen window. No pixels, no text content.
public struct WindowInfo: Equatable, Identifiable, Sendable {
    public var id: UInt32
    public var pid: Int32
    public var appName: String
    public var title: String?
    /// Global coordinates, origin at the top-left of the main display.
    public var frame: CGRect
}

public enum WindowList {
    /// Windows the user can choose from, for the chooser dialog. The window server only includes
    /// titles when Screen Recording permission is granted; otherwise entries show the app name and size.
    public static func onScreen() -> [WindowInfo] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap(info(from:))
            .filter { $0.pid != getpid() && $0.frame.width >= 80 && $0.frame.height >= 40 }
    }

    /// Current metadata for one window ID, or nil when that window no longer exists.
    public static func info(id: UInt32) -> WindowInfo? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(id)) as? [[String: Any]] ?? []
        return list.compactMap(info(from:)).first { $0.id == id }
    }

    private static func info(from entry: [String: Any]) -> WindowInfo? {
        guard let id = entry[kCGWindowNumber as String] as? UInt32,
              let pid = entry[kCGWindowOwnerPID as String] as? Int32,
              let bounds = entry[kCGWindowBounds as String] as? [String: Any],
              let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        let title = (entry[kCGWindowName as String] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return WindowInfo(id: id, pid: pid, appName: (entry[kCGWindowOwnerName as String] as? String) ?? "Unknown app", title: title, frame: frame)
    }
}

/// Screenshots through ScreenCaptureKit, the supported capture API on current macOS, always of exactly
/// one window by its ID. Images stay in memory, go to on-device text recognition and are dropped.
public enum ScreenCapture {
    public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the system permission prompt the first time; afterwards macOS only opens System Settings.
    @discardableResult public static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// Captures only the window with this ID: not the display, not what is behind or around it.
    /// Throws `windowNotFound` when the window is gone; it never substitutes another window.
    public static func captureWindow(id: CGWindowID) async throws -> CGImage {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw hasPermission ? CaptureError.failed(error.localizedDescription) : CaptureError.noPermission
        }
        guard let window = content.windows.first(where: { $0.windowID == id }) else { throw CaptureError.windowNotFound }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = max(1, Int(window.frame.width * scale))
        configuration.height = max(1, Int(window.frame.height * scale))
        configuration.showsCursor = false
        return try await withCheckedThrowingContinuation { continuation in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: CaptureError.failed(error?.localizedDescription ?? "no image")) }
            }
        }
    }
}

/// Reads the one selected window with screenshots and on-device text recognition.
@MainActor public final class SelectedWindowOCRSource: TextSource {
    private let windowID: CGWindowID
    private var cache: (hash: UInt64, paragraphs: [String])?

    public init(windowID: UInt32) { self.windowID = CGWindowID(windowID) }

    public func snapshot() async throws -> [String] {
        let image = try await ScreenCapture.captureWindow(id: windowID)
        let recognized = try await OCRWorker.paragraphs(of: image, cached: cache)
        cache = recognized
        return recognized.paragraphs
    }
}

/// Runs recognition off the main thread and skips it when the pixels did not change.
enum OCRWorker {
    static func paragraphs(of image: CGImage, cached: (hash: UInt64, paragraphs: [String])?) async throws -> (hash: UInt64, paragraphs: [String]) {
        let box = UncheckedSendable(image)
        return try await Task.detached(priority: .userInitiated) {
            let fingerprint = ImageFingerprint.make(box.value)
            if fingerprint.isBlank { return (fingerprint.hash, []) }
            if let cached, cached.hash == fingerprint.hash { return cached }
            let lines = try TextRecognizer.recognize(box.value)
            return (fingerprint.hash, LayoutGrouping.paragraphs(from: lines))
        }.value
    }
}

public enum OCRWarmUp {
    /// The first recognition after a build or install sometimes took about 33 seconds on the development Mac
    /// (Vision loading its models), and 0.4 seconds at other times. Do one early, on a synthetic image.
    public static func run() async {
        let image = UncheckedSendable(SyntheticText.image(paragraphs: [["Warm up."]]))
        _ = await Task.detached(priority: .utility) { try? TextRecognizer.recognize(image.value) }.value
    }
}
