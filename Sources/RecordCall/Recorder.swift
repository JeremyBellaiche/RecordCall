import AVFoundation
import RecordCallAudio
import RecordCallCore

/// Horloge commune aux deux pistes : secondes écoulées depuis le début de l'enregistrement.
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

/// Capte le micro avec AVAudioEngine et suit les changements de périphérique.
private final class MicCapture {
    private let engine = AVAudioEngine()
    private let writer: TrackWriter
    private let clock: RecordingClock
    private var observer: NSObjectProtocol?
    private var stopped = false
    private static let retryDelays: [TimeInterval] = [0.5, 1, 2]

    /// Appelé si le micro s'arrête en cours de route et ne peut pas reprendre.
    var onFailure: (() -> Void)?

    init(writer: TrackWriter, clock: RecordingClock) {
        self.writer = writer
        self.clock = clock
    }

    func start() throws {
        try installAndStart()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            // Micro changé (AirPods connectés…) : on repart sur le nouveau, même fichier.
            self?.restart(attempt: 0)
        }
    }

    /// Sur le fil principal. Réessaie quelques fois : juste après un changement,
    /// le nouveau micro n'a pas toujours un format valide.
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

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
            let samples = resampler.process(PCMBufferTools.monoSamples(from: buffer))
            let seconds = time.isHostTimeValid ? clock.seconds(hostTime: time.hostTime) : clock.now()
            writer.append(samples, at: seconds)
        }
        engine.prepare()
        try engine.start()
    }
}

/// Enregistre une réunion : micro et son de l'ordinateur, deux pistes alignées,
/// écrites au fil de l'eau dans le dossier de la réunion.
final class Recorder {
    private let folder: URL
    private var micWriter: TrackWriter?
    private var systemWriter: TrackWriter?
    private var mic: MicCapture?
    private var system: SystemAudioTap?

    /// Problème survenu pendant l'enregistrement (message prêt à afficher). Peut arriver de n'importe quel fil.
    var onProblem: ((String) -> Void)?

    init(folder: URL) {
        self.folder = folder
    }

    /// Démarre ce qui peut l'être. Une seule piste disponible suffit : l'autre
    /// sera signalée comme silencieuse à la fin. Lève une erreur si rien ne démarre.
    @discardableResult
    func start() async throws -> CaptureStartReport {
        let micGranted = await AVCaptureDevice.requestAccess(for: .audio)

        let clock = RecordingClock()
        let micWriter = try TrackWriter(url: folder.appendingPathComponent(AudioFiles.mic))
        let systemWriter = try TrackWriter(url: folder.appendingPathComponent(AudioFiles.system))
        self.micWriter = micWriter
        self.systemWriter = systemWriter
        let diskProblem: () -> Void = { [weak self] in
            self?.onProblem?("L'écriture de l'enregistrement a échoué (disque plein ou débranché ?). Ce qui a été capté jusque-là est conservé.")
        }
        micWriter.onFailure = diskProblem
        systemWriter.onFailure = diskProblem

        var report = CaptureStartReport(micAccessGranted: micGranted, micStarted: false, systemStarted: false)
        let mic = MicCapture(writer: micWriter, clock: clock)
        mic.onFailure = { [weak self] in
            self?.onProblem?("Le micro s'est arrêté pendant l'enregistrement et n'a pas pu reprendre : votre voix n'est plus enregistrée.")
        }
        do {
            try mic.start()
            self.mic = mic
            report.micStarted = true
        } catch {
            NSLog("RecordCall : micro indisponible : %@", String(describing: error))
        }

        let system = SystemAudioTap(writer: systemWriter, clock: clock)
        system.onFailure = { [weak self] in
            self?.onProblem?("La capture du son de l'ordinateur s'est arrêtée et n'a pas pu reprendre : les autres participants ne sont plus enregistrés.")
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
