import Foundation

/// Un segment brut sorti du modèle, avant qu'on sache qui parle.
public struct RawSegment: Equatable, Sendable {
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
            if let last = merged.last, last.speaker == segment.speaker, segment.start - last.end <= joinGap {
                merged[merged.count - 1].text = last.text + " " + segment.text
                merged[merged.count - 1].end = max(last.end, segment.end)
            } else {
                merged.append(segment)
            }
        }
        return merged
    }

    private static func clean(_ segments: [RawSegment], speaker: Speaker) -> [Segment] {
        segments.compactMap { raw in
            let text = raw.text
                .replacingOccurrences(of: #"<\|[^|]*\|>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isMarker(text) else { return nil }
            return Segment(start: raw.start, end: raw.end, speaker: speaker, text: text)
        }
    }

    /// « [BLANK_AUDIO] », « (musique) » : des annotations du modèle, pas de la parole.
    private static func isMarker(_ text: String) -> Bool {
        text.range(of: #"^[\[(][^\])]*[\])]$"#, options: .regularExpression) != nil
    }
}
