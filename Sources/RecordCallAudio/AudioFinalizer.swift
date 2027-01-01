import AVFoundation
import RecordCallCore

public struct RecordingResult: Sendable {
    public let audioURL: URL
    public let durationSeconds: Int
    public let micSilent: Bool
    public let systemSilent: Bool
}

public enum AudioFinalizerError: Error {
    case nothingRecorded
    case cannotCreateBuffer
}

/// Turns the raw tracks into a stereo `audio.m4a` (left = microphone, right = system sound)
/// and reads that file back for transcription.
public enum AudioFinalizer {
    private static let chunkFrames = 48_000

    public static func hasRawTracks(in folder: URL) -> Bool {
        [AudioFiles.mic, AudioFiles.system].contains {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }

    public static func finalize(folder: URL) throws -> RecordingResult {
        let micURL = folder.appendingPathComponent(AudioFiles.mic)
        let systemURL = folder.appendingPathComponent(AudioFiles.system)
        let outputURL = folder.appendingPathComponent(AudioFiles.output)

        let micFrames = frameCount(micURL)
        let systemFrames = frameCount(systemURL)
        let totalFrames = max(micFrames, systemFrames)
        guard totalFrames > 0 else { throw AudioFinalizerError.nothingRecorded }

        let mic = try? FileHandle(forReadingFrom: micURL)
        let system = try? FileHandle(forReadingFrom: systemURL)
        defer {
            try? mic?.close()
            try? system?.close()
        }

        var micPeak: Float = 0
        var systemPeak: Float = 0
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: AudioFiles.sampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 128_000,
            ]
            let output = try AVAudioFile(
                forWriting: outputURL,
                settings: settings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            guard let buffer = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: AVAudioFrameCount(chunkFrames)),
                  let channels = buffer.floatChannelData
            else { throw AudioFinalizerError.cannotCreateBuffer }

            var written = 0
            while written < totalFrames {
                let count = min(chunkFrames, totalFrames - written)
                let left = readFrames(mic, count: count)
                let right = readFrames(system, count: count)
                for frame in 0..<count {
                    channels[0][frame] = left[frame]
                    channels[1][frame] = right[frame]
                }
                micPeak = max(micPeak, left.reduce(0) { max($0, abs($1)) })
                systemPeak = max(systemPeak, right.reduce(0) { max($0, abs($1)) })
                buffer.frameLength = AVAudioFrameCount(count)
                try output.write(from: buffer)
                written += count
            }
            output.close()
        } catch {
            // Never leave a truncated m4a next to the intact raw tracks.
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }

        // The raw tracks are deleted only once the final file is fully written.
        try? FileManager.default.removeItem(at: micURL)
        try? FileManager.default.removeItem(at: systemURL)

        return RecordingResult(
            audioURL: outputURL,
            durationSeconds: Int((Double(totalFrames) / AudioFiles.sampleRate).rounded()),
            micSilent: SilenceCheck.isSilent(peak: micPeak),
            systemSilent: SilenceCheck.isSilent(peak: systemPeak)
        )
    }

    /// The two channels of `audio.m4a`, each as 16 kHz mono (the format Whisper expects).
    public static func loadChannels(_ m4a: URL) throws -> (mic: [Float], system: [Float]) {
        let file = try AVAudioFile(forReading: m4a)
        let inputFormat = file.processingFormat
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: inputFormat.channelCount,
            interleaved: false
        ), let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
            let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(chunkFrames)),
            let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: AVAudioFrameCount(chunkFrames))
        else { throw AudioFinalizerError.cannotCreateBuffer }

        var mic: [Float] = []
        var system: [Float] = []
        let expected = Int(Double(file.length) * 16_000 / inputFormat.sampleRate)
        mic.reserveCapacity(expected)
        system.reserveCapacity(expected)

        var readError: Error?
        while true {
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
                do {
                    input.frameLength = 0
                    if file.framePosition < file.length {
                        try file.read(into: input)
                    }
                } catch {
                    readError = error
                }
                if input.frameLength == 0 {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return input
            }
            if let readError { throw readError }
            if let conversionError { throw conversionError }

            let frames = Int(output.frameLength)
            if frames > 0, let data = output.floatChannelData {
                mic.append(contentsOf: UnsafeBufferPointer(start: data[0], count: frames))
                let right = outputFormat.channelCount > 1 ? data[1] : data[0]
                system.append(contentsOf: UnsafeBufferPointer(start: right, count: frames))
            }
            if status == .endOfStream || status == .error || frames == 0 { break }
        }
        return (mic, system)
    }

    // MARK: - Reading the raw tracks

    private static func frameCount(_ url: URL) -> Int {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return size / MemoryLayout<Float>.size
    }

    /// Reads `count` samples; pads with silence if the track is finished or missing.
    private static func readFrames(_ handle: FileHandle?, count: Int) -> [Float] {
        var samples = [Float](repeating: 0, count: count)
        guard let handle, let data = try? handle.read(upToCount: count * MemoryLayout<Float>.size), !data.isEmpty else {
            return samples
        }
        let available = data.count / MemoryLayout<Float>.size
        samples.withUnsafeMutableBytes { destination in
            _ = data.copyBytes(to: destination.bindMemory(to: UInt8.self), count: available * MemoryLayout<Float>.size)
        }
        return samples
    }
}
