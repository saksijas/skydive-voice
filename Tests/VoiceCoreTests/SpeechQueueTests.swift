import Foundation
import Testing
@testable import VoiceCore

@MainActor final class FakeSpeaker: SpeechProvider {
    let name: String
    var spoken: [String] = []
    var failWith: Error?
    var holdOpen = false
    var active = 0
    var maxActive = 0
    var stopCalls = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(_ name: String = "fake") { self.name = name }

    func speak(_ text: String) async throws {
        if let failWith { throw failWith }
        active += 1; maxActive = max(maxActive, active)
        spoken.append(text)
        if holdOpen { await withCheckedContinuation { waiters.append($0) } } else { await Task.yield() }
        active -= 1
    }

    func stop() {
        stopCalls += 1
        let w = waiters; waiters = []
        w.forEach { $0.resume() }
    }
}

@MainActor @Suite struct SpeechQueueTests {
    @Test func speaksItemsInOrderOneAtATime() async {
        let speaker = FakeSpeaker()
        let queue = SpeechQueue(primary: { speaker }, fallback: nil)
        queue.enqueue("First."); queue.enqueue("Second."); queue.enqueue("Third.")
        await queue.waitUntilIdle()
        #expect(speaker.spoken == ["First.", "Second.", "Third."])
        #expect(speaker.maxActive == 1)
    }

    @Test func stopAllDropsEverythingQueuedAndStopsTheSpeaker() async {
        let speaker = FakeSpeaker(); speaker.holdOpen = true
        let queue = SpeechQueue(primary: { speaker }, fallback: nil)
        queue.enqueue("First."); queue.enqueue("Second.")
        while speaker.spoken.isEmpty { await Task.yield() }
        queue.stopAll()
        await queue.waitUntilIdle()
        #expect(speaker.spoken == ["First."])
        #expect(speaker.stopCalls >= 1)
        #expect(queue.pendingCount == 0)
    }

    @Test func skipCurrentMovesOnToTheNextItem() async {
        let speaker = FakeSpeaker(); speaker.holdOpen = true
        let queue = SpeechQueue(primary: { speaker }, fallback: nil)
        queue.enqueue("First."); queue.enqueue("Second.")
        while speaker.spoken.count < 1 { await Task.yield() }
        queue.skipCurrent()
        while speaker.spoken.count < 2 { await Task.yield() }
        queue.skipCurrent()
        await queue.waitUntilIdle()
        #expect(speaker.spoken == ["First.", "Second."])
    }

    @Test func cloudFailureFallsBackToLocalSpeechAndReportsWhy() async {
        let cloud = FakeSpeaker("cloud"); cloud.failWith = ElevenLabsError.http(status: 500, message: "boom")
        let local = FakeSpeaker("local")
        let queue = SpeechQueue(primary: { cloud }, fallback: local)
        var failures: [String] = []
        queue.onEvent = { if case .failed(let message) = $0 { failures.append(message) } }
        queue.enqueue("Read me anyway.")
        await queue.waitUntilIdle()
        #expect(local.spoken == ["Read me anyway."])
        #expect(failures.count == 1)
        #expect(failures.first?.contains("boom") == true)
    }

    @Test func longTextIsSpokenInBoundedChunks() async {
        let speaker = FakeSpeaker()
        let queue = SpeechQueue(primary: { speaker }, fallback: nil, maxChunk: 60)
        let text = (1...12).map { "Sentence number \($0) is here." }.joined(separator: " ")
        queue.enqueue(text)
        await queue.waitUntilIdle()
        #expect(speaker.spoken.count > 1)
        #expect(speaker.spoken.allSatisfy { $0.count <= 60 })
        #expect(speaker.spoken.joined(separator: " ") == text)
    }

    @Test func eventsReportWhatIsBeingSpoken() async {
        let speaker = FakeSpeaker()
        let queue = SpeechQueue(primary: { speaker }, fallback: nil)
        var events: [SpeechQueue.Event] = []
        queue.onEvent = { events.append($0) }
        queue.enqueue("Hello.")
        await queue.waitUntilIdle()
        #expect(events == [.started("Hello.", provider: "fake"), .idle])
    }
}

@MainActor @Suite struct WatchPipelineTests {
    final class ScriptedSource: TextSource {
        var frames: [Result<[String], Error>]
        init(_ frames: [Result<[String], Error>]) { self.frames = frames }
        func snapshot() async throws -> [String] { try frames.removeFirst().get() }
    }
    struct Boom: Error, LocalizedError { var errorDescription: String? { "capture failed" } }

    @Test func emitsNewSentencesOnceTheySettle() async {
        var now = 0.0
        var spoken: [String] = []
        let source = ScriptedSource([.success([]), .success(["Fresh reply."]), .success(["Fresh reply."]), .success(["Fresh reply."])])
        let pipeline = WatchPipeline(source: source, config: TrackerConfig(settle: 1.0), clock: { now }, emit: { spoken.append($0) })
        for _ in 0..<4 { await pipeline.step(); now += 1 }
        #expect(spoken == ["Fresh reply."])
        #expect(pipeline.lastError == nil)
    }

    @Test func aFailedSnapshotIsReportedAndDoesNotForgetWhatWasRead() async {
        var now = 0.0
        var spoken: [String] = []
        let source = ScriptedSource([.success([]), .success(["Keep me."]), .success(["Keep me."]), .failure(Boom()), .success(["Keep me."])])
        let pipeline = WatchPipeline(source: source, config: TrackerConfig(settle: 1.0), clock: { now }, emit: { spoken.append($0) })
        for _ in 0..<3 { await pipeline.step(); now += 1 }
        await pipeline.step(); now += 1
        #expect(pipeline.lastError == "capture failed")
        await pipeline.step()
        #expect(spoken == ["Keep me."])
        #expect(pipeline.lastError == nil)
    }
}
