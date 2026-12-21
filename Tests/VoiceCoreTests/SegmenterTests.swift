import Testing
@testable import VoiceCore

@Suite struct SegmenterTests {
    @Test func splitsSentencesOnTerminators() {
        #expect(Segmenter.sentences(in: "First one. Second one! Third one? Yes.")
                == ["First one.", "Second one!", "Third one?", "Yes."])
    }

    @Test func doesNotSplitDecimalsFileNamesOrAbbreviations() {
        #expect(Segmenter.sentences(in: "Version 3.14 of main.swift is ready, e.g. for Dr. Smith. Done.")
                == ["Version 3.14 of main.swift is ready, e.g. for Dr. Smith.", "Done."])
    }

    @Test func keepsUnterminatedTailAsItsOwnUnit() {
        #expect(Segmenter.sentences(in: "Complete sentence. And a growing tai")
                == ["Complete sentence.", "And a growing tai"])
    }

    @Test func unitsKeepParagraphBoundaries() {
        #expect(Segmenter.units(from: ["Copy", "Hello there. How are you?", "  "])
                == ["Copy", "Hello there.", "How are you?"])
    }

    @Test func softLineBreaksInsideParagraphBecomeSpaces() {
        #expect(Segmenter.sentences(in: "A sentence that\nwraps lines. Next.")
                == ["A sentence that wraps lines.", "Next."])
    }
}
