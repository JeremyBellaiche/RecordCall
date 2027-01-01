import Foundation
import Testing
@testable import RecordCallCore

private func tone(_ seconds: Double) -> [Float] {
    (0..<Int(seconds * 16_000)).map { 0.2 * sin(Float($0) * 0.2) }
}

private func quiet(_ seconds: Double) -> [Float] {
    [Float](repeating: 0, count: Int(seconds * 16_000))
}

@Test func silenceProducesNoUtterance() {
    var detector = UtteranceDetector()
    #expect(detector.feed(quiet(5), at: 0).isEmpty)
    #expect(detector.flush() == nil)
    #expect(!detector.isSpeaking)
}

@Test func speechThenSilenceEmitsOneUtterance() throws {
    var detector = UtteranceDetector()
    let found = detector.feed(quiet(2) + tone(1) + quiet(1), at: 0)
    #expect(found.count == 1)
    let utterance = try #require(found.first)
    #expect(utterance.start >= 1.79 && utterance.start <= 2.0)
    #expect(abs(utterance.end - 3.0) < 0.03)
    // Pre-roll + speech + a short tail, not the whole second of silence.
    #expect(utterance.samples.count >= 16_000 && utterance.samples.count <= 16_000 + 3_200 + 3_200 + 320)
    #expect(!detector.isSpeaking)
}

@Test func shortPauseDoesNotSplit() {
    var detector = UtteranceDetector()
    let found = detector.feed(tone(1) + quiet(0.3) + tone(1) + quiet(1), at: 0)
    #expect(found.count == 1)
    #expect(abs((found.first?.end ?? 0) - 2.3) < 0.03)
}

@Test func longSpeechIsCutAtMaxLength() {
    var detector = UtteranceDetector()
    let found = detector.feed(tone(40), at: 0)
    #expect(found.count == 2)
    #expect(found.allSatisfy { abs(($0.end - $0.start) - 15) < 0.05 })
    #expect(detector.isSpeaking)
    #expect(detector.flush() != nil)
}

@Test func clickShorterThanMinSpeechIsDropped() {
    var detector = UtteranceDetector()
    #expect(detector.feed(quiet(1) + tone(0.1) + quiet(2), at: 0).isEmpty)
}

@Test func flushReturnsSpeechInProgress() {
    var detector = UtteranceDetector()
    #expect(detector.feed(quiet(1) + tone(2), at: 0).isEmpty)
    #expect(detector.isSpeaking)
    #expect(abs((detector.currentStart ?? 0) - 0.8) < 0.03)
    let utterance = detector.flush()
    #expect(abs((utterance?.end ?? 0) - 3.0) < 0.03)
    #expect(detector.flush() == nil)
}

@Test func feedInSmallBlocksGivesSameResult() {
    let signal = quiet(2) + tone(1) + quiet(1)
    var whole = UtteranceDetector()
    let expected = whole.feed(signal, at: 0)
    var pieces = UtteranceDetector()
    var found: [Utterance] = []
    var index = 0
    while index < signal.count {
        let end = min(index + 100, signal.count)
        found += pieces.feed(Array(signal[index..<end]), at: Double(index) / 16_000)
        index = end
    }
    #expect(found.count == 1)
    #expect(abs((found.first?.start ?? 0) - (expected.first?.start ?? -1)) < 0.001)
    #expect(found.first?.samples.count == expected.first?.samples.count)
}
