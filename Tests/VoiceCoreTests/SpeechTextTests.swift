import Testing
@testable import VoiceCore

@Suite struct SpeechTextTests {
    @Test func stripsMarkdownEmphasisHeadingsAndBullets() {
        let md = "## Result\n\n- **Build** passed\n- _Tests_ passed with `swift test`"
        #expect(SpeechText.speakable(fromMarkdown: md) == "Result\nBuild passed\nTests passed with swift test")
    }

    @Test func linksKeepTheirTextAndBareURLsBecomeTheWordLink() {
        #expect(SpeechText.speakable(fromMarkdown: "See [the docs](https://example.com/a/b) or https://example.com/x?y=1 now")
                == "See the docs or link now")
    }

    @Test func codeBlocksAreAnnouncedNotRead() {
        let md = "Run this:\n```bash\nrm -rf build\n```\nThen retry."
        #expect(SpeechText.speakable(fromMarkdown: md) == "Run this:\nCode block.\nThen retry.")
    }

    @Test func codeBlocksCanBeSkippedOrRead() {
        let md = "A\n```\nlet x = 1\n```\nB"
        #expect(SpeechText.speakable(fromMarkdown: md, codeBlocks: .skip) == "A\nB")
        #expect(SpeechText.speakable(fromMarkdown: md, codeBlocks: .read) == "A\nlet x = 1\nB")
    }

    @Test func chunksStayUnderLimitAndSplitAtSentences() {
        let text = "One sentence here. Two sentences here. Three sentences here."
        let chunks = SpeechText.chunks(text, maxChars: 40)
        #expect(chunks == ["One sentence here. Two sentences here.", "Three sentences here."])
    }

    @Test func overlongSentenceIsSplitAtWordBoundaries() {
        let chunks = SpeechText.chunks("aaaa bbbb cccc dddd eeee", maxChars: 10)
        #expect(chunks == ["aaaa bbbb", "cccc dddd", "eeee"])
        #expect(chunks.allSatisfy { $0.count <= 10 })
    }

    @Test func pushDeduperDropsRepeatWithinWindowOnly() {
        var d = PushDeduper(window: 30)
        let first = d.shouldSpeak("Finished the task.", at: 0)
        let repeatSoon = d.shouldSpeak("finished the task", at: 10)
        let other = d.shouldSpeak("A different message.", at: 11)
        let repeatLater = d.shouldSpeak("Finished the task.", at: 45)
        #expect(first)
        #expect(!repeatSoon)
        #expect(other)
        #expect(repeatLater)
    }
}
