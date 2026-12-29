import Foundation

public enum AudioFiles {
    /// Pistes brutes écrites pendant l'enregistrement : Float32 mono, 48 kHz, sans en-tête.
    public static let mic = "mic.pcm"
    public static let system = "system.pcm"
    public static let output = "audio.m4a"
    public static let sampleRate: Double = 48_000
}

/// Écrit une piste brute au fil de l'eau. Chaque bloc arrive avec son instant
/// (en secondes depuis le début de l'enregistrement) : un retard au démarrage
/// ou un trou pendant un changement de périphérique est comblé par du silence,
/// pour que les deux pistes restent alignées.
public final class TrackWriter {
    /// En deçà, l'écart est de la gigue d'horloge, pas un trou.
    private static let gapTolerance = 0.1

    private let handle: FileHandle
    private let lock = NSLock()
    private var frames = 0
    private var closed = false

    public init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
    }

    public var framesWritten: Int {
        lock.lock(); defer { lock.unlock() }
        return frames
    }

    public func append(_ samples: [Float], at seconds: Double) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, !samples.isEmpty else { return }
        let expected = Int(seconds * AudioFiles.sampleRate)
        if expected - frames > Int(Self.gapTolerance * AudioFiles.sampleRate) {
            write([Float](repeating: 0, count: expected - frames))
        }
        write(samples)
    }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        try? handle.close()
    }

    private func write(_ samples: [Float]) {
        samples.withUnsafeBufferPointer { handle.write(Data(buffer: $0)) }
        frames += samples.count
    }
}
