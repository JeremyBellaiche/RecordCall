import Foundation
import Testing
@testable import RecordCallCore

private func words(_ text: String, from start: Double, every step: Double) -> [RawWord] {
    text.split(separator: " ").enumerated().map { index, word in
        RawWord(start: start + Double(index) * step, end: start + Double(index + 1) * step, text: " " + word)
    }
}

@Test func eachSentenceGoesToTheVoiceThatOverlapsItMost() {
    let turns = [VoiceTurn(start: 0, end: 5, voice: 7), VoiceTurn(start: 5, end: 10, voice: 3), VoiceTurn(start: 10, end: 14, voice: 7)]
    let segments = [
        RawSegment(start: 1, end: 4.5, text: "Bonjour à tous."),
        RawSegment(start: 4.8, end: 9, text: "Bonjour, on commence ?"),
        RawSegment(start: 10.5, end: 13, text: "Oui, allons-y."),
    ]
    // Numérotés dans l'ordre où ils prennent la parole, quel que soit le numéro donné par le modèle.
    #expect(VoiceAttribution.assign(segments, turns: turns).map(\.voice) == [1, 2, 1])
}

@Test func aSingleVoiceIsNotNumbered() {
    let turns = [VoiceTurn(start: 0, end: 5, voice: 0), VoiceTurn(start: 6, end: 9, voice: 0)]
    let segments = [RawSegment(start: 1, end: 4, text: "Bonjour."), RawSegment(start: 6, end: 8, text: "On commence.")]
    #expect(VoiceAttribution.assign(segments, turns: turns) == segments)
}

@Test func withoutTurnsNothingIsNumbered() {
    let segments = [RawSegment(start: 1, end: 4, text: "Bonjour.")]
    #expect(VoiceAttribution.assign(segments, turns: []) == segments)
}

@Test func aSegmentSpanningTwoVoicesIsSplitBetweenWords() {
    let turns = [VoiceTurn(start: 0, end: 4, voice: 0), VoiceTurn(start: 4, end: 8, voice: 1)]
    let segment = RawSegment(start: 0, end: 8, text: "On livre jeudi matin. Très bien merci beaucoup.",
                             words: words("On livre jeudi matin. Très bien merci beaucoup.", from: 0, every: 1))
    let result = VoiceAttribution.assign([segment], turns: turns)
    #expect(result.map(\.text) == ["On livre jeudi matin.", "Très bien merci beaucoup."])
    #expect(result.map(\.voice) == [1, 2])
    #expect(result.map(\.start) == [0, 4])
    #expect(result.map(\.end) == [4, 8])
}

@Test func aLoneWordDoesNotMakeAVoiceChange() {
    // Un seul mot attribué à l'autre voix au milieu d'une phrase : une erreur du modèle.
    let turns = [VoiceTurn(start: 0, end: 3, voice: 0), VoiceTurn(start: 3, end: 4, voice: 1), VoiceTurn(start: 4, end: 8, voice: 0),
                 VoiceTurn(start: 9, end: 12, voice: 1)]
    let segments = [
        RawSegment(start: 0, end: 8, text: "Un deux trois quatre cinq six sept huit.", words: words("Un deux trois quatre cinq six sept huit.", from: 0, every: 1)),
        RawSegment(start: 9, end: 12, text: "D'accord."),
    ]
    let result = VoiceAttribution.assign(segments, turns: turns)
    #expect(result.map(\.text) == ["Un deux trois quatre cinq six sept huit.", "D'accord."])
    #expect(result.map(\.voice) == [1, 2])
}

@Test func mergeKeepsDifferentVoicesApart() {
    let merged = TranscriptMerger.merge(mic: [], system: [
        RawSegment(start: 0, end: 2, text: "Bonjour.", voice: 1),
        RawSegment(start: 2.2, end: 4, text: "Salut.", voice: 2),
        RawSegment(start: 4.3, end: 6, text: "Ça va ?", voice: 2),
    ])
    #expect(merged == [
        Segment(start: 0, end: 2, speaker: .others, text: "Bonjour.", voice: 1),
        Segment(start: 2.2, end: 6, speaker: .others, text: "Salut. Ça va ?", voice: 2),
    ])
}

@Test func speakerNameNumbersTheOthers() {
    L10n.$language.withValue("fr") {
        #expect(Segment(start: 0, end: 1, speaker: .others, text: "", voice: 2).speakerName == "Personne 2")
        #expect(Segment(start: 0, end: 1, speaker: .others, text: "").speakerName == "Autres")
        #expect(Segment(start: 0, end: 1, speaker: .me, text: "").speakerName == "Moi")
    }
    L10n.$language.withValue("en") {
        #expect(Segment(start: 0, end: 1, speaker: .others, text: "", voice: 1).speakerName == "Person 1")
    }
}

@Test func markdownNamesEachVoice() {
    var meeting = Meeting(app: nil, startedAt: Date(timeIntervalSince1970: 0))
    meeting.segments = [Segment(start: 5, end: 9, speaker: .others, text: "Bonjour.", voice: 2)]
    L10n.$language.withValue("fr") {
        #expect(MarkdownRenderer.render(meeting).contains("[00:00:05] Personne 2 : Bonjour."))
    }
}

@Test func meetingsSavedBeforeVoicesStillLoad() throws {
    let json = #"{"start":1,"end":2,"speaker":"Autres","text":"Bonjour."}"#
    let segment = try JSONDecoder().decode(Segment.self, from: Data(json.utf8))
    #expect(segment == Segment(start: 1, end: 2, speaker: .others, text: "Bonjour."))
    let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(segment)) as! [String: Any]
    #expect(Set(encoded.keys) == ["start", "end", "speaker", "text"])
}
