import Foundation

/// Offline echo cancellation: learns how the others' sound reaches the microphone
/// (speakers, room) and subtracts it. What remains is whatever else the microphone picked up: my voice.
///
/// The computation runs per frequency band, over ten-second blocks: in each
/// band, the echo is modelled as a mix of the last frames of the original sound, fitted
/// by least squares. My voice, unrelated to the others', does not skew this fit.
enum EchoCanceller {
    static let size = 512          // 32 ms at 16 kHz
    static let hop = 256
    static let taps = 10           // 160 ms of tail
    static let lookahead = 1
    static let blockFrames = 625   // 10 s

    /// delay: approximate delay of the echo in the microphone, in samples.
    static func cancel(mic: [Float], system: [Float], delay: Int) -> [Float] {
        let length = min(mic.count, system.count)
        guard length >= size * 2 else { return mic }
        let frames = (length - size) / hop + 1
        let bins = size / 2 + 1
        let fft = FFT(size: size)
        let window = (0..<size).map { Float(sin(Double.pi * (Double($0) + 0.5) / Double(size))) }

        var output = [Float](repeating: 0, count: mic.count)
        var weight = [Float](repeating: 0, count: mic.count)
        var re = [Float](repeating: 0, count: size), im = [Float](repeating: 0, count: size)

        var first = 0
        while first < frames {
            let count = min(blockFrames, frames - first)
            // Spectra of the original sound (with the history needed) and of the microphone.
            let historyFrames = count + taps
            let base = first + lookahead - (taps - 1)
            var xRe = [Float](repeating: 0, count: historyFrames * bins), xIm = xRe
            var power: Float = 0
            for local in 0..<historyFrames {
                let start = (base + local) * hop - delay
                var any = false
                for n in 0..<size {
                    let position = start + n
                    let sample = position >= 0 && position < system.count ? system[position] : 0
                    if sample != 0 { any = true }
                    re[n] = sample * window[n]; im[n] = 0
                }
                guard any else { continue }
                fft.transform(&re, &im, inverse: false)
                for bin in 0..<bins {
                    xRe[local * bins + bin] = re[bin]; xIm[local * bins + bin] = im[bin]
                    power += re[bin] * re[bin] + im[bin] * im[bin]
                }
            }
            var yRe = [Float](repeating: 0, count: count * bins), yIm = yRe
            for local in 0..<count {
                let start = (first + local) * hop
                for n in 0..<size { re[n] = mic[start + n] * window[n]; im[n] = 0 }
                fft.transform(&re, &im, inverse: false)
                for bin in 0..<bins { yRe[local * bins + bin] = re[bin]; yIm[local * bins + bin] = im[bin] }
            }

            // The others are silent for the whole block: nothing to subtract.
            if power / Float(historyFrames * bins) > 1e-7 {
                subtractEcho(xRe: xRe, xIm: xIm, yRe: &yRe, yIm: &yIm, count: count, bins: bins)
            }

            for local in 0..<count {
                for bin in 0..<bins { re[bin] = yRe[local * bins + bin]; im[bin] = yIm[local * bins + bin] }
                for bin in 1..<(size / 2) { re[size - bin] = re[bin]; im[size - bin] = -im[bin] }
                fft.transform(&re, &im, inverse: true)
                let start = (first + local) * hop
                for n in 0..<size {
                    output[start + n] += re[n] * window[n]
                    weight[start + n] += window[n] * window[n]
                }
            }
            first += count
        }
        // At the edges, a single window covers the signal: we fill in with the original microphone.
        for index in output.indices { output[index] += (1 - min(weight[index], 1)) * mic[index] }
        return output
    }

    /// Fits each band's filter on the block, then removes the estimated echo from the microphone.
    private static func subtractEcho(xRe: [Float], xIm: [Float], yRe: inout [Float], yIm: inout [Float], count: Int, bins: Int) {
        let k = taps
        var rRe = [Double](repeating: 0, count: k * k), rIm = rRe
        var pRe = [Double](repeating: 0, count: k), pIm = pRe
        var hRe = [Double](repeating: 0, count: k), hIm = hRe
        xRe.withUnsafeBufferPointer { xr in xIm.withUnsafeBufferPointer { xi in
            for bin in 0..<bins {
                for index in 0..<(k * k) { rRe[index] = 0; rIm[index] = 0 }
                for index in 0..<k { pRe[index] = 0; pIm[index] = 0 }
                // Tap j of frame t is the original frame t + lookahead - j.
                for t in 0..<count {
                    let row = (t + k - 1) * bins + bin
                    let yr = Double(yRe[t * bins + bin]), yi = Double(yIm[t * bins + bin])
                    for i in 0..<k {
                        let ar = Double(xr[row - i * bins]), ai = Double(xi[row - i * bins])
                        pRe[i] += ar * yr + ai * yi
                        pIm[i] += ar * yi - ai * yr
                        for j in i..<k {
                            let br = Double(xr[row - j * bins]), bi = Double(xi[row - j * bins])
                            rRe[i * k + j] += ar * br + ai * bi
                            rIm[i * k + j] += ar * bi - ai * br
                        }
                    }
                }
                var trace = 0.0
                for i in 0..<k { trace += rRe[i * k + i] }
                guard trace > 1e-9 else { continue }
                for i in 0..<k {
                    rRe[i * k + i] += trace / Double(k) * 1e-3
                    for j in 0..<i { rRe[i * k + j] = rRe[j * k + i]; rIm[i * k + j] = -rIm[j * k + i] }
                }
                solve(&rRe, &rIm, &pRe, &pIm, &hRe, &hIm, k)
                for t in 0..<count {
                    let row = (t + k - 1) * bins + bin
                    var er = 0.0, ei = 0.0
                    for j in 0..<k {
                        let br = Double(xr[row - j * bins]), bi = Double(xi[row - j * bins])
                        er += hRe[j] * br - hIm[j] * bi
                        ei += hRe[j] * bi + hIm[j] * br
                    }
                    let index = t * bins + bin
                    var outR = Double(yRe[index]) - er, outI = Double(yIm[index]) - ei
                    // What the filter could not remove (a saturating loudspeaker, a changing
                    // room) is proportional to the estimated echo: we attenuate it.
                    let rest = outR * outR + outI * outI, echo = er * er + ei * ei
                    if rest > 0 {
                        let gain = max(0.1, 1 - 0.1 * echo / rest)
                        outR *= gain; outI *= gain
                    }
                    yRe[index] = Float(outR); yIm[index] = Float(outI)
                }
            }
        } }
    }

