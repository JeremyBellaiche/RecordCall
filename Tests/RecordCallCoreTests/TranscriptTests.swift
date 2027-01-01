import Foundation
import Testing
@testable import RecordCallCore

private let paris = TimeZone(identifier: "Europe/Paris")!

private func teamsMeeting(duration: Int, segments: [Segment]) -> Meeting {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 14, minute: 30))!
    var meeting = Meeting(app: AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams"), startedAt: start)
    meeting.durationSeconds = duration
    meeting.segments = segments
    return meeting
}

// MARK: - Merging

@Test func mergeInterleavesTracksByTimestamp() {
    let merged = TranscriptMerger.merge(
        mic: [RawSegment(start: 4, end: 8, text: "Bonjour à tous…"), RawSegment(start: 20, end: 22, text: "Oui.")],
        system: [RawSegment(start: 9, end: 12, text: "Bonjour, on commence ?")]
    )
    #expect(merged == [
        Segment(start: 4, end: 8, speaker: .me, text: "Bonjour à tous…"),
        Segment(start: 9, end: 12, speaker: .others, text: "Bonjour, on commence ?"),
        Segment(start: 20, end: 22, speaker: .me, text: "Oui."),
    ])
}

@Test func mergePutsMicFirstOnEqualStart() {
    let merged = TranscriptMerger.merge(
        mic: [RawSegment(start: 5, end: 6, text: "Moi")],
        system: [RawSegment(start: 5, end: 6, text: "Eux")]
    )
    #expect(merged.map(\.speaker) == [.me, .others])
}

@Test func mergeJoinsSameSpeakerSegmentsWithinOneSecond() {
    let merged = TranscriptMerger.merge(
        mic: [
            RawSegment(start: 0, end: 2, text: "Je pense"),
            RawSegment(start: 2.8, end: 4, text: "que oui."),
            RawSegment(start: 5.2, end: 6, text: "Autre phrase."),
        ],
        system: []
    )
    #expect(merged == [
        Segment(start: 0, end: 4, speaker: .me, text: "Je pense que oui."),
        Segment(start: 5.2, end: 6, speaker: .me, text: "Autre phrase."),
    ])
}

@Test func mergeDoesNotJoinAcrossOtherSpeaker() {
    let merged = TranscriptMerger.merge(
        mic: [RawSegment(start: 0, end: 1, text: "A"), RawSegment(start: 1.6, end: 2, text: "C")],
        system: [RawSegment(start: 1.2, end: 1.5, text: "B")]
    )
    #expect(merged.map(\.text) == ["A", "B", "C"])
}

@Test func mergeDropsBlankAndMarkerSegments() {
    let merged = TranscriptMerger.merge(
        mic: [
            RawSegment(start: 0, end: 1, text: "   "),
            RawSegment(start: 1, end: 2, text: "[BLANK_AUDIO]"),
            RawSegment(start: 2, end: 3, text: " (musique) "),
            RawSegment(start: 3, end: 4, text: "  Vraie phrase.  "),
        ],
        system: [RawSegment(start: 10, end: 11, text: "[Musique]")]
    )
    #expect(merged == [Segment(start: 3, end: 4, speaker: .me, text: "Vraie phrase.")])
}

@Test func mergeStripsWhisperSpecialTokens() {
    let merged = TranscriptMerger.merge(
        mic: [RawSegment(start: 0, end: 1, text: "<|startoftranscript|><|fr|><|transcribe|><|0.00|> Bonjour.<|1.00|><|endoftext|>")],
        system: [RawSegment(start: 5, end: 6, text: "<|nospeech|>")]
    )
    #expect(merged == [Segment(start: 0, end: 1, speaker: .me, text: "Bonjour.")])
}

@Test func mergeOfTwoEmptyTracksIsEmpty() {
    #expect(TranscriptMerger.merge(mic: [], system: []).isEmpty)
}

// MARK: - Text made up over silence

@Test func segmentsOverSilentAudioAreDropped() {
    // 2 s of signal, then 2 s of digital silence: Whisper readily makes up "you" there.
    var samples = (0..<32_000).map { Float(sin(Double($0) * 0.3)) * 0.2 }
    samples += [Float](repeating: 0, count: 32_000)
    let kept = TranscriptMerger.removingSegmentsOverSilence(
        [RawSegment(start: 0, end: 2, text: "Très bien."), RawSegment(start: 2.1, end: 4, text: "you")],
        samples: samples
    )
    #expect(kept == [RawSegment(start: 0, end: 2, text: "Très bien.")])
}

