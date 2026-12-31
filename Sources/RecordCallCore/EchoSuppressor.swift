import Foundation

/// En haut-parleur, la voix des autres ressort des enceintes et revient dans le micro :
/// transcrite deux fois, elle apparaît une fois pour « Autres », une fois pour « Moi ».
/// Avant de transcrire le micro, on en soustrait donc ce retour, puis on coupe ce qu'il en reste.
public enum EchoSuppressor {
    /// Le micro n'est gardé, pendant que les autres parlent, que s'il dépasse le retour attendu de ce facteur.
    static let margin: Float = 2.5
    /// Après soustraction, le reste du retour est faible et régulier : une marge plus fine suffit,
    /// et laisse passer une voix bien plus basse que le retour d'origine.
    static let restMargin: Float = 1.6

    /// Le micro débarrassé de la voix des autres. Inchangé s'il ne les entend pas (casque).
    public static func clean(mic: [Float], system: [Float], sampleRate: Double = 16_000) -> [Float] {
        let frame = max(1, Int(sampleRate / 50))
        guard let echo = detect(mic: mic, system: system, frame: frame, mustFollow: true) else { return mic }
        // D'abord soustraire le retour : ma voix reste, même plus faible que lui.
        let cancelled = EchoCanceller.cancel(mic: mic, system: system, delay: echo.lag * frame)
        // Puis couper ce que la soustraction a laissé passer.
        guard let rest = detect(mic: cancelled, system: system, frame: frame, mustFollow: false, lag: echo.lag) else { return cancelled }
        return gate(cancelled, echo: Echo(lag: echo.lag, gain: min(rest.gain, echo.gain), micLevel: rest.micLevel, systemLevel: rest.systemLevel), frame: frame, margin: restMargin)
    }

    /// Coupe le micro là où il ne contient que le retour des enceintes, sans rien soustraire.
    public static func suppress(mic: [Float], system: [Float], sampleRate: Double = 16_000) -> [Float] {
        let frame = max(1, Int(sampleRate / 50))   // trames de 20 ms
        guard let echo = detect(mic: mic, system: system, frame: frame, mustFollow: true) else { return mic }
        return gate(mic, echo: echo, frame: frame, margin: margin)
    }

    private struct Echo {
        var lag: Int            // retard du retour, en trames
        var gain: Float         // niveau du retour par rapport au son d'origine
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

        // Retard du retour (enceintes, pièce, décalage entre les deux captures).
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

        // Là où les autres parlent, le micro suit-il leur niveau ? On écarte les trames
        // où le micro est le plus fort par rapport à eux : c'est moi qui parle par-dessus.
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
            guard follows > 0.5 else { return nil }   // casque : le micro n'entend pas les autres
        }
        let gain = quiet[quiet.count * 5 / 6].ratio   // la médiane de toutes les trames
        return Echo(lag: lag, gain: gain, micLevel: micLevel, systemLevel: systemLevel)
    }

    private static func gate(_ mic: [Float], echo found: Echo, frame: Int, margin: Float) -> [Float] {
        let count = found.micLevel.count
        // Niveau de retour attendu, avec la traîne de la pièce.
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
