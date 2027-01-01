import Foundation

/// One stretch of speech on a track, cut out of the live audio.
public struct Utterance: Equatable, Sendable {
    /// Seconds since the start of the recording.
    public let start: Double
    public let end: Double
    /// 16 kHz mono.
    public let samples: [Float]

    public init(start: Double, end: Double, samples: [Float]) {
        self.start = start
        self.end = end
        self.samples = samples
    }
}

/// Cuts a live track into utterances by sound level: an utterance ends after a
/// silence, or is cut when it gets too long. Fed block after block.
public struct UtteranceDetector: Sendable {
    public static let sampleRate: Double = 16_000
    /// Level is measured over 20 ms frames.
    private static let frameLength = 320
    private static let frameDuration = Double(frameLength) / sampleRate
    /// Audio kept before the first loud frame, so the first syllable is not clipped.
    private static let prerollLength = 3_200
    /// Silence kept at the end of an utterance.
    private static let tailLength = 3_200

    private let silence: Double
    private let maxLength: Double
    private let threshold: Float
    private let minSpeech: Double

    private var carry: [Float] = []
    private var nextFrameStart: Double = 0
    private var preroll: [Float] = []
    private var current: [Float]?
    private var loudFrames = 0
    private var trailingSilence = 0

    /// Start of the utterance in progress, if any.
    public private(set) var currentStart: Double?

    public init(silence: Double = 0.7, maxLength: Double = 15, threshold: Float = 0.01, minSpeech: Double = 0.3) {
        self.silence = silence
        self.maxLength = maxLength
        self.threshold = threshold
        self.minSpeech = minSpeech
    }

    /// Someone has been speaking long enough for it not to be a click.
    public var isSpeaking: Bool {
        current != nil && Double(loudFrames) * Self.frameDuration >= minSpeech
    }

    public mutating func feed(_ samples: [Float], at seconds: Double) -> [Utterance] {
        if carry.isEmpty { nextFrameStart = seconds }
        carry.append(contentsOf: samples)
        var finished: [Utterance] = []
        var offset = 0
        while carry.count - offset >= Self.frameLength {
            let frame = Array(carry[offset..<offset + Self.frameLength])
            offset += Self.frameLength
            if let utterance = process(frame, start: nextFrameStart) { finished.append(utterance) }
            nextFrameStart += Self.frameDuration
        }
        carry.removeFirst(offset)
        return finished
    }

    /// Ends the utterance in progress (end of the recording).
    public mutating func flush() -> Utterance? {
        guard current != nil else { return nil }
        return close(end: nextFrameStart - Double(trailingSilence) * Self.frameDuration)
    }

    private mutating func process(_ frame: [Float], start: Double) -> Utterance? {
        let loud = Self.rms(frame) >= threshold
        guard current != nil, let began = currentStart else {
            if loud {
                currentStart = start - Double(preroll.count) / Self.sampleRate
                current = preroll + frame
                preroll = []
                loudFrames = 1
                trailingSilence = 0
            } else {
                preroll.append(contentsOf: frame)
                if preroll.count > Self.prerollLength { preroll.removeFirst(preroll.count - Self.prerollLength) }
            }
            return nil
        }
        current?.append(contentsOf: frame)
        let frameEnd = start + Self.frameDuration
        if loud {
            loudFrames += 1
            trailingSilence = 0
        } else {
            trailingSilence += 1
        }
        if Double(trailingSilence) * Self.frameDuration >= silence {
            return close(end: frameEnd - Double(trailingSilence) * Self.frameDuration)
        }
        if frameEnd - began >= maxLength {
            return close(end: frameEnd)
        }
        return nil
    }

    private mutating func close(end: Double) -> Utterance? {
        defer {
            current = nil
            currentStart = nil
            loudFrames = 0
            trailingSilence = 0
        }
        guard var samples = current, let start = currentStart,
              Double(loudFrames) * Self.frameDuration >= minSpeech else { return nil }
        let extraSilence = trailingSilence * Self.frameLength - Self.tailLength
        if extraSilence > 0 { samples.removeLast(extraSilence) }
        return Utterance(start: start, end: end, samples: samples)
    }

    private static func rms(_ frame: [Float]) -> Float {
        var sum: Float = 0
        for sample in frame { sum += sample * sample }
        return (sum / Float(frame.count)).squareRoot()
    }
}
