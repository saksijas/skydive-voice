import Testing
@testable import VoiceCore

@Suite struct TextKeyTests {
    @Test func keyIgnoresCasePunctuationAndSpacing() {
        #expect(TextKey.key("  Hello,   World! ") == "hello world")
        #expect(TextKey.key("Héllo — wörld…") == "hello world")
    }

    @Test func keyOfPunctuationOnlyIsEmpty() {
        #expect(TextKey.key(" … — !! ") == "")
    }

    @Test func normalizeCollapsesWhitespaceButKeepsPunctuation() {
        #expect(TextKey.normalize("  A  b,\n c.  ") == "A b, c.")
    }

    @Test func similarityIsOneForEqualAndLowForUnrelated() {
        #expect(TextKey.similarity("the quick brown fox", "the quick brown fox") == 1)
        #expect(TextKey.similarity("the quick brown fox", "completely different words here") < 0.3)
    }

    @Test func similarityToleratesSmallOCRJitter() {
        let a = TextKey.key("The deployment finished without any errors today")
        let b = TextKey.key("The deployrnent finished without any errors today")
        #expect(TextKey.similarity(a, b) > 0.86)
    }
}
