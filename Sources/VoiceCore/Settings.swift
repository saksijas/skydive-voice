import Foundation

public enum VoiceProviderKind: String, Codable, Sendable { case local, elevenLabs }

public enum WatchMethod: String, Codable, Sendable, CaseIterable {
    /// Screenshots of the one selected window plus on-device text recognition. Needs Screen Recording permission.
    case windowOCR
    /// Text the selected window exposes through the Accessibility API. Needs Accessibility permission.
    case accessibility
}

/// The single window the user chose to have read aloud. Identified by window ID and owning process,
/// so a different window is never read in its place.
public struct WindowSelection: Codable, Equatable, Sendable {
    public var windowID: UInt32
    public var pid: Int32
    public var bundleID: String?
    public var appName: String
    public var method: WatchMethod
    public init(windowID: UInt32, pid: Int32, bundleID: String?, appName: String, method: WatchMethod) {
        self.windowID = windowID; self.pid = pid; self.bundleID = bundleID; self.appName = appName; self.method = method
    }
}

/// Everything the app persists. The ElevenLabs API key is deliberately not here: it lives in the Keychain.
public struct AppSettings: Codable, Equatable, Sendable {
    /// The one window being read. Nil by default: nothing is read until the user chooses a window.
    public var selection: WindowSelection?
    public var pollInterval: Double = 1.0
    public var settle: Double = 1.2
    public var speakExistingOnStart = false
    public var startReadingOnLaunch = false
    public var codeBlocks: CodeBlockMode = .announce

    public var provider: VoiceProviderKind = .local
    public var localVoiceID: String?
    public var localRate: Double = 0.5
    public var elevenVoiceID: String?
    public var elevenVoiceName: String?
    public var elevenModelID = "eleven_multilingual_v2"
    public var elevenConsent: ElevenLabsConsent?

    public init() {}

    /// Missing or unreadable fields fall back to defaults, so an older or newer settings blob never resets the app.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        selection = get(.selection, d.selection)
        pollInterval = min(max(get(.pollInterval, d.pollInterval), 0.3), 10)
        settle = min(max(get(.settle, d.settle), 0), 10)
        speakExistingOnStart = get(.speakExistingOnStart, d.speakExistingOnStart)
        startReadingOnLaunch = get(.startReadingOnLaunch, d.startReadingOnLaunch)
        codeBlocks = get(.codeBlocks, d.codeBlocks)
        provider = get(.provider, d.provider)
        localVoiceID = get(.localVoiceID, d.localVoiceID)
        localRate = min(max(get(.localRate, d.localRate), 0), 1)
        elevenVoiceID = get(.elevenVoiceID, d.elevenVoiceID)
        elevenVoiceName = get(.elevenVoiceName, d.elevenVoiceName)
        elevenModelID = get(.elevenModelID, d.elevenModelID)
        elevenConsent = get(.elevenConsent, d.elevenConsent)
    }

    /// Fragments of one word (counters, single labels) are skipped.
    public var trackerConfig: TrackerConfig {
        TrackerConfig(settle: settle, speakExistingOnStart: speakExistingOnStart, minWords: 2)
    }
}

public protocol SettingsStore: AnyObject {
    func load() -> AppSettings
    func save(_ settings: AppSettings)
}

public final class InMemorySettingsStore: SettingsStore {
    private var settings: AppSettings
    public init(_ settings: AppSettings = AppSettings()) { self.settings = settings }
    public func load() -> AppSettings { settings }
    public func save(_ settings: AppSettings) { self.settings = settings }
}

public final class UserDefaultsSettingsStore: SettingsStore {
    private let defaults: UserDefaults
    private let key = "settings.v1"
    public init(defaults: UserDefaults = .standard) { self.defaults = defaults }
    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: key), let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else { return AppSettings() }
        return settings
    }
    public func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: key) }
    }
}

public enum SecretAccess: Equatable, Sendable {
    case unchecked, requesting, unavailable, missing, available
}

/// Status and read are strictly memory-only. Only an explicit request may load a stored value.
public protocol SecretStore: AnyObject {
    func access(_ name: String) -> SecretAccess
    func requestAccess(_ name: String) -> SecretAccess
    func read(_ name: String) -> String?
    func write(_ name: String, value: String) throws
    func delete(_ name: String) throws
}

public final class InMemorySecretStore: SecretStore {
    private var values: [String: String] = [:]
    public init() {}
    public func access(_ name: String) -> SecretAccess { (values[name] ?? "").isEmpty ? .missing : .available }
    public func requestAccess(_ name: String) -> SecretAccess { access(name) }
    public func read(_ name: String) -> String? { values[name] }
    public func write(_ name: String, value: String) throws { values[name] = value }
    public func delete(_ name: String) { values[name] = nil }
}
