import Foundation

/// A moment when a given voice speaks, according to the voice recognition model.
public struct VoiceTurn: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var voice: Int

    public init(start: Double, end: Double, voice: Int) {
        self.start = start
        self.end = end
        self.voice = voice
    }
}

/// Matches the transcribed text to the speaking turns: who, among the others, said what.
public enum VoiceAttribution {
    /// A voice that holds for fewer words than this in the middle of a sentence is an error.
    static let minimumWords = 2

    public static func assign(_ segments: [RawSegment], turns: [VoiceTurn]) -> [RawSegment] {
        guard Set(turns.map(\.voice)).count > 1 else { return segments }

        var pieces: [RawSegment] = []
        for segment in segments {
            guard !segment.words.isEmpty else {
                var piece = segment
                piece.voice = voice(from: segment.start, to: segment.end, in: turns)
                pieces.append(piece)
                continue
            }
            // Runs of words said by the same voice.
            var runs: [(voice: Int?, words: [RawWord])] = []
            for word in segment.words {
                let voice = voice(from: word.start, to: word.end, in: turns)
                if let last = runs.indices.last, runs[last].voice == voice {
                    runs[last].words.append(word)
                } else {
                    runs.append((voice, [word]))
                }
            }
            // A run that is too short joins the previous one (or the next one at the start of a segment).
            var index = 0
            while runs.count > 1, index < runs.count {
                guard runs[index].words.count < minimumWords else { index += 1; continue }
                if index > 0 {
                    runs[index - 1].words += runs[index].words
                    runs.remove(at: index)
                } else {
                    runs[1].words = runs[0].words + runs[1].words
                    runs.remove(at: 0)
                }
                // Two runs of the same voice may now touch.
                var merged: [(voice: Int?, words: [RawWord])] = []
                for run in runs {
                    if let last = merged.indices.last, merged[last].voice == run.voice { merged[last].words += run.words } else { merged.append(run) }
                }
                runs = merged
                index = 0
            }
            if runs.count == 1 {
                var piece = segment
                piece.voice = runs[0].voice
                pieces.append(piece)
            } else {
                for run in runs {
                    let text = run.words.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
                    pieces.append(RawSegment(start: run.words[0].start, end: run.words[run.words.count - 1].end, text: text, words: run.words, voice: run.voice))
                }
            }
        }

        // Only one voice kept in the end: no need to number it.
        guard Set(pieces.compactMap(\.voice)).count > 1 else { return segments }
        // Numbers in order of first speaking.
        var numbers: [Int: Int] = [:]
        for index in pieces.indices.sorted(by: { pieces[$0].start < pieces[$1].start }) {
            guard let voice = pieces[index].voice else { continue }
            if numbers[voice] == nil { numbers[voice] = numbers.count + 1 }
            pieces[index].voice = numbers[voice]
        }
        return pieces
    }

    /// The voice that speaks the longest between two times; failing that, the nearest one.
    private static func voice(from start: Double, to end: Double, in turns: [VoiceTurn]) -> Int? {
        var shares: [Int: Double] = [:]
        for turn in turns {
            let overlap = min(end, turn.end) - max(start, turn.start)
            if overlap > 0 { shares[turn.voice, default: 0] += overlap }
        }
        if let best = shares.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }) { return best.key }
        let middle = (start + end) / 2
        return turns.min { distance(middle, $0) < distance(middle, $1) }?.voice
    }

    private static func distance(_ instant: Double, _ turn: VoiceTurn) -> Double {
        max(turn.start - instant, instant - turn.end, 0)
    }
}
