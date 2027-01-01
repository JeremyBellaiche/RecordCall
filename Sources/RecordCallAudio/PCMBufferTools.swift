import AVFoundation

public enum PCMBufferTools {
    /// Average of the channels of a Float32 buffer, interleaved or not.
    public static func monoSamples(from buffer: AVAudioPCMBuffer) -> [Float] {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        guard frames > 0, channels > 0 else { return [] }
        var mono = [Float](repeating: 0, count: frames)
        let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)

        if buffer.format.isInterleaved {
            guard let raw = list.first?.mData?.assumingMemoryBound(to: Float.self) else { return [] }
            for frame in 0..<frames {
                var sum: Float = 0
                for channel in 0..<channels { sum += raw[frame * channels + channel] }
                mono[frame] = sum / Float(channels)
            }
        } else {
            var used = 0
            for audioBuffer in list.prefix(channels) {
                guard let raw = audioBuffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                for frame in 0..<frames { mono[frame] += raw[frame] }
                used += 1
            }
            guard used > 0 else { return [] }
            if used > 1 {
                for frame in 0..<frames { mono[frame] /= Float(used) }
            }
        }
        return mono
    }
}

public enum ResamplerError: Error {
    case unsupportedRate(Double)
}

/// Resamples a mono stream to 48 kHz, block after block.
public final class MonoResampler {
    private let converter: AVAudioConverter?
    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let ratio: Double

    public init(inputRate: Double, outputRate: Double = AudioFiles.sampleRate) throws {
        guard inputRate > 0,
              let input = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: inputRate, channels: 1, interleaved: false),
              let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: outputRate, channels: 1, interleaved: false)
        else { throw ResamplerError.unsupportedRate(inputRate) }
        inputFormat = input
        outputFormat = output
        ratio = outputRate / inputRate
        if inputRate == outputRate {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: input, to: output) else {
                throw ResamplerError.unsupportedRate(inputRate)
            }
            self.converter = converter
        }
    }

    public func process(_ samples: [Float]) -> [Float] {
        guard let converter else { return samples }
        guard !samples.isEmpty,
              let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(
                  pcmFormat: outputFormat,
                  frameCapacity: AVAudioFrameCount(Double(samples.count) * ratio) + 64
              )
        else { return [] }
        input.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            input.floatChannelData![0].update(from: source.baseAddress!, count: samples.count)
        }

        var consumed = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, let data = output.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }
}
