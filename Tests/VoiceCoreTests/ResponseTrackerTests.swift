import Testing
@testable import VoiceCore

@Suite struct ResponseTrackerTests {
    /// Reference wrapper so `#expect` can call the mutating tracker.
    final class Box {
        var tracker: ResponseTracker
        init(_ t: ResponseTracker) { tracker = t }
        func ingest(paragraphs: [String], at now: Double) -> [String] { tracker.ingest(paragraphs: paragraphs, at: now) }
        func reset() { tracker.reset() }
    }

    private func tracker(settle: Double = 1.0, speakExisting: Bool = false) -> Box {
        Box(ResponseTracker(config: TrackerConfig(settle: settle, speakExistingOnStart: speakExisting)))
    }

    @Test func textVisibleAtStartIsBaselineAndNotSpoken() {
        let t = tracker()
        #expect(t.ingest(paragraphs: ["Old answer that was already here."], at: 0).isEmpty)
        #expect(t.ingest(paragraphs: ["Old answer that was already here."], at: 5).isEmpty)
    }

    @Test func speakExistingOnStartReadsVisibleTextAfterSettling() {
        let t = tracker(speakExisting: true)
        #expect(t.ingest(paragraphs: ["Already visible."], at: 0).isEmpty)
        #expect(t.ingest(paragraphs: ["Already visible."], at: 1.0) == ["Already visible."])
    }

    @Test func newTextIsSpokenOnlyAfterItStopsChanging() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        #expect(t.ingest(paragraphs: ["The answer"], at: 1.0).isEmpty)
        #expect(t.ingest(paragraphs: ["The answer is forty"], at: 1.5).isEmpty)
        #expect(t.ingest(paragraphs: ["The answer is forty two."], at: 2.0).isEmpty)
        #expect(t.ingest(paragraphs: ["The answer is forty two."], at: 2.6).isEmpty)
        #expect(t.ingest(paragraphs: ["The answer is forty two."], at: 3.0) == ["The answer is forty two."])
    }

    @Test func finishedSentenceIsSpokenWhileNextOneStillStreams() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["First sentence is done. Second is st"], at: 1.0)
        let out = t.ingest(paragraphs: ["First sentence is done. Second is still gro"], at: 2.0)
        #expect(out == ["First sentence is done."])
    }

    @Test func sameTextIsNeverSpokenTwiceWhileVisible() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["Say this once."], at: 1)
        #expect(t.ingest(paragraphs: ["Say this once."], at: 2) == ["Say this once."])
        for i in 3..<20 { #expect(t.ingest(paragraphs: ["Say this once."], at: Double(i)).isEmpty) }
    }

    @Test func ocrJitterOfSpokenTextIsNotRespoken() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["The deployment finished without any errors today."], at: 1)
        _ = t.ingest(paragraphs: ["The deployment finished without any errors today."], at: 2)
        #expect(t.ingest(paragraphs: ["The deployrnent finished without any errors today."], at: 3).isEmpty)
        #expect(t.ingest(paragraphs: ["The deployrnent finished without any errors today."], at: 5).isEmpty)
    }

    @Test func scrollingSpokenTextBackIntoViewDoesNotRepeatIt() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["Paragraph one is here."], at: 1)
        _ = t.ingest(paragraphs: ["Paragraph one is here."], at: 2)
        _ = t.ingest(paragraphs: ["Something else entirely now."], at: 3)
        _ = t.ingest(paragraphs: ["Something else entirely now."], at: 4)
        #expect(t.ingest(paragraphs: ["Paragraph one is here."], at: 5).isEmpty)
        #expect(t.ingest(paragraphs: ["Paragraph one is here."], at: 7).isEmpty)
    }

    @Test func memoryExpiresSoARepeatedSentenceCanBeSpokenMuchLater() {
        let t = Box(ResponseTracker(config: TrackerConfig(settle: 1.0, memory: 60)))
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["All tests passed."], at: 1)
        #expect(t.ingest(paragraphs: ["All tests passed."], at: 2) == ["All tests passed."])
        _ = t.ingest(paragraphs: [], at: 3)
        _ = t.ingest(paragraphs: ["All tests passed."], at: 100)
        #expect(t.ingest(paragraphs: ["All tests passed."], at: 101) == ["All tests passed."])
    }

    @Test func sentenceSpokenEarlyThenExtendedSpeaksOnlyTheRest() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["The build takes about five minutes"], at: 1)
        #expect(t.ingest(paragraphs: ["The build takes about five minutes"], at: 2) == ["The build takes about five minutes"])
        _ = t.ingest(paragraphs: ["The build takes about five minutes on a cold cache."], at: 3)
        #expect(t.ingest(paragraphs: ["The build takes about five minutes on a cold cache."], at: 4) == ["on a cold cache."])
    }

    @Test func newUnitsAreSpokenInScreenOrder() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["Alpha goes first.", "Beta goes second."], at: 1)
        #expect(t.ingest(paragraphs: ["Alpha goes first.", "Beta goes second."], at: 2)
                == ["Alpha goes first.", "Beta goes second."])
    }

    @Test func noiseWithoutLettersIsIgnored() {
        let t = tracker()
        _ = t.ingest(paragraphs: [], at: 0)
        _ = t.ingest(paragraphs: ["—", "|", "1"], at: 1)
        #expect(t.ingest(paragraphs: ["—", "|", "1"], at: 2).isEmpty)
    }

    @Test func resetForgetsEverythingAndRebaselines() {
        let t = tracker()
        _ = t.ingest(paragraphs: ["Visible."], at: 0)
        t.reset()
        #expect(t.ingest(paragraphs: ["Fresh text here."], at: 10).isEmpty)
        #expect(t.ingest(paragraphs: ["Fresh text here."], at: 12).isEmpty)
    }
}
