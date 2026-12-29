import AVFoundation
import Foundation
import Testing
@testable import RecordCallAudio

private func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-audio-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func sine(_ frequency: Double, seconds: Double, rate: Double = 48_000, amplitude: Float = 0.5) -> [Float] {
    (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / rate)) }
}

private func readRaw(_ url: URL) throws -> [Float] {
    let data = try Data(contentsOf: url)
    return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
}

private func rms(_ samples: ArraySlice<Float>) -> Float {
    guard !samples.isEmpty else { return 0 }
    return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
}

/// Fréquence estimée par comptage des passages par zéro.
private func frequency(_ samples: ArraySlice<Float>, rate: Double) -> Double {
    let s = Array(samples)
    var crossings = 0
    for i in 1..<s.count where (s[i - 1] < 0) != (s[i] < 0) { crossings += 1 }
    return Double(crossings) / 2 / (Double(s.count) / rate)
}

// MARK: - TrackWriter

@Test func writerPadsSilenceBeforeLateFirstBuffer() throws {
    let url = try tempFolder().appendingPathComponent("mic.pcm")
    let writer = try TrackWriter(url: url)
    writer.append(sine(440, seconds: 0.5), at: 1.0)
    writer.close()
    let samples = try readRaw(url)
    #expect(samples.count == 72_000)
    #expect(samples[0..<48_000].allSatisfy { $0 == 0 })
    #expect(rms(samples[48_000...]) > 0.3)
}

@Test func writerDoesNotPadContiguousBuffers() throws {
    let url = try tempFolder().appendingPathComponent("mic.pcm")
    let writer = try TrackWriter(url: url)
    writer.append(sine(440, seconds: 0.5), at: 0.0)
    writer.append(sine(440, seconds: 0.5), at: 0.51)   // gigue de 10 ms : pas de trou
    writer.close()
    #expect(try readRaw(url).count == 48_000)
    #expect(writer.framesWritten == 48_000)
}

@Test func writerFillsGapLeftByDeviceRestart() throws {
    let url = try tempFolder().appendingPathComponent("mic.pcm")
    let writer = try TrackWriter(url: url)
    writer.append(sine(440, seconds: 1), at: 0.0)
    writer.append(sine(440, seconds: 1), at: 3.0)       // 2 s sans audio pendant le redémarrage
    writer.close()
    let samples = try readRaw(url)
    #expect(samples.count == 192_000)
    #expect(samples[48_000..<144_000].allSatisfy { $0 == 0 })
}

@Test func writeFailureIsReportedInsteadOfCrashing() throws {
    // Un descripteur en lecture seule refuse l'écriture, comme un disque plein ou débranché.
    let url = try tempFolder().appendingPathComponent("mic.pcm")
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let writer = TrackWriter(handle: try FileHandle(forReadingFrom: url))
    var reported = 0
    writer.onFailure = { reported += 1 }
    writer.append(sine(440, seconds: 0.1), at: 0)
    writer.append(sine(440, seconds: 0.1), at: 0.1)
    #expect(writer.failed)
    #expect(reported == 1)
    #expect(writer.framesWritten == 0)
}

// MARK: - Mise en mono et rééchantillonnage

@Test func monoSamplesAverageNonInterleavedChannels() throws {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4)!
    buffer.frameLength = 4
    for i in 0..<4 {
        buffer.floatChannelData![0][i] = 1.0
        buffer.floatChannelData![1][i] = 0.0
    }
    #expect(PCMBufferTools.monoSamples(from: buffer) == [0.5, 0.5, 0.5, 0.5])
}

@Test func monoSamplesAverageInterleavedChannels() throws {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true)!
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 3)!
    buffer.frameLength = 3
    let raw = buffer.audioBufferList.pointee.mBuffers.mData!.assumingMemoryBound(to: Float.self)
    for (i, value) in [1.0, 0.0, 0.2, 0.4, -1.0, 1.0].enumerated() { raw[i] = Float(value) }
    let mono = PCMBufferTools.monoSamples(from: buffer)
    #expect(mono.count == 3)
    #expect(abs(mono[0] - 0.5) < 0.0001)
    #expect(abs(mono[1] - 0.3) < 0.0001)
    #expect(abs(mono[2]) < 0.0001)
}

