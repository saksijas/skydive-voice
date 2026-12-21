import Foundation

/// Text comparison helpers shared by every text source.
public enum TextKey {
    /// Collapses all whitespace runs to single spaces and trims. Keeps case and punctuation.
    public static func normalize(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Comparison key: lowercased, diacritics folded, only letters and digits, single spaces.
    /// Two renderings of the same sentence that differ in punctuation or spacing get the same key.
    public static func key(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var out = ""
        var pendingSpace = false
        for ch in folded {
            if ch.isLetter || ch.isNumber {
                if pendingSpace && !out.isEmpty { out.append(" ") }
                pendingSpace = false
                out.append(contentsOf: ch.lowercased())
            } else {
                pendingSpace = true
            }
        }
        return out
    }

    public static func wordCount(ofKey key: String) -> Int {
        key.isEmpty ? 0 : key.split(separator: " ").count
    }

    /// Dice coefficient over character trigrams, 0...1. Tolerates the small character-level
    /// differences OCR produces between two frames of the same text.
    public static func similarity(_ a: String, _ b: String) -> Double {
        if a == b { return 1 }
        let ta = trigrams(a), tb = trigrams(b)
        if ta.total == 0 || tb.total == 0 { return 0 }
        var common = 0
        for (gram, countA) in ta.counts {
            if let countB = tb.counts[gram] { common += min(countA, countB) }
        }
        return 2 * Double(common) / Double(ta.total + tb.total)
    }

    private static func trigrams(_ s: String) -> (counts: [UInt64: Int], total: Int) {
        let scalars = Array(s.unicodeScalars)
        guard scalars.count >= 3 else { return ([:], 0) }
        var counts: [UInt64: Int] = [:]
        counts.reserveCapacity(scalars.count)
        for i in 0...(scalars.count - 3) {
            let gram = (UInt64(scalars[i].value) << 42) ^ (UInt64(scalars[i + 1].value) << 21) ^ UInt64(scalars[i + 2].value)
            counts[gram, default: 0] += 1
        }
        return (counts, scalars.count - 2)
    }
}
