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
    private var writeFailed = false

    /// Appelé une fois, depuis le fil d'écriture, si le disque refuse l'écriture
    /// (plein, débranché). Ce qui est déjà écrit reste lisible.
    public var onFailure: (() -> Void)?

    public convenience init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        self.init(handle: try FileHandle(forWritingTo: url))
    }

    init(handle: FileHandle) {
        self.handle = handle
    }

    public var failed: Bool {
        lock.lock(); defer { lock.unlock() }
        return writeFailed
    }

    public var framesWritten: Int {
        lock.lock(); defer { lock.unlock() }
        return frames
    }

    public func append(_ samples: [Float], at seconds: Double) {
        lock.lock(); defer { lock.unlock() }
        guard !closed, !writeFailed, !samples.isEmpty else { return }
        let expected = Int(seconds * AudioFiles.sampleRate)
        do {
            if expected - frames > Int(Self.gapTolerance * AudioFiles.sampleRate) {
                try write([Float](repeating: 0, count: expected - frames))
            }
            try write(samples)
        } catch {
            writeFailed = true
            onFailure?()
        }
    }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        try? handle.close()
    }

    private func write(_ samples: [Float]) throws {
        // `write(contentsOf:)` lève une erreur Swift ; l'ancien `write(_:)` faisait planter l'app.
        try samples.withUnsafeBufferPointer { try handle.write(contentsOf: Data(buffer: $0)) }
        frames += samples.count
    }
}
