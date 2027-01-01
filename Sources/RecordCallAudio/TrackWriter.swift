import Foundation

public enum AudioFiles {
    /// Raw tracks written during recording: Float32 mono, 48 kHz, no header.
    public static let mic = "mic.pcm"
    public static let system = "system.pcm"
    public static let output = "audio.m4a"
    public static let sampleRate: Double = 48_000
}

/// Writes a raw track as it comes in. Each block arrives with its time
/// (in seconds since the start of the recording): a late start
/// or a gap during a device change is filled with silence,
/// so that the two tracks stay aligned.
public final class TrackWriter {
    /// Below this, the difference is clock jitter, not a gap.
    private static let gapTolerance = 0.1

    private let handle: FileHandle
    private let lock = NSLock()
    private var frames = 0
    private var closed = false
    private var writeFailed = false

    /// Called once, from the writing thread, if the disk refuses the write
    /// (full, unplugged). What is already written stays readable.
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
        // `write(contentsOf:)` throws a Swift error; the old `write(_:)` crashed the app.
        try samples.withUnsafeBufferPointer { try handle.write(contentsOf: Data(buffer: $0)) }
        frames += samples.count
    }
}
