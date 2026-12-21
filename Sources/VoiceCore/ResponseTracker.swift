import Foundation

public struct TrackerConfig: Equatable, Sendable {
    /// Seconds a new piece of text must stay unchanged before it is spoken (streaming guard).
    public var settle: Double
    /// Seconds a spoken or baseline sentence is remembered after it was last visible.
    public var memory: Double
    /// When false (default), whatever is visible when reading starts is treated as already read.
    public var speakExistingOnStart: Bool
    /// Trigram similarity at or above which two sentences count as the same text.
    public var fuzzyThreshold: Double
    /// Sentences with fewer words are ignored (labels, counters, timestamps).
    public var minWords: Int

    public init(settle: Double = 1.2, memory: Double = 900, speakExistingOnStart: Bool = false, fuzzyThreshold: Double = 0.86, minWords: Int = 1) {
        self.settle = settle; self.memory = memory
        self.speakExistingOnStart = speakExistingOnStart; self.fuzzyThreshold = fuzzyThreshold; self.minWords = minWords
    }
}

/// Decides what to speak from a stream of snapshots of visible text.
///
/// A snapshot source (OCR or Accessibility) only knows "this text is visible now". The tracker
/// turns that into "these sentences are new": it waits for text to stop changing, remembers what
/// it has spoken, and tolerates OCR jitter, scrolling and sentences that keep growing.
public struct ResponseTracker {
    public private(set) var config: TrackerConfig
    private var seen: [String: Double] = [:]     // key -> last time visible or spoken
    private var pending: [String: Double] = [:]  // key -> first time seen
    private var primed = false

    public init(config: TrackerConfig = TrackerConfig()) { self.config = config }

    public mutating func reset() {
        seen.removeAll(); pending.removeAll(); primed = false
    }

    public mutating func updateConfig(_ config: TrackerConfig) { self.config = config }

    /// Feed the paragraphs visible at time `now` (seconds, any monotonic clock).
    /// Returns the sentences to speak, in on-screen order.
    public mutating func ingest(paragraphs: [String], at now: Double) -> [String] {
        let units: [(text: String, key: String)] = Segmenter.units(from: paragraphs).compactMap {
            let key = TextKey.key($0)
            return Self.isSpeakable(key) && TextKey.wordCount(ofKey: key) >= config.minWords ? ($0, key) : nil
        }
        if !primed {
            primed = true
            if !config.speakExistingOnStart {
                for unit in units { seen[unit.key] = now }
                return []
            }
        }
        seen = seen.filter { now - $0.value <= config.memory }

        var out: [String] = []
        var stillPending: [String: Double] = [:]
        for unit in units {
            if let match = matchSeen(unit.key) {
                seen[match] = now
                continue
            }
            let firstSeen = pending[unit.key] ?? fuzzyPending(unit.key) ?? now
            guard now - firstSeen >= config.settle else {
                stillPending[unit.key] = firstSeen
                continue
            }
            if let spokenPrefix = longestSpokenPrefix(of: unit.key) {
                // The sentence was spoken while still growing; speak only what was added.
                let rest = Self.remainder(of: unit.text, afterWords: TextKey.wordCount(ofKey: spokenPrefix))
                if TextKey.wordCount(ofKey: TextKey.key(rest)) >= 2 { out.append(rest) }
                seen[spokenPrefix] = nil
            } else {
                out.append(unit.text)
            }
            seen[unit.key] = now
        }
        pending = stillPending
        return out
    }

    /// At least two letters: filters separators, lone digits and OCR specks.
    static func isSpeakable(_ key: String) -> Bool {
        var letters = 0
        for ch in key where ch.isLetter { letters += 1; if letters >= 2 { return true } }
        return false
    }

    private func matchSeen(_ key: String) -> String? {
        if seen[key] != nil { return key }
        if longestSpokenPrefix(of: key) != nil { return nil }
        guard key.count >= 12 else { return nil }
        let length = Double(key.count)
        for candidate in seen.keys {
            let ratio = Double(candidate.count) / length
            guard ratio > 0.75, ratio < 1.34 else { continue }
            if TextKey.similarity(candidate, key) >= config.fuzzyThreshold { return candidate }
        }
        return nil
    }

    private func fuzzyPending(_ key: String) -> Double? {
        guard key.count >= 12 else { return nil }
        let words = TextKey.wordCount(ofKey: key)
        for (candidate, firstSeen) in pending
        where TextKey.wordCount(ofKey: candidate) == words && TextKey.similarity(candidate, key) >= 0.95 {
            return firstSeen
        }
        return nil
    }

    /// A remembered sentence of three or more words that `key` starts with and extends.
    private func longestSpokenPrefix(of key: String) -> String? {
        var best: String?
        for candidate in seen.keys
        where candidate.count < key.count && key.hasPrefix(candidate + " ")
            && TextKey.wordCount(ofKey: candidate) >= 3 && candidate.count > (best?.count ?? 0) {
            best = candidate
        }
        return best
    }

    /// `text` without its first `count` key-words.
    static func remainder(of text: String, afterWords count: Int) -> String {
        var consumed = 0
        var rest: [Substring] = []
        for token in text.split(whereSeparator: { $0.isWhitespace }) {
            if consumed >= count { rest.append(token) } else { consumed += TextKey.wordCount(ofKey: TextKey.key(String(token))) }
        }
        return rest.joined(separator: " ")
    }
}

/// Deduplication for text handed over with `skydive-voice speak`: drops the same text arriving again
/// within `window` seconds, e.g. when the same command is run twice.
public struct PushDeduper {
    public var window: Double
    private var recent: [String: Double] = [:]
    public init(window: Double = 60) { self.window = window }

    public mutating func shouldSpeak(_ text: String, at now: Double) -> Bool {
        recent = recent.filter { now - $0.value < window }
        let key = TextKey.key(text)
        guard !key.isEmpty else { return false }
        if recent[key] != nil { return false }
        recent[key] = now
        return true
    }
}
