import Testing
@testable import VoiceCore

@Suite struct LayoutGroupingTests {
    private func line(_ t: String, x: Double = 0.1, y: Double, w: Double = 0.6, h: Double = 0.03) -> OCRLine {
        OCRLine(text: t, x: x, y: y, width: w, height: h)
    }

    @Test func wrappedLinesJoinIntoOneParagraph() {
        let lines = [line("The answer is that", y: 0.10), line("it depends on context.", y: 0.135)]
        #expect(LayoutGrouping.paragraphs(from: lines) == ["The answer is that it depends on context."])
    }

    @Test func largeVerticalGapStartsNewParagraph() {
        let lines = [line("First paragraph.", y: 0.10), line("Second paragraph.", y: 0.22)]
        #expect(LayoutGrouping.paragraphs(from: lines) == ["First paragraph.", "Second paragraph."])
    }

    @Test func differentTextSizeStartsNewParagraph() {
        let lines = [line("Heading", y: 0.10, h: 0.06), line("Body text follows.", y: 0.165, h: 0.03)]
        #expect(LayoutGrouping.paragraphs(from: lines) == ["Heading", "Body text follows."])
    }

    @Test func sideBySideLabelsStaySeparate() {
        let lines = [line("Copy", x: 0.1, y: 0.5, w: 0.05), line("Retry", x: 0.3, y: 0.5, w: 0.05)]
        #expect(LayoutGrouping.paragraphs(from: lines) == ["Copy", "Retry"])
    }

    @Test func inputOrderDoesNotMatter() {
        let lines = [line("second line.", y: 0.135), line("First line then", y: 0.10)]
        #expect(LayoutGrouping.paragraphs(from: lines) == ["First line then second line."])
    }
}
