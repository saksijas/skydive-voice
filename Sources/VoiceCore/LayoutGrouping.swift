import Foundation

/// One recognized line of text with its box in normalized image coordinates
/// (0...1, origin at the top-left, y grows downward).
public struct OCRLine: Equatable, Sendable {
    public var text: String
    public var x, y, width, height: Double
    public init(text: String, x: Double, y: Double, width: Double, height: Double) {
        self.text = text; self.x = x; self.y = y; self.width = width; self.height = height
    }
}

/// Groups OCR lines into paragraphs using only geometry, so a sentence that wraps over several
/// lines is spoken as one sentence and unrelated labels stay separate.
public enum LayoutGrouping {
    public static func paragraphs(from lines: [OCRLine]) -> [String] {
        let sorted = lines
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty && $0.height > 0 }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        var groups: [[OCRLine]] = []
        for line in sorted {
            if let idx = groups.lastIndex(where: { continues($0[$0.count - 1], line) }) {
                groups[idx].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups.map { TextKey.normalize($0.map(\.text).joined(separator: " ")) }
    }

    /// True when `below` is the next wrapped line of the paragraph ending in `above`.
    private static func continues(_ above: OCRLine, _ below: OCRLine) -> Bool {
        let minH = min(above.height, below.height), maxH = max(above.height, below.height)
        guard minH / maxH >= 0.7 else { return false }                      // same text size
        guard below.y >= above.y + 0.5 * above.height else { return false } // not the same row
        let gap = below.y - (above.y + above.height)
        guard gap <= 0.75 * minH else { return false }                      // no blank line between
        let overlap = min(above.x + above.width, below.x + below.width) - max(above.x, below.x)
        return overlap > 0                                                  // same column
    }
}