    /// Solves R h = p (complex) by Gaussian elimination with pivoting.
    private static func solve(_ aRe: inout [Double], _ aIm: inout [Double], _ bRe: inout [Double], _ bIm: inout [Double],
                              _ xRe: inout [Double], _ xIm: inout [Double], _ n: Int) {
        for column in 0..<n {
            var pivot = column
            var largest = 0.0
            for row in column..<n {
                let size = aRe[row * n + column] * aRe[row * n + column] + aIm[row * n + column] * aIm[row * n + column]
                if size > largest { largest = size; pivot = row }
            }
            guard largest > 0 else { for i in 0..<n { xRe[i] = 0; xIm[i] = 0 }; return }
            if pivot != column {
                for j in 0..<n { aRe.swapAt(pivot * n + j, column * n + j); aIm.swapAt(pivot * n + j, column * n + j) }
                bRe.swapAt(pivot, column); bIm.swapAt(pivot, column)
            }
            let dr = aRe[column * n + column], di = aIm[column * n + column]
            for row in (column + 1)..<n {
                let nr = aRe[row * n + column], ni = aIm[row * n + column]
                let fr = (nr * dr + ni * di) / largest, fi = (ni * dr - nr * di) / largest
                if fr == 0, fi == 0 { continue }
                for j in column..<n {
                    let cr = aRe[column * n + j], ci = aIm[column * n + j]
                    aRe[row * n + j] -= fr * cr - fi * ci
                    aIm[row * n + j] -= fr * ci + fi * cr
                }
                bRe[row] -= fr * bRe[column] - fi * bIm[column]
                bIm[row] -= fr * bIm[column] + fi * bRe[column]
            }
        }
        for row in stride(from: n - 1, through: 0, by: -1) {
            var sr = bRe[row], si = bIm[row]
            for j in (row + 1)..<n {
                sr -= aRe[row * n + j] * xRe[j] - aIm[row * n + j] * xIm[j]
                si -= aRe[row * n + j] * xIm[j] + aIm[row * n + j] * xRe[j]
            }
            let dr = aRe[row * n + row], di = aIm[row * n + row], norm = dr * dr + di * di
            xRe[row] = (sr * dr + si * di) / norm
            xIm[row] = (si * dr - sr * di) / norm
        }
    }
}

/// Fast Fourier transform (size: a power of two).
struct FFT {
    let size: Int
    private let cosines: [Float]
    private let sines: [Float]
    private let reversed: [Int]

    init(size: Int) {
        self.size = size
        cosines = (0..<size / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
        sines = (0..<size / 2).map { Float(sin(2 * Double.pi * Double($0) / Double(size))) }
        let bits = size.trailingZeroBitCount
        reversed = (0..<size).map { index in
            var value = 0
            for bit in 0..<bits where index & (1 << bit) != 0 { value |= 1 << (bits - 1 - bit) }
            return value
        }
    }

    func transform(_ re: inout [Float], _ im: inout [Float], inverse: Bool) {
        for index in 0..<size where index < reversed[index] {
            re.swapAt(index, reversed[index]); im.swapAt(index, reversed[index])
        }
        var length = 2
        while length <= size {
            let half = length / 2, step = size / length
            var start = 0
            while start < size {
                for offset in 0..<half {
                    let wr = cosines[offset * step], wi = inverse ? sines[offset * step] : -sines[offset * step]
                    let a = start + offset, b = a + half
                    let tr = re[b] * wr - im[b] * wi, ti = re[b] * wi + im[b] * wr
                    re[b] = re[a] - tr; im[b] = im[a] - ti
                    re[a] += tr; im[a] += ti
                }
                start += length
            }
            length *= 2
        }
        if inverse {
            let scale = 1 / Float(size)
            for index in 0..<size { re[index] *= scale; im[index] *= scale }
        }
    }
}
