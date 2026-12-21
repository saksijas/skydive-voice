import Foundation

/// Remembers what was spoken recently, by which source, so the same sentence arriving through a
/// second route (the chosen window and a `speak` command) is spoken once.
public struct SpokenLedger {
    public var window: Double
    public var fuzzyThreshold: Double
    private var entries: [String: (time: Double, source: String)] = [:]

    public init(window: Double = 180, fuzzyThreshold: Double = 0.86) {
        self.window = window; self.fuzzyThreshold = fuzzyThreshold
    }

    /// Returns the sentences no *other* source spoke within the window, and records them for `source`.
    public mutating func filterNew(_ sentences: [String], source: String, at now: Double) -> [String] {
        entries = entries.filter { now - $0.value.time <= window }
        var fresh: [String] = []
        for sentence in sentences {
            let key = TextKey.key(sentence)
            guard !key.isEmpty else { continue }
            if let match = match(key), entries[match]?.source != source { continue }
            entries[key] = (now, source)
            fresh.append(sentence)
        }
        return fresh
    }

    private func match(_ key: String) -> String? {
        if entries[key] != nil { return key }
        guard key.count >= 12 else { return nil }
        let length = Double(key.count)
        for candidate in entries.keys {
            let ratio = Double(candidate.count) / length
            if ratio > 0.75, ratio < 1.34, TextKey.similarity(candidate, key) >= fuzzyThreshold { return candidate }
        }
        return nil
    }
}
