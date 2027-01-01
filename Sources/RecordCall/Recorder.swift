import AVFoundation
import RecordCallAudio
import RecordCallCore

/// Clock shared by both tracks: seconds elapsed since the start of the recording.
struct RecordingClock {
    private let start = mach_absolute_time()
    private let nanosPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    func seconds(hostTime: UInt64) -> Double {
        hostTime > start ? Double(hostTime - start) * nanosPerTick / 1_000_000_000 : 0
    }

    func now() -> Double {
        seconds(hostTime: mach_absolute_time())
    }
}

enum RecorderError: Error {
    case noInputDevice
    case nothingToRecord
}

/// Captures the microphone with AVAudioEngine and follows device changes.
private final class MicCapture {
    private let engine = AVAudioEngine()
    private let writer: TrackWriter
    private let clock: RecordingClock
    /// Copy of what goes to the file, for the live transcript.
    private let tee: (([Float], Double) -> Void)?
    private var observer: NSObjectProtocol?
    private var stopped = false
    private static let retryDelays: [TimeInterval] = [0.5, 1, 2]

    /// Called if the microphone stops along the way and cannot resume.
    var onFailure: (() -> Void)?

    init(writer: TrackWriter, clock: RecordingClock, tee: (([Float], Double) -> Void)? = nil) {
        self.writer = writer
        self.clock = clock
        self.tee = tee
    }

    func start() throws {
        try installAndStart()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // Microphone changed (AirPods connected…): we restart on the new one, same file.
            self?.restart(attempt: 0)
        }
    }

    /// On the main thread. Retries a few times: right after a change,
    /// the new microphone does not always have a valid format.
    private func restart(attempt: Int) {
        guard !stopped else { return }
        engine.stop()
        do {
            try installAndStart()
        } catch {
            NSLog("RecordCall : reprise du micro impossible (essai %d) : %@", attempt + 1, String(describing: error))
            if attempt < Self.retryDelays.count {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.retryDelays[attempt]) { [weak self] in
                    self?.restart(attempt: attempt + 1)
                }
            } else {
                onFailure?()
            }
        }
    }

    func stop() {
        stopped = true
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }

    private func installAndStart() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noInputDevice }
        let resampler = try MonoResampler(inputRate: format.sampleRate)
        let writer = self.writer
        let clock = self.clock
        let tee = self.tee

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
            let samples = resampler.process(PCMBufferTools.monoSamples(from: buffer))
            let seconds = time.isHostTimeValid ? clock.seconds(hostTime: time.hostTime) : clock.now()
            writer.append(samples, at: seconds)
            tee?(samples, seconds)
        }
        engine.prepare()
        try engine.start()
    }
}

/// Records a meeting: microphone and computer sound, two aligned tracks,
/// written as they come into the meeting's folder.
final class Recorder {
    private let folder: URL
    private var micWriter: TrackWriter?
    private var systemWriter: TrackWriter?
    private var mic: MicCapture?
    private var system: SystemAudioTap?

    /// Problem that occurred during recording (message ready to display). Can come from any thread.
    var onProblem: ((String) -> Void)?

    /// Live transcript: receives a copy of each block (48 kHz mono, seconds since the start),
    /// on the audio threads, after it went to the file. Set before `start()`.
    var onSamples: ((LiveSpeaker, [Float], Double) -> Void)?

    init(folder: URL) {
        self.folder = folder
    }

    /// Starts whatever can be started. A single available track is enough: the other
    /// will be reported as silent at the end. Throws an error if nothing starts.
    @discardableResult
    func start() async throws -> CaptureStartReport {
        let micGranted = await AVCaptureDevice.requestAccess(for: .audio)

        let clock = RecordingClock()
        let micWriter = try TrackWriter(url: folder.appendingPathComponent(AudioFiles.mic))
        let systemWriter = try TrackWriter(url: folder.appendingPathComponent(AudioFiles.system))
        self.micWriter = micWriter
        self.systemWriter = systemWriter
        let diskProblem: () -> Void = { [weak self] in
            self?.onProblem?(tr("problem.writeFailed"))
        }
        micWriter.onFailure = diskProblem
        systemWriter.onFailure = diskProblem

        var report = CaptureStartReport(micAccessGranted: micGranted, micStarted: false, systemStarted: false)
        let onSamples = self.onSamples
        let mic = MicCapture(writer: micWriter, clock: clock, tee: onSamples.map { send in { send(.me, $0, $1) } })
        mic.onFailure = { [weak self] in
            self?.onProblem?(tr("problem.micStopped"))
        }
        do {
            try mic.start()
            self.mic = mic
            report.micStarted = true
        } catch {
            NSLog("RecordCall : micro indisponible : %@", String(describing: error))
        }

        let system = SystemAudioTap(writer: systemWriter, clock: clock, tee: onSamples.map { send in { send(.others, $0, $1) } })
        system.onFailure = { [weak self] in
            self?.onProblem?(tr("problem.systemStopped"))
        }
        do {
            try system.start()
            self.system = system
            report.systemStarted = true
        } catch {
            NSLog("RecordCall : son système indisponible : %@", String(describing: error))
        }

        if !report.micStarted, !report.systemStarted {
            micWriter.close()
            systemWriter.close()
            throw RecorderError.nothingToRecord
        }
        return report
    }

    func stop() async throws -> RecordingResult {
        mic?.stop()
        system?.stop()
        mic = nil
        system = nil
        micWriter?.close()
        systemWriter?.close()
        let folder = self.folder
        return try await Task.detached(priority: .userInitiated) {
            try AudioFinalizer.finalize(folder: folder)
        }.value
    }
}
