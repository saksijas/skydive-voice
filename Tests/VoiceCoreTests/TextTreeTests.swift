import Testing
@testable import VoiceCore

@Suite struct TextTreeTests {
    private func text(_ s: String) -> TextNode { TextNode(role: "AXStaticText", value: s) }
    private func group(_ kids: [TextNode], role: String = "AXGroup") -> TextNode { TextNode(role: role, children: kids) }

    @Test func inlineRunsOfOneBlockJoinIntoOneParagraph() {
        let para = group([text("This is "), group([text("bold")]), text(" text.")])
        #expect(TextTree.paragraphs(in: group([para])) == ["This is bold text."])
    }

    @Test func siblingBlocksStaySeparateParagraphs() {
        let tree = group([group([text("First.")]), group([text("Second.")])])
        #expect(TextTree.paragraphs(in: tree) == ["First.", "Second."])
    }

    @Test func adjacentWordsWithoutWhitespaceGetASpaceButPunctuationDoesNot() {
        #expect(TextTree.paragraphs(in: group([text("Copy"), text("Retry")])) == ["Copy Retry"])
        #expect(TextTree.paragraphs(in: group([text("Done"), text(", really.")])) == ["Done, really."])
    }

    @Test func menusAndTextInputsAreSkipped() {
        let tree = group([
            group([text("File")], role: "AXMenuBar"),
            TextNode(role: "AXTextArea", value: "what the user is typing"),
            group([text("Assistant reply.")]),
        ])
        #expect(TextTree.paragraphs(in: tree) == ["Assistant reply."])
    }
}
