import CoreGraphics
import Testing
@testable import VoiceMac

@Suite struct WindowMatchTests {
    private let target = CGRect(x: 100, y: 80, width: 640, height: 240)

    @Test func picksTheOneWindowWithTheSameFrame() {
        let frames = [CGRect(x: 0, y: 0, width: 1728, height: 1117), CGRect(x: 101, y: 80, width: 640, height: 239)]
        #expect(WindowMatch.index(of: target, in: frames) == 1)
    }

    @Test func refusesWhenNoWindowHasThatFrame() {
        #expect(WindowMatch.index(of: target, in: [CGRect(x: 300, y: 80, width: 640, height: 240)]) == nil)
    }

    @Test func refusesWhenTwoWindowsShareTheFrameRatherThanGuess() {
        #expect(WindowMatch.index(of: target, in: [target, target]) == nil)
    }
}
