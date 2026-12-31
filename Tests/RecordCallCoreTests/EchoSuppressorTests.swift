import Foundation
import Testing
@testable import RecordCallCore

// Signaux de synthèse : du bruit modulé comme des syllabes, à 16 kHz.

private let rate = 16_000.0

private func voice(seed: UInt64, from: Double, to: Double, amplitude: Float, syllables: Double, total: Double) -> [Float] {
    var state = seed
    var samples = [Float](repeating: 0, count: Int(total * rate))
    for index in Int(from * rate)..<Int(to * rate) {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        let noise = Float(state >> 40) / Float(1 << 23) - 1
        let t = Double(index) / rate
        let envelope = Float(pow(0.5 + 0.5 * sin(2 * .pi * syllables * t), 2))
        samples[index] = noise * envelope * amplitude
    }
    return samples
}

private func mixed(_ tracks: [Float]...) -> [Float] {
    var sum = [Float](repeating: 0, count: tracks[0].count)
    for track in tracks { for index in track.indices { sum[index] += track[index] } }
    return sum
}

private func delayed(_ samples: [Float], by seconds: Double, gain: Float) -> [Float] {
    let shift = Int(seconds * rate)
    var result = [Float](repeating: 0, count: samples.count)
    for index in shift..<samples.count { result[index] = samples[index - shift] * gain }
    return result
}

private func rms(_ samples: [Float], from: Double, to: Double) -> Float {
    let slice = samples[Int(from * rate)..<Int(to * rate)]
    return (slice.reduce(0) { $0 + $1 * $1 } / Float(slice.count)).squareRoot()
}

/// Les autres parlent de 1 à 4 s, de 6 à 9 s et de 12 à 14 s.
private func others(total: Double = 16) -> [Float] {
    mixed(
        voice(seed: 1, from: 1, to: 4, amplitude: 0.3, syllables: 4, total: total),
        voice(seed: 2, from: 6, to: 9, amplitude: 0.3, syllables: 4.6, total: total),
        voice(seed: 3, from: 12, to: 14, amplitude: 0.3, syllables: 3.7, total: total)
    )
}

private func roomNoise(total: Double = 16) -> [Float] {
    voice(seed: 9, from: 0, to: total, amplitude: 0.0004, syllables: 0.1, total: total)
}

// MARK: - Haut-parleur : la voix des autres revient dans le micro

@Test func speakerEchoIsRemovedFromTheMicTrack() {
    let system = others()
    let mic = mixed(delayed(system, by: 0.06, gain: 0.25), roomNoise())
    let cleaned = EchoSuppressor.suppress(mic: mic, system: system)
    #expect(rms(mic, from: 1.3, to: 3.8) > 0.01)
    #expect(rms(cleaned, from: 1.3, to: 3.8) < 0.002)
    #expect(rms(cleaned, from: 6.3, to: 8.8) < 0.002)
}

@Test func myVoiceBetweenTheirTurnsIsUntouched() {
    let system = others()
    let me = voice(seed: 5, from: 4.5, to: 5.5, amplitude: 0.3, syllables: 3.3, total: 16)
    let mic = mixed(delayed(system, by: 0.06, gain: 0.25), me, roomNoise())
    let cleaned = EchoSuppressor.suppress(mic: mic, system: system)
    #expect(Array(cleaned[Int(4.5 * rate)..<Int(5.5 * rate)]) == Array(mic[Int(4.5 * rate)..<Int(5.5 * rate)]))
}

@Test func myVoiceOverTheirsSurvives() {
    let system = others()
    let me = voice(seed: 5, from: 7, to: 8, amplitude: 0.4, syllables: 3.3, total: 16)
    let mic = mixed(delayed(system, by: 0.06, gain: 0.25), me, roomNoise())
    let cleaned = EchoSuppressor.suppress(mic: mic, system: system)
    #expect(rms(cleaned, from: 7, to: 8) > 0.6 * rms(mic, from: 7, to: 8))
    #expect(rms(cleaned, from: 1.3, to: 3.8) < 0.002)
}

@Test func withHeadphonesTheMicTrackIsLeftAlone() {
    let system = others()
    let mic = mixed(
        voice(seed: 5, from: 4.5, to: 5.5, amplitude: 0.3, syllables: 3.3, total: 16),
        voice(seed: 6, from: 8.5, to: 11, amplitude: 0.3, syllables: 3.9, total: 16),
        roomNoise()
    )
    #expect(EchoSuppressor.suppress(mic: mic, system: system) == mic)
}

