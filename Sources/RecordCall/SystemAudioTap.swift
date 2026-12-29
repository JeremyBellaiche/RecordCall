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
    private let queue = DispatchQueue(label: "dev.recordcall.system-tap")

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
        self?.restart()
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

    private func restart() {
        guard !stopped else { return }
        tearDown()
        do {
            try setUp()
        } catch {
            NSLog("RecordCall : reprise du son système impossible : %@", String(describing: error))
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
            let outputUID = try Self.defaultOutputDeviceUID()
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "RecordCall",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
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
            try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue) { _, inputData, inputTime, _, _ in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: inputData, deallocator: nil) else { return }
                let samples = resampler.process(PCMBufferTools.monoSamples(from: buffer))
                let valid = inputTime.pointee.mFlags.contains(.hostTimeValid) && inputTime.pointee.mHostTime != 0
                let seconds = valid ? clock.seconds(hostTime: inputTime.pointee.mHostTime) : clock.now()
                writer.append(samples, at: seconds)
            }, "création de l'IOProc")
            procID = proc
            try check(AudioDeviceStart(aggregateID, procID), "démarrage de la capture")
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

    private static func defaultOutputDeviceUID() throws -> String {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown
        else { throw SystemAudioTapError.noOutputDevice }

        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<CFString?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr, let uid else {
            throw SystemAudioTapError.noOutputDevice
        }
        return uid.takeRetainedValue() as String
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
