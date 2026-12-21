import Foundation
import Testing
@testable import VoiceCore

@Suite struct LedgerAndInboxTests {
    @Test func ledgerDropsSentencesAnotherSourceAlreadySpoke() {
        var ledger = SpokenLedger(window: 120)
        #expect(ledger.filterNew(["The migration finished without errors."], source: "window", at: 0) == ["The migration finished without errors."])
        let pushed = ledger.filterNew(["The migration finished without errors.", "Next I will run the tests."], source: "push:cli", at: 20)
        #expect(pushed == ["Next I will run the tests."])
    }

    @Test func ledgerLetsTheSameSourceRepeatAndForgetsAfterTheWindow() {
        var ledger = SpokenLedger(window: 120)
        _ = ledger.filterNew(["All checks passed on the branch."], source: "push:cli", at: 0)
        #expect(ledger.filterNew(["All checks passed on the branch."], source: "push:cli", at: 30) == ["All checks passed on the branch."])
        #expect(ledger.filterNew(["All checks passed on the branch."], source: "window", at: 500) == ["All checks passed on the branch."])
    }

    @Test func ledgerMatchesDespiteSmallRecognitionDifferences() {
        var ledger = SpokenLedger(window: 120)
        _ = ledger.filterNew(["The deployrnent finished without any errors today"], source: "window", at: 0)
        #expect(ledger.filterNew(["The deployment finished without any errors today."], source: "push:cli", at: 5).isEmpty)
    }

    @Test func trackerIgnoresFragmentsShorterThanTheMinimum() {
        var tracker = ResponseTracker(config: TrackerConfig(settle: 0, minWords: 3))
        _ = tracker.ingest(paragraphs: [], at: 0)
        let out = tracker.ingest(paragraphs: ["2m ago", "Thinking", "The answer is ready now."], at: 1)
        #expect(out == ["The answer is ready now."])
    }

    @Test func inboxMessagesRoundTripAsOneLine() throws {
        let request = InboxRequest(cmd: .speak, text: "Line one\nLine two", source: "cli")
        let line = try InboxProtocol.encode(request)
        #expect(line.last == UInt8(ascii: "\n"))
        #expect(line.dropLast().allSatisfy { $0 != UInt8(ascii: "\n") })
        #expect(try InboxProtocol.decodeRequest(line) == request)
        let reply = InboxReply(ok: true, status: "queued")
        #expect(try InboxProtocol.decodeReply(InboxProtocol.encode(reply)) == reply)
    }

    @Test func inboxRejectsOversizedAndUnknownMessages() {
        let big = Data(repeating: UInt8(ascii: "a"), count: InboxProtocol.maxBytes + 1)
        #expect(throws: InboxProtocolError.tooLarge) { try InboxProtocol.decodeRequest(big) }
        #expect(throws: InboxProtocolError.malformed) { try InboxProtocol.decodeRequest(Data(#"{"v":1,"cmd":"rm -rf"}"#.utf8)) }
        #expect(throws: InboxProtocolError.unsupportedVersion) { try InboxProtocol.decodeRequest(Data(#"{"v":99,"cmd":"speak","text":"x"}"#.utf8)) }
    }

    @Test func socketPathFallsBackWhenItWouldExceedTheSystemLimit() {
        #expect(InboxPaths.socketPath(appSupport: "/Users/me/Library/Application Support", tmp: "/tmp", uid: 501)
                == "/Users/me/Library/Application Support/SkydiveVoice/inbox.sock")
        let long = "/Users/" + String(repeating: "x", count: 90) + "/Library/Application Support"
        #expect(InboxPaths.socketPath(appSupport: long, tmp: "/tmp", uid: 501) == "/tmp/skydive-voice-501/inbox.sock")
    }
}
