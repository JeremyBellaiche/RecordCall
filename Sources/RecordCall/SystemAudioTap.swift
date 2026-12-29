import AVFoundation
import CoreAudio
import RecordCallAudio

enum SystemAudioTapError: Error {
    case coreAudio(String, OSStatus)
    case noOutputDevice
    case badFormat
}

/// Capte le son de l'ordinateur (tout ce que jouent les autres apps) avec un
/// « process tap » Core Audio porté par un périphérique agrégé privé.
final class SystemAudioTap {
    private let writer: TrackWriter
    private let clock: RecordingClock
    /// File de contrôle : mise en place, démontage, reprises.
    private let queue = DispatchQueue(label: "dev.recordcall.system-tap")
    /// File réservée aux blocs audio, pour que l'arrêt n'attende jamais derrière eux.
    private let ioQueue = DispatchQueue(label: "dev.recordcall.system-tap.io", qos: .userInitiated)
    /// Délais entre deux tentatives de reprise après un changement de périphérique.
    private static let retryDelays: [TimeInterval] = [0.5, 1, 2]

    /// Appelé si la capture s'arrête en cours de route et ne peut pas reprendre.
    var onFailure: (() -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var listening = false
    private var stopped = false

    private var defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private lazy var outputChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        // Sortie par défaut changée (écouteurs branchés…) : on refait le tap, même fichier.
        self?.restart(attempt: 0)
    }

    private var tapFormatAddress = AudioObjectPropertyAddress(
        mSelector: kAudioTapPropertyFormat,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private lazy var tapFormatChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        // Fréquence changée sans changement de sortie (AirPods qui passent en mode appel).
        self?.restart(attempt: 0)
    }

    init(writer: TrackWriter, clock: RecordingClock) {
        self.writer = writer
        self.clock = clock
    }

    func start() throws {
        try queue.sync { try self.setUp() }
        if !listening {
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultOutputAddress, queue, outputChanged)
            listening = true
        }
    }

    func stop() {
        if listening {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultOutputAddress, queue, outputChanged)
            listening = false
        }
        queue.sync {
            self.stopped = true
            self.tearDown()
        }
    }

    /// Sur `queue`. Réessaie quelques fois : juste après un changement, le périphérique
    /// n'est pas toujours prêt.
    private func restart(attempt: Int) {
        guard !stopped else { return }
        tearDown()
        do {
            try setUp()
        } catch {
            NSLog("RecordCall : reprise du son système impossible (essai %d) : %@", attempt + 1, String(describing: error))
            if attempt < Self.retryDelays.count {
                queue.asyncAfter(deadline: .now() + Self.retryDelays[attempt]) { [weak self] in
                    self?.restart(attempt: attempt + 1)
                }
            } else {
                onFailure?()
            }
        }
    }

    // MARK: - Mise en place (sur `queue`)

    private func setUp() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "RecordCall"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "création du tap")
        tapID = tap

        do {
            // Le périphérique agrégé ne contient que le tap, sans la sortie matérielle :
            // avec un casque USB ou des AirPods en sous-périphérique, son propre micro
            // arriverait en premier dans les blocs audio, à la place du son système.
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "RecordCall",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[String: Any]](),
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            var device = AudioObjectID(kAudioObjectUnknown)
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), "création du périphérique agrégé")
            aggregateID = device

            var streamDescription = try Self.tapFormat(tapID)
            guard let format = AVAudioFormat(streamDescription: &streamDescription), format.sampleRate > 0 else {
                throw SystemAudioTapError.badFormat
            }
            let resampler = try MonoResampler(inputRate: format.sampleRate)
            let writer = self.writer
            let clock = self.clock

            var proc: AudioDeviceIOProcID?
            try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, ioQueue) { _, inputData, inputTime, _, _ in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inputData, deallocator: nil) else { return }
                let samples = resampler.process(PCMBufferTools.monoSamples(from: buffer))
                let valid = inputTime.pointee.mFlags.contains(.hostTimeValid) && inputTime.pointee.mHostTime != 0
                let seconds = valid ? clock.seconds(hostTime: inputTime.pointee.mHostTime) : clock.now()
                writer.append(samples, at: seconds)
            }, "création de l'IOProc")
            procID = proc
            try check(AudioDeviceStart(aggregateID, procID), "démarrage de la capture")
            AudioObjectAddPropertyListenerBlock(tapID, &tapFormatAddress, queue, tapFormatChanged)
        } catch {
            tearDown()
            throw error
        }
    }

    private func tearDown() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioObjectRemovePropertyListenerBlock(tapID, &tapFormatAddress, queue, tapFormatChanged)
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: - Core Audio

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { throw SystemAudioTapError.coreAudio(step, status) }
    }

    private static func tapFormat(_ tap: AudioObjectID) throws -> AudioStreamBasicDescription {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format) == noErr else {
            throw SystemAudioTapError.badFormat
        }
        return format
    }
}