@Test func aSilentSystemTrackChangesNothing() {
    let mic = mixed(voice(seed: 5, from: 1, to: 5, amplitude: 0.3, syllables: 3.3, total: 16), roomNoise())
    #expect(EchoSuppressor.suppress(mic: mic, system: [Float](repeating: 0, count: mic.count)) == mic)
}

private func resemblance(_ a: [Float], _ b: [Float], from: Double, to: Double) -> Float {
    var ab: Float = 0, aa: Float = 0, bb: Float = 0
    for index in Int(from * rate)..<Int(to * rate) { ab += a[index] * b[index]; aa += a[index] * a[index]; bb += b[index] * b[index] }
    return ab / (aa * bb).squareRoot()
}

/// Le retour des enceintes : un trajet direct et une réflexion de la pièce.
private func speakerEcho(_ system: [Float]) -> [Float] {
    mixed(delayed(system, by: 0.06, gain: 0.25), delayed(system, by: 0.095, gain: 0.1))
}

@Test func myVoiceQuieterThanTheirEchoSurvives() {
    let system = others()
    // Je parle par-dessus eux, deux fois moins fort que leur retour dans le micro.
    let me = voice(seed: 5, from: 6.8, to: 8.2, amplitude: 0.04, syllables: 3.3, total: 16)
    let mic = mixed(speakerEcho(system), me, roomNoise())
    #expect(rms(me, from: 6.8, to: 8.2) < 0.6 * rms(speakerEcho(system), from: 6.8, to: 8.2))
    let cleaned = EchoSuppressor.clean(mic: mic, system: system)
    #expect(resemblance(cleaned, me, from: 6.8, to: 8.2) > 0.8)
    #expect(rms(cleaned, from: 1.3, to: 3.8) < 0.002)
    #expect(rms(cleaned, from: 12.3, to: 13.8) < 0.002)
}

@Test func cleaningLeavesAHeadphoneCallAlone() {
    let system = others()
    let mic = mixed(
        voice(seed: 5, from: 4.5, to: 5.5, amplitude: 0.3, syllables: 3.3, total: 16),
        voice(seed: 6, from: 8.5, to: 11, amplitude: 0.3, syllables: 3.9, total: 16),
        roomNoise()
    )
    #expect(EchoSuppressor.clean(mic: mic, system: system) == mic)
}

// MARK: - Filet de sécurité sur le texte

@Test func micSegmentRepeatingTheOthersIsDropped() {
    let system = [RawSegment(start: 10, end: 15, text: "On livre la nouvelle version jeudi matin, si les tests passent.")]
    let mic = [
        RawSegment(start: 10.4, end: 15.2, text: "On livre la nouvelle version jeudi matin si les tests passe"),
        RawSegment(start: 16, end: 18, text: "Parfait, je préviens le client."),
    ]
    #expect(TranscriptMerger.removingEcho(mic: mic, system: system) == [mic[1]])
}

@Test func myAnswerWithSharedWordsIsKept() {
    let system = [RawSegment(start: 10, end: 15, text: "On livre la nouvelle version jeudi matin, si les tests passent.")]
    let mic = [RawSegment(start: 13, end: 17, text: "Jeudi matin je ne suis pas là, on peut décaler la version ?")]
    #expect(TranscriptMerger.removingEcho(mic: mic, system: system) == mic)
}

@Test func sameWordsMuchLaterAreNotAnEcho() {
    let system = [RawSegment(start: 10, end: 13, text: "On se retrouve la semaine prochaine.")]
    let mic = [RawSegment(start: 40, end: 43, text: "On se retrouve la semaine prochaine.")]
    #expect(TranscriptMerger.removingEcho(mic: mic, system: system) == mic)
}

@Test func shortEchoInsideTheirSentenceIsDropped() {
    let system = [RawSegment(start: 10, end: 12, text: "Oui, d'accord.")]
    let mic = [RawSegment(start: 10.2, end: 11.9, text: "Oui d'accord"), RawSegment(start: 12.6, end: 13.2, text: "Oui.")]
    #expect(TranscriptMerger.removingEcho(mic: mic, system: system) == [mic[1]])
}
