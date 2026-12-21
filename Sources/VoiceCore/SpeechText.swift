import Foundation

public enum CodeBlockMode: String, Codable, Sendable, CaseIterable {
    case announce, skip, read
}

/// Prepares text for a speech synthesizer.
public enum SpeechText {
    /// Markdown (as agents emit it) to plain sentences. One output line per non-empty input line.
    public static func speakable(fromMarkdown md: String, codeBlocks: CodeBlockMode = .announce) -> String {
        var out: [String] = []
        var inCode = false
        for rawLine in md.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inCode.toggle()
                if inCode && codeBlocks == .announce { out.append("Code block.") }
                continue
            }
            if inCode {
                if codeBlocks == .read && !trimmed.isEmpty { out.append(trimmed) }
                continue
            }
            var line = trimmed
            if matches(line, #"^\|?[\s:|-]*-[\s:|-]*\|?$"#) { continue }             // rules, table separators
            if matches(line, #"^(\*\s*){3,}$|^(_\s*){3,}$"#) { continue }
            line = replace(line, #"^#{1,6}\s+"#, "")
            line = replace(line, #"^(>\s?)+"#, "")
            line = replace(line, #"^[-*+]\s+(\[[ xX]\]\s+)?"#, "")
            line = replace(line, #"!\[([^\]]*)\]\([^)]*\)"#, "$1")
            line = replace(line, #"\[([^\]]+)\]\([^)]*\)"#, "$1")
            line = replace(line, #"https?://[^\s)>\]]+"#, "link")
            line = replace(line, #"<[^>\s][^>]*>"#, "")
            line = replace(line, #"`+"#, "")
            line = replace(line, #"\*+|~~"#, "")
            line = replace(line, #"(?<![A-Za-z0-9])_+(?=\S)|(?<=\S)_+(?![A-Za-z0-9])"#, "")
            if line.contains("|") {
                line = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined(separator: ", ")
            }
            line = TextKey.normalize(line)
            if !line.isEmpty { out.append(line) }
        }
        return out.joined(separator: "\n")
    }

    /// Splits text into pieces of at most `maxChars`, at sentence boundaries where possible,
    /// otherwise at word boundaries. Keeps every request to a speech provider small.
    public static func chunks(_ text: String, maxChars: Int) -> [String] {
        let limit = max(1, maxChars)
        var pieces: [String] = []
        for sentence in Segmenter.units(from: text.components(separatedBy: .newlines)) {
            if sentence.count <= limit { pieces.append(sentence); continue }
            var current = ""
            for word in sentence.split(separator: " ") {
                var w = Substring(word)
                while w.count > limit {
                    if !current.isEmpty { pieces.append(current); current = "" }
                    pieces.append(String(w.prefix(limit)))
                    w = w.dropFirst(limit)
                }
                if current.isEmpty { current = String(w) }
                else if current.count + 1 + w.count <= limit { current += " " + w }
                else { pieces.append(current); current = String(w) }
            }
            if !current.isEmpty { pieces.append(current) }
        }
        var out: [String] = []
        for piece in pieces {
            if let last = out.last, last.count + 1 + piece.count <= limit, endsSentence(last) {
                out[out.count - 1] = last + " " + piece
            } else {
                out.append(piece)
            }
        }
        return out
    }

    private static func endsSentence(_ s: String) -> Bool {
        guard let last = s.last else { return false }
        return ".!?…\"')".contains(last)
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}
