import Foundation
import Security
import VoiceCore

/// The only boundary that can invoke Security.framework. A missing item is distinct
/// from cancellation, denial, a locked keychain and other errors.
protocol KeychainBackend {
    func load(_ name: String) throws -> String?
    func write(_ name: String, value: String) throws
    func delete(_ name: String) throws
}

/// Session-scoped access. The lock protects the in-memory state used by the
/// speech client. Never hold it while macOS may display authentication UI.
public final class KeychainSecretStore: SecretStore {
    public static let appService = "SkydiveVoice"
    private let backend: KeychainBackend
    private let lock = NSLock()
    private var states: [String: SecretAccess] = [:]
    private var values: [String: String] = [:]

    public convenience init(service: String = KeychainSecretStore.appService) {
        self.init(backend: LoginKeychain(service: service))
    }

    init(backend: KeychainBackend) { self.backend = backend }

    public func access(_ name: String) -> SecretAccess {
        lock.withLock { states[name] ?? .unchecked }
    }

    public func read(_ name: String) -> String? { lock.withLock { values[name] } }

    public func requestAccess(_ name: String) -> SecretAccess {
        let previous = lock.withLock {
            let state = states[name] ?? .unchecked
            if state != .available && state != .requesting { states[name] = .requesting }
            return state
        }
        guard previous != .available && previous != .requesting else { return previous }
        do {
            let value = try backend.load(name)
            return finish(name, value: value, fallback: .missing)
        } catch {
            return finish(name, value: nil, fallback: .unavailable)
        }
    }

    @discardableResult
    private func finish(_ name: String, value: String?, fallback: SecretAccess) -> SecretAccess {
        lock.withLock {
            let state: SecretAccess = (value ?? "").isEmpty ? fallback : .available
            values[name] = value
            states[name] = state
            return state
        }
    }

    public func write(_ name: String, value: String) throws {
        try backend.write(name, value: value)
        finish(name, value: value, fallback: .missing)
    }

    public func delete(_ name: String) throws {
        try backend.delete(name)
        finish(name, value: nil, fallback: .missing)
    }
}

/// Items are device-only (never synced to iCloud Keychain) and readable only while the Mac is unlocked.
private struct LoginKeychain: KeychainBackend {
    let service: String

    private func query(_ name: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: name]
    }

    func load(_ name: String) throws -> String? {
        var q = query(name)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return value
    }

    public func write(_ name: String, value: String) throws {
        let data = Data(value.utf8)
        let update = SecItemUpdate(query(name) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(update))
        }
        var add = query(name)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecAttrSynchronizable as String] = false
        add[kSecAttrLabel as String] = "Skydive Voice: ElevenLabs API key"
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Keychain refused to store the item (status \(status))."])
        }
    }

    func delete(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
