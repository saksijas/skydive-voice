import Foundation

/// A platform-neutral copy of an accessibility subtree: role, optional text value, children.
public struct TextNode: Equatable, Sendable {
    public var role: String
    public var value: String?
    public var children: [TextNode]
    public init(role: String, value: String? = nil, children: [TextNode] = []) {
        self.role = role; self.value = value; self.children = children
    }
}

/// Turns an accessibility tree into paragraphs. Web-based apps expose every inline run (bold,
/// link, plain) as its own text element, so runs that share a parent are joined back together.
public enum TextTree {
    public static let textRole = "AXStaticText"
    /// Menus are app chrome; text inputs hold what the user is typing, which must not be read back.
    public static let skippedRoles: Set<String> = [
        "AXMenuBar", "AXMenu", "AXMenuItem", "AXMenuBarItem", "AXTextArea", "AXTextField", "AXComboBox",
    ]
    private static let noSpaceBefore: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "%", "…", "’", "”"]

    public static func paragraphs(in root: TextNode) -> [String] {
        var out: [String] = []
        walk(root, into: &out)
        return out
    }

    private static func walk(_ node: TextNode, into out: inout [String]) {
        if skippedRoles.contains(node.role) { return }
        if node.role == textRole {
            append(runs: [node.value ?? ""], to: &out)
            return
        }
        guard node.children.contains(where: { $0.role == textRole }) else {
            for child in node.children { walk(child, into: &out) }
            return
        }
        // A block: join its text children and inline wrappers; nested blocks are emitted on their own.
        var runs: [String] = []
        for child in node.children {
            if skippedRoles.contains(child.role) { continue }
            if child.role == textRole {
                runs.append(child.value ?? "")
            } else if textLeafCount(child) <= 1 {
                runs.append(contentsOf: leaves(child))
            } else {
                append(runs: runs, to: &out)
                runs = []
                walk(child, into: &out)
            }
        }
        append(runs: runs, to: &out)
    }

    private static func textLeafCount(_ node: TextNode) -> Int {
        if skippedRoles.contains(node.role) { return 0 }
        if node.role == textRole { return 1 }
        return node.children.reduce(0) { $0 + textLeafCount($1) }
    }

    private static func leaves(_ node: TextNode) -> [String] {
        if skippedRoles.contains(node.role) { return [] }
        if node.role == textRole { return [node.value ?? ""] }
        return node.children.flatMap(leaves)
    }

    private static func append(runs: [String], to out: inout [String]) {
        var joined = ""
        for run in runs where !run.isEmpty {
            if let last = joined.last, let first = run.first,
               !last.isWhitespace, !first.isWhitespace, !noSpaceBefore.contains(first) {
                joined.append(" ")
            }
            joined.append(run)
        }
        let text = TextKey.normalize(joined)
        if !text.isEmpty { out.append(text) }
    }
}
