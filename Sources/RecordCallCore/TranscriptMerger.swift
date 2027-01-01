import Foundation

/// A raw segment out of the model, before we know who is speaking.
public struct RawSegment: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    /// The timestamped words, when the model provides them: they make it possible to split a segment
    /// where the voice changes.
    public var words: [RawWord]
    /// The voice recognised among the other participants, see `VoiceAttribution`.
    public var voice: Int?

    public init(start: Double, end: Double, text: String, words: [RawWord] = [], voice: Int? = nil) {
        self.start = start
        self.end = end
        self.text = text
        self.words = words
        self.voice = voice
    }
}

public struct RawWord: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String

    public init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Merges the microphone track ("Me") and the system track ("Others") into a single conversation.
public enum TranscriptMerger {
    /// Two segments from the same speaker separated by at most this delay are joined.
    static let joinGap = 1.0

    public static func merge(mic: [RawSegment], system: [RawSegment]) -> [Segment] {
        let tagged = clean(mic, speaker: .me) + clean(system, speaker: .others)
        // Stable sort: at equal timestamps, the microphone (placed first) stays in front.
        let ordered = tagged.enumerated().sorted {
            $0.element.start != $1.element.start ? $0.element.start < $1.element.start : $0.offset < $1.offset
        }.map(\.element)

        var merged: [Segment] = []
        for segment in ordered {
            if let last = merged.last, last.speaker == segment.speaker, last.voice == segment.voice, segment.start - last.end <= joinGap {
                merged[merged.count - 1].text = last.text + " " + segment.text
                merged[merged.count - 1].end = max(last.end, segment.end)
            } else {
                merged.append(segment)
            }
        }
        return merged
    }

    /// Removes segments sitting on silence: on a silent track (nobody speaking
    /// on the other side, microphone muted), Whisper makes up text instead of returning nothing.
    public static func removingSegmentsOverSilence(
        _ segments: [RawSegment],
        samples: [Float],
        sampleRate: Double = 16_000,
        rmsThreshold: Float = 0.002,
        minimumActiveShare: Double = 0.25
    ) -> [RawSegment] {
        let window = max(1, Int(sampleRate / 10))   // 100 ms windows
        return segments.filter { segment in
            let from = max(0, Int(segment.start * sampleRate))
            let to = min(samples.count, Int(segment.end * sampleRate))
            guard from < to else { return false }
            // Share of the segment where there really is sound: a segment that only
            // brushes the end of a sentence before a long silence is made up.
            var windows = 0
            var active = 0
            var start = from
            while start < to {
                let end = min(start + window, to)
                var sum: Float = 0
                for index in start..<end { sum += samples[index] * samples[index] }
                if (sum / Float(end - start)).squareRoot() > rmsThreshold { active += 1 }
                windows += 1
                start = end
            }
            return Double(active) / Double(windows) >= minimumActiveShare
        }
    }

    /// Safety net after transcription: a microphone line that repeats, at the same
    /// moment, what the others say is their voice coming out of the speakers, not mine.
    public static func removingEcho(mic: [RawSegment], system: [RawSegment]) -> [RawSegment] {
        mic.filter { segment in
            let mine = words(segment.text)
            guard !mine.isEmpty else { return true }
            let nearby = system.filter { $0.end > segment.start - 3 && $0.start < segment.end + 3 }
            if mine.count < 3 {
                // "Yes", "OK": too short to compare, unless it is said at the same time.
                return !nearby.contains { $0.start <= segment.start + 0.5 && $0.end >= segment.end - 0.5 && commonWords(mine, words($0.text)) == mine.count }
            }
            let theirs = nearby.flatMap { words($0.text) }
            return Double(commonWords(mine, theirs)) / Double(mine.count) < 0.75
        }
    }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Number of words in common in the same order (longest common subsequence).
    private static func commonWords(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = [Int](repeating: 0, count: b.count + 1)
        for word in a {
            var current = [Int](repeating: 0, count: b.count + 1)
            for index in b.indices {
                current[index + 1] = word == b[index] ? previous[index] + 1 : max(previous[index + 1], current[index])
            }
            previous = current
        }
        return previous[b.count]
    }

    /// Language to record for the meeting: the setting if it is forced, otherwise the one
    /// detected on the other participants' track, failing that on the microphone.
    public static func language(setting: TranscriptionLanguage, micDetected: String?, systemDetected: String?) -> String? {
        setting.isAuto ? systemDetected ?? micDetected : setting.rawValue
    }

    private static func clean(_ segments: [RawSegment], speaker: Speaker) -> [Segment] {
        segments.compactMap { raw in
            let text = raw.text
                .replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isMarker(text) else { return nil }
            return Segment(start: raw.start, end: raw.end, speaker: speaker, text: text, voice: speaker == .others ? raw.voice : nil)
        }
    }

    /// "[BLANK_AUDIO]", "(music)": annotations from the model, not speech.
    private static func isMarker(_ text: String) -> Bool {
        text.range(of: #"^[\[(][^\])]*[\])]$"#, options: .regularExpression) != nil
    }
}
