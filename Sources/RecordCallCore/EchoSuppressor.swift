import Foundation

/// En haut-parleur, la voix des autres ressort des enceintes et revient dans le micro :
/// transcrite deux fois, elle apparaît une fois pour « Autres », une fois pour « Moi ».
/// On coupe donc le micro là où il ne contient que ce retour, avant de le transcrire.
public enum EchoSuppressor {
    /// Le micro n'est gardé, pendant que les autres parlent, que s'il dépasse le retour attendu de ce facteur.
    static let margin: Float = 2.5

    public static func suppress(mic: [Float], system: [Float], sampleRate: Double = 16_000) -> [Float] {
        let frame = max(1, Int(sampleRate / 50))   // trames de 20 ms
        let count = min(mic.count, system.count) / frame
        guard count >= 50 else { return mic }

        let micLevel = levels(mic, frame: frame, count: count)
        let systemLevel = levels(system, frame: frame, count: count)
        let loud = percentile(systemLevel, 0.95)
        guard loud > 0.002 else { return mic }
        let active = max(0.002, loud * 0.1)

        // Retard du retour (enceintes, pièce, décalage entre les deux captures).
        var lag = 0
        var best = -Double.infinity
        for candidate in -10...30 {
            let score = correlation(count: count) { index in
                let source = index - candidate
                return source >= 0 && source < count ? (Double(systemLevel[source]), Double(micLevel[index])) : nil
            }
            if score > best { best = score; lag = candidate }
        }

        // Là où les autres parlent, le micro suit-il leur niveau ? On écarte les trames
        // où le micro est le plus fort par rapport à eux : c'est moi qui parle par-dessus.
        var pairs: [(ratio: Float, system: Float, mic: Float)] = []
        for index in 0..<count {
            let source = index - lag
            guard source >= 0, source < count, systemLevel[source] > active else { continue }
            pairs.append((micLevel[index] / systemLevel[source], systemLevel[source], micLevel[index]))
        }
        guard pairs.count >= 50 else { return mic }
        pairs.sort { $0.ratio < $1.ratio }
        let quiet = Array(pairs.prefix(pairs.count * 6 / 10))
        let follows = correlation(count: quiet.count) { (log(Double(quiet[$0].system) + 1e-6), log(Double(quiet[$0].mic) + 1e-6)) }
        guard follows > 0.5 else { return mic }   // casque : le micro n'entend pas les autres
        let gain = quiet[quiet.count * 5 / 6].ratio   // la médiane de toutes les trames

        // Niveau de retour attendu, avec la traîne de la pièce.
        var keep = [Bool](repeating: true, count: count)
        var echo: Float = 0
        for index in 0..<count {
            var source: Float = 0
            for offset in -1...1 {
                let position = index - lag + offset
                if position >= 0, position < count { source = max(source, systemLevel[position]) }
            }
            echo = max(gain * source, echo * 0.7)
            keep[index] = echo < 0.0003 || micLevel[index] > margin * echo
        }
        removeShortRuns(&keep, of: true, shorterThan: 5)    // un pic du retour n'est pas ma voix
        removeShortRuns(&keep, of: false, shorterThan: 9)   // ne pas hacher ma phrase entre deux syllabes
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

    /// Inverse les suites de la valeur donnée plus courtes que la longueur, sauf en début et en fin de piste.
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
