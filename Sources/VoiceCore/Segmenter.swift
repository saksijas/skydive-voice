import Foundation

/// Splits paragraphs into speakable units (sentences). Deterministic and dependency-free so the
/// same text always produces the same units, which the tracker relies on for deduplication.
public enum Segmenter {
    private static let terminators: Set<Character> = [".", "!", "?", "…"]
    private static let closers: Set<Character> = ["\"", "'", ")", "]", "”", "’", "»"]
    private static let abbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "prof", "sr", "jr", "st", "vs", "no", "fig", "approx", "inc", "ltd", "co",
        "e.g", "i.e", "eg", "ie",
    ]

    /// Sentences of one paragraph. Line breaks inside the paragraph are treated as spaces.
    /// An unterminated tail is returned as its own unit.
    public static func sentences(in paragraph: String) -> [String] {
        let chars = Array(TextKey.normalize(paragraph))
        var out: [String] = []
        var start = 0
        var i = 0
        func flush(upTo end: Int) {
            let s = String(chars[start..<end]).trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { out.append(s) }
            start = end
        }
        while i < chars.count {
            guard terminators.contains(chars[i]) else { i += 1; continue }
            var end = i + 1
            while end < chars.count, terminators.contains(chars[end]) || closers.contains(chars[end]) { end += 1 }
            if end >= chars.count { break }
            guard chars[end] == " " else { i = end; continue }
            let next = end + 1 < chars.count ? chars[end + 1] : " "
            if next.isLowercase { i = end; continue }
            if chars[i] == "." {
                let current = String(chars[start..<i]).trimmingCharacters(in: .whitespaces)
                let lastWord = current.split(separator: " ").last.map { $0.lowercased() } ?? ""
                let isInitial = lastWord.count == 1 && (current.last?.isUppercase ?? false)
                let isListNumber = !current.isEmpty && current.count <= 3 && current.allSatisfy(\.isNumber)
                if abbreviations.contains(lastWord) || isInitial || isListNumber { i = end; continue }
            }
            flush(upTo: end)
            i = end
        }
        flush(upTo: chars.count)
        return out
    }

    /// Units for a list of paragraphs, in order. Empty paragraphs are dropped.
    public static func units(from paragraphs: [String]) -> [String] {
        paragraphs.flatMap { sentences(in: $0) }
    }
}