@Test func resamplerConverts44100To48000() throws {
    let resampler = try MonoResampler(inputRate: 44_100)
    var output: [Float] = []
    let input = sine(440, seconds: 1, rate: 44_100)
    for start in stride(from: 0, to: input.count, by: 4_410) {
        output += resampler.process(Array(input[start..<min(start + 4_410, input.count)]))
    }
    #expect(abs(output.count - 48_000) < 2_400)
    #expect(abs(frequency(output[4_800...], rate: 48_000) - 440) < 15)
}

@Test func resamplerPassesThroughAtSameRate() throws {
    let input = sine(440, seconds: 0.1)
    #expect(try MonoResampler(inputRate: 48_000).process(input) == input)
}

// MARK: - Finalisation

private func writeTracks(in folder: URL, mic: [Float]?, system: [Float]?) throws {
    if let mic {
        let writer = try TrackWriter(url: folder.appendingPathComponent(AudioFiles.mic))
        writer.append(mic, at: 0)
        writer.close()
    }
    if let system {
        let writer = try TrackWriter(url: folder.appendingPathComponent(AudioFiles.system))
        writer.append(system, at: 0)
        writer.close()
    }
}

@Test func finalizeProducesStereoFileAndRemovesRawTracks() throws {
    let folder = try tempFolder()
    try writeTracks(in: folder, mic: sine(440, seconds: 1), system: sine(1_000, seconds: 2))
    #expect(AudioFinalizer.hasRawTracks(in: folder))

    let result = try AudioFinalizer.finalize(folder: folder)

    #expect(result.audioURL.lastPathComponent == "audio.m4a")
    #expect(result.durationSeconds == 2)
    #expect(result.micSilent == false)
    #expect(result.systemSilent == false)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["audio.m4a"])
    #expect(AudioFinalizer.hasRawTracks(in: folder) == false)

    let file = try AVAudioFile(forReading: result.audioURL)
    #expect(file.fileFormat.channelCount == 2)
    #expect(abs(Double(file.length) / file.fileFormat.sampleRate - 2) < 0.2)
}

@Test func loadChannelsKeepsMicLeftAndSystemRight() throws {
    let folder = try tempFolder()
    try writeTracks(in: folder, mic: sine(440, seconds: 1), system: sine(1_000, seconds: 2))
    let result = try AudioFinalizer.finalize(folder: folder)

    let (mic, system) = try AudioFinalizer.loadChannels(result.audioURL)

    #expect(abs(mic.count - 32_000) < 3_200)
    #expect(abs(system.count - 32_000) < 3_200)
    // Micro : 440 Hz pendant la première seconde, puis silence (piste complétée).
    #expect(abs(frequency(mic[1_600..<14_400], rate: 16_000) - 440) < 20)
    #expect(rms(mic[20_000..<30_000]) < 0.01)
    // Système : 1000 Hz du début à la fin.
    #expect(abs(frequency(system[1_600..<30_000], rate: 16_000) - 1_000) < 30)
}

@Test func finalizeFlagsSilentTracks() throws {
    let folder = try tempFolder()
    try writeTracks(in: folder, mic: [Float](repeating: 0, count: 48_000), system: sine(1_000, seconds: 1))
    let result = try AudioFinalizer.finalize(folder: folder)
    #expect(result.micSilent)
    #expect(result.systemSilent == false)
}

@Test func finalizeTreatsMissingTrackAsSilence() throws {
    let folder = try tempFolder()
    try writeTracks(in: folder, mic: sine(440, seconds: 1), system: nil)
    let result = try AudioFinalizer.finalize(folder: folder)
    #expect(result.systemSilent)
    #expect(result.micSilent == false)
    #expect(result.durationSeconds == 1)
}

@Test func finalizeThrowsWhenNothingWasRecorded() throws {
    let folder = try tempFolder()
    #expect(throws: AudioFinalizerError.self) { try AudioFinalizer.finalize(folder: folder) }
    try writeTracks(in: folder, mic: [], system: [])
    #expect(throws: AudioFinalizerError.self) { try AudioFinalizer.finalize(folder: folder) }
}
