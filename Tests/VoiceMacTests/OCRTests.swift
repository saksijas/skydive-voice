import CoreGraphics
import Foundation
import Testing
@testable import VoiceCore
@testable import VoiceMac

// Every image in these tests is drawn in memory from fixed strings. Nothing is captured from the screen.
@Suite struct OCRTests {
    private func close(_ a: String, _ b: String) -> Bool { TextKey.similarity(TextKey.key(a), TextKey.key(b)) > 0.9 }

    @Test func recognizesSyntheticTextAndJoinsWrappedLinesIntoParagraphs() throws {
        let image = SyntheticText.image(paragraphs: [
            ["The deployment finished", "without any errors today."],
            ["Second paragraph here."],
        ])
        let paragraphs = LayoutGrouping.paragraphs(from: try TextRecognizer.recognize(image))
        try #require(paragraphs.count == 2)
        #expect(close(paragraphs[0], "The deployment finished without any errors today."))
        #expect(close(paragraphs[1], "Second paragraph here."))
    }

    @Test func blankImageYieldsNoText() throws {
        #expect(try TextRecognizer.recognize(SyntheticText.image(paragraphs: [])).isEmpty)
    }

    @Test func lightTextOnATransparentOverlayIsStillRead() throws {
        let image = SyntheticText.image(paragraphs: [["Overlay note for the user."]],
                                        foreground: CGColor(gray: 1, alpha: 1), background: nil)
        let paragraphs = LayoutGrouping.paragraphs(from: try TextRecognizer.recognize(image))
        try #require(paragraphs.count == 1)
        #expect(close(paragraphs[0], "Overlay note for the user."))
    }

    @Test func fingerprintIsStableForTheSamePixelsAndChangesWithTheText() {
        let a1 = ImageFingerprint.make(SyntheticText.image(paragraphs: [["The answer is forty two."]]))
        let a2 = ImageFingerprint.make(SyntheticText.image(paragraphs: [["The answer is forty two."]]))
        let b = ImageFingerprint.make(SyntheticText.image(paragraphs: [["The answer is forty two!"]]))
        #expect(a1 == a2)
        #expect(a1.hash != b.hash)
        #expect(!a1.isBlank)
    }

    @Test func fullyTransparentImageIsBlank() {
        #expect(ImageFingerprint.make(SyntheticText.image(paragraphs: [], background: nil)).isBlank)
    }
}