@Test func segmentThatOnlyGrazesSpeechIsDropped() {
    // Observed case: the sentence ends at 14.3 s and the model adds "you" over [14.0 – 16.1].
    var samples = (0..<4_800).map { Float(sin(Double($0) * 0.3)) * 0.2 }      // 0.3 s of sentence ending
    samples += [Float](repeating: 0, count: 28_800)                             // 1.8 s of silence
    let kept = TranscriptMerger.removingSegmentsOverSilence([RawSegment(start: 0, end: 2.1, text: "you")], samples: samples)
    #expect(kept.isEmpty)
}

@Test func speechWithShortPausesIsKept() {
    // Choppy speech: 0.4 s of voice, 0.3 s of pause, repeated.
    var samples: [Float] = []
    for _ in 0..<4 {
        samples += (0..<6_400).map { Float(sin(Double($0) * 0.3)) * 0.2 }
        samples += [Float](repeating: 0, count: 4_800)
    }
    let segments = [RawSegment(start: 0, end: 2.8, text: "Oui… alors… donc… voilà.")]
    #expect(TranscriptMerger.removingSegmentsOverSilence(segments, samples: samples) == segments)
}

@Test func quietButRealSpeechIsKept() {
    let samples = (0..<32_000).map { Float(sin(Double($0) * 0.3)) * 0.01 }
    let segments = [RawSegment(start: 0.5, end: 1.5, text: "Voix basse.")]
    #expect(TranscriptMerger.removingSegmentsOverSilence(segments, samples: samples) == segments)
}

@Test func segmentPastEndOfAudioIsDropped() {
    let samples = [Float](repeating: 0.2, count: 16_000)
    let kept = TranscriptMerger.removingSegmentsOverSilence([RawSegment(start: 5, end: 6, text: "fantôme")], samples: samples)
    #expect(kept.isEmpty)
}

// MARK: - Language

@Test func forcedLanguageWinsOverDetection() {
    #expect(TranscriptMerger.language(setting: .fr, micDetected: "en", systemDetected: "en") == "fr")
    #expect(TranscriptMerger.language(setting: .en, micDetected: nil, systemDetected: nil) == "en")
}

@Test func autoLanguagePrefersSystemTrackThenMic() {
    #expect(TranscriptMerger.language(setting: .auto, micDetected: "fr", systemDetected: "en") == "en")
    #expect(TranscriptMerger.language(setting: .auto, micDetected: "fr", systemDetected: nil) == "fr")
    #expect(TranscriptMerger.language(setting: .auto, micDetected: nil, systemDetected: nil) == nil)
}

// MARK: - Markdown

@Test func markdownMatchesSpecExample() {
    let meeting = teamsMeeting(duration: 2520, segments: [
        Segment(start: 4, end: 8, speaker: .me, text: "Bonjour à tous…"),
        Segment(start: 9, end: 12, speaker: .others, text: "Bonjour, on commence ?"),
    ])
    #expect(MarkdownRenderer.render(meeting, timeZone: paris) == """
    # Réunion Teams — 29 décembre 2026 à 14:30 (42 min)

    [00:00:04] Moi : Bonjour à tous…
    [00:00:09] Autres : Bonjour, on commence ?

    """)
}

@Test func markdownTimestampsGoPastOneHour() {
    let meeting = teamsMeeting(duration: 4000, segments: [Segment(start: 3725.9, end: 3730, speaker: .others, text: "Fin.")])
    #expect(MarkdownRenderer.render(meeting, timeZone: paris).contains("[01:02:05] Autres : Fin."))
}

@Test func markdownForMeetingWithoutSpeech() {
    let meeting = teamsMeeting(duration: 600, segments: [])
    #expect(MarkdownRenderer.render(meeting, timeZone: paris) == """
    # Réunion Teams — 29 décembre 2026 à 14:30 (10 min)

    (aucune parole détectée)

    """)
}

@Test func markdownForVeryShortMeeting() {
    let meeting = teamsMeeting(duration: 3, segments: [])
    #expect(MarkdownRenderer.render(meeting, timeZone: paris).hasPrefix("# Réunion Teams — 29 décembre 2026 à 14:30 (moins d'une minute)\n"))
}

@Test func markdownDurationPastOneHour() {
    let meeting = teamsMeeting(duration: 3900, segments: [])
    #expect(MarkdownRenderer.render(meeting, timeZone: paris).hasPrefix("# Réunion Teams — 29 décembre 2026 à 14:30 (1 h 05)\n"))
}

@Test func markdownForManualRecordingHasPlainTitle() {
    var meeting = Meeting(app: nil, startedAt: teamsMeeting(duration: 0, segments: []).startedAt)
    meeting.durationSeconds = 120
    #expect(MarkdownRenderer.render(meeting, timeZone: paris).hasPrefix("# Réunion — 29 décembre 2026 à 14:30 (2 min)\n"))
}
