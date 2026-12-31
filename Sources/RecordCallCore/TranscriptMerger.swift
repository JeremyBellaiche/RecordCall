import Foundation

/// Un segment brut sorti du modèle, avant qu'on sache qui parle.
public struct RawSegment: Equatable, Sendable {
    public var start: Double
    public var end: Double
    public var text: String
    /// Les mots horodatés, quand le modèle les donne : ils permettent de couper un segment
    /// là où la voix change.
    public var words: [RawWord]
    /// La voix reconnue parmi les autres participants, voir `VoiceAttribution`.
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

/// Fusionne la piste micro (« Moi ») et la piste système (« Autres ») en une seule conversation.
public enum TranscriptMerger {
    /// Deux segments du même locuteur séparés d'au plus ce délai sont réunis.
    static let joinGap = 1.0

    public static func merge(mic: [RawSegment], system: [RawSegment]) -> [Segment] {
        let tagged = clean(mic, speaker: .me) + clean(system, speaker: .others)
        // Tri stable : à horodatage égal, le micro (placé en premier) reste devant.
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

    /// Retire les segments posés sur du silence : sur une piste muette (personne ne parle
    /// en face, micro coupé), Whisper invente du texte au lieu de ne rien renvoyer.
    public static func removingSegmentsOverSilence(
        _ segments: [RawSegment],
        samples: [Float],
        sampleRate: Double = 16_000,
        rmsThreshold: Float = 0.002,
        minimumActiveShare: Double = 0.25
    ) -> [RawSegment] {
        let window = max(1, Int(sampleRate / 10))   // fenêtres de 100 ms
        return segments.filter { segment in
            let from = max(0, Int(segment.start * sampleRate))
            let to = min(samples.count, Int(segment.end * sampleRate))
            guard from < to else { return false }
            // Part du segment où il y a réellement du son : un segment qui ne fait
            // qu'effleurer la fin d'une phrase avant un long silence est une invention.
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

    /// Filet de sécurité après la transcription : une réplique du micro qui redit, au même
    /// moment, ce que disent les autres est leur voix sortie des enceintes, pas la mienne.
    public static func removingEcho(mic: [RawSegment], system: [RawSegment]) -> [RawSegment] {
        mic.filter { segment in
            let mine = words(segment.text)
            guard !mine.isEmpty else { return true }
            let nearby = system.filter { $0.end > segment.start - 3 && $0.start < segment.end + 3 }
            if mine.count < 3 {
                // « Oui », « D'accord » : trop court pour comparer, sauf si c'est dit en même temps.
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

    /// Nombre de mots communs dans le même ordre (plus longue sous-suite commune).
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

    /// Langue à inscrire pour la réunion : le réglage s'il est forcé, sinon celle
    /// détectée sur la piste des autres participants, à défaut sur le micro.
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

    /// « [BLANK_AUDIO] », « (musique) » : des annotations du modèle, pas de la parole.
    private static func isMarker(_ text: String) -> Bool {
        text.range(of: #"^[\[(][^\])]*[\])]$"#, options: .regularExpression) != nil
    }
}
