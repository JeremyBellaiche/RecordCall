import Foundation

/// On speakerphone, the others' voice comes out of the speakers and back into the microphone:
/// transcribed twice, it shows up once for "Others", once for "Me".
/// So before transcribing the microphone, we subtract this echo from it, then cut what is left of it.
public enum EchoSuppressor {
    /// While the others speak, the microphone is kept only if it exceeds the expected echo by this factor.
    static let margin: Float = 2.5
    /// After subtraction, what is left of the echo is weak and steady: a finer margin is enough,
    /// and lets through a voice much quieter than the original echo.
    static let restMargin: Float = 1.6

    /// The microphone rid of the others' voice. Unchanged if it does not hear them (headphones).
    public static func clean(mic: [Float], system: [Float], sampleRate: Double = 16_000) -> [Float] {
        let frame = max(1, Int(sampleRate / 50))
        guard let echo = detect(mic: mic, system: system, frame: frame, mustFollow: true) else { return mic }
        // First subtract the echo: my voice remains, even when weaker than it.
        let cancelled = EchoCanceller.cancel(mic: mic, system: system, delay: echo.lag * frame)
        // Then cut what the subtraction let through.
        guard let rest = detect(mic: cancelled, system: system, frame: frame, mustFollow: false, lag: echo.lag) else { return cancelled }
        return gate(cancelled, echo: Echo(lag: echo.lag, gain: min(rest.gain, echo.gain), micLevel: rest.micLevel, systemLevel: rest.systemLevel), frame: frame, margin: restMargin)
    }

    /// Cuts the microphone where it contains only the echo from the speakers, without subtracting anything.
    public static func suppress(mic: [Float], system: [Float], sampleRate: Double = 16_000) -> [Float] {
        let frame = max(1, Int(sampleRate / 50))   // 20 ms frames
        guard let echo = detect(mic: mic, system: system, frame: frame, mustFollow: true) else { return mic }
        return gate(mic, echo: echo, frame: frame, margin: margin)
    }

    private struct Echo {
        var lag: Int            // delay of the echo, in frames
        var gain: Float         // level of the echo relative to the original sound
        var micLevel: [Float]
        var systemLevel: [Float]
    }

    private static func detect(mic: [Float], system: [Float], frame: Int, mustFollow: Bool, lag known: Int? = nil) -> Echo? {
        let count = min(mic.count, system.count) / frame
        guard count >= 50 else { return nil }

        let micLevel = levels(mic, frame: frame, count: count)
        let systemLevel = levels(system, frame: frame, count: count)
        let loud = percentile(systemLevel, 0.95)
        guard loud > 0.002 else { return nil }
        let active = max(0.002, loud * 0.1)

        // Delay of the echo (speakers, room, offset between the two captures).
        var lag = known ?? 0
        if known == nil {
            var best = -Double.infinity
            for candidate in -10...30 {
                let score = correlation(count: count) { index in
                    let source = index - candidate
                    return source >= 0 && source < count ? (Double(systemLevel[source]), Double(micLevel[index])) : nil
                }
                if score > best { best = score; lag = candidate }
            }
        }

        // Where the others speak, does the microphone follow their level? We set aside the frames
        // where the microphone is loudest relative to them: that is me talking over them.
        var pairs: [(ratio: Float, system: Float, mic: Float)] = []
        for index in 0..<count {
            let source = index - lag
            guard source >= 0, source < count, systemLevel[source] > active else { continue }
            pairs.append((micLevel[index] / systemLevel[source], systemLevel[source], micLevel[index]))
        }
        guard pairs.count >= 50 else { return nil }
        pairs.sort { $0.ratio < $1.ratio }
        let quiet = Array(pairs.prefix(pairs.count * 6 / 10))
        if mustFollow {
            let follows = correlation(count: quiet.count) { (log(Double(quiet[$0].system) + 1e-6), log(Double(quiet[$0].mic) + 1e-6)) }
            guard follows > 0.5 else { return nil }   // headphones: the microphone does not hear the others
        }
        let gain = quiet[quiet.count * 5 / 6].ratio   // the median of all frames
        return Echo(lag: lag, gain: gain, micLevel: micLevel, systemLevel: systemLevel)
    }

    private static func gate(_ mic: [Float], echo found: Echo, frame: Int, margin: Float) -> [Float] {
        let count = found.micLevel.count
        // Expected echo level, with the room's tail.
        var keep = [Bool](repeating: true, count: count)
        var echo: Float = 0
        for index in 0..<count {
            var source: Float = 0
            for offset in -1...1 {
                let position = index - found.lag + offset
                if position >= 0, position < count { source = max(source, found.systemLevel[position]) }
            }
            echo = max(found.gain * source, echo * 0.7)
            keep[index] = echo < 0.0003 || found.micLevel[index] > margin * echo
        }
        removeShortRuns(&keep, of: true, shorterThan: 5)    // a spike of the echo is not my voice
        removeShortRuns(&keep, of: false, shorterThan: 9)   // do not chop my sentence between two syllables
        guard keep.contains(false) else { return mic }

        var cleaned = mic
        for index in 0..<count where !keep[index] {
            let start = index * frame
            let fadeIn = index > 0 && keep[index - 1], fadeOut = index + 1 < count && keep[index + 1]
            for offset in 0..<frame {
                let position = Float(offset) / Float(frame)
                var factor: Float = 0
                if fadeIn { factor = max(factor, 1 - position * 4) }
                if fadeOut { factor = max(factor, position * 4 - 3) }
                cleaned[start + offset] *= max(factor, 0)
            }
        }
        return cleaned
    }

    private static func levels(_ samples: [Float], frame: Int, count: Int) -> [Float] {
        (0..<count).map { index in
            var sum: Float = 0
            for position in index * frame..<(index + 1) * frame { sum += samples[position] * samples[position] }
            return (sum / Float(frame)).squareRoot()
        }
    }

    private static func percentile(_ values: [Float], _ share: Double) -> Float {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))]
    }

    private static func correlation(count: Int, _ pair: (Int) -> (Double, Double)?) -> Double {
        var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, syy = 0.0, sxy = 0.0
        for index in 0..<count {
            guard let (x, y) = pair(index) else { continue }
            n += 1; sx += x; sy += y; sxx += x * x; syy += y * y; sxy += x * y
        }
        guard n > 1 else { return 0 }
        let covariance = sxy - sx * sy / n
        let spread = ((sxx - sx * sx / n) * (syy - sy * sy / n)).squareRoot()
        return spread > 0 ? covariance / spread : 0
    }

    /// Flips runs of the given value shorter than the length, except at the start and end of the track.
    private static func removeShortRuns(_ flags: inout [Bool], of value: Bool, shorterThan length: Int) {
        var index = 0
        while index < flags.count {
            guard flags[index] == value else { index += 1; continue }
            var end = index
            while end < flags.count, flags[end] == value { end += 1 }
            if end - index < length, index > 0, end < flags.count {
                for position in index..<end { flags[position] = !value }
            }
            index = end
        }
    }
}
