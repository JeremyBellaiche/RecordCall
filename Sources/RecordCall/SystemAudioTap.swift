import AVFoundation
import CoreAudio
import RecordCallAudio

enum SystemAudioTapError: Error {
    case coreAudio(String, OSStatus)
    case noOutputDevice
    case badFormat
}

/// Captures the computer's sound (everything other apps play) with a
/// Core Audio "process tap" carried by a private aggregate device.
final class SystemAudioTap {
    private let writer: TrackWriter
    private let clock: RecordingClock
    /// Copy of what goes to the file, for the live transcript.
    private let tee: (([Float], Double) -> Void)?
    /// Control queue: setup, teardown, restarts.
    private let queue = DispatchQueue(label: "dev.recordcall.system-tap")
    /// Queue reserved for audio blocks, so that stopping never waits behind them.
    private let ioQueue = DispatchQueue(label: "dev.recordcall.system-tap.io", qos: .userInitiated)
    /// Delays between two restart attempts after a device change.
    private static let retryDelays: [TimeInterval] = [0.5, 1, 2]

    /// Called if the capture stops along the way and cannot resume.
    var onFailure: (() -> Void)?

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tapList: UnsafeMutableAudioBufferListPointer?
    private var listening = false
    private var stopped = false

    private var defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private lazy var outputChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        // Default output changed (headphones plugged in…): we rebuild the tap, same file.
        self?.restart(attempt: 0)
    }

    private var tapFormatAddress = AudioObjectPropertyAddress(
        mSelector: kAudioTapPropertyFormat,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private lazy var tapFormatChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        // Sample rate changed without an output change (AirPods switching to call mode).
        self?.restart(attempt: 0)
    }

    init(writer: TrackWriter, clock: RecordingClock, tee: (([Float], Double) -> Void)? = nil) {
        self.writer = writer
        self.clock = clock
        self.tee = tee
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

    /// On `queue`. Retries a few times: right after a change, the device
    /// is not always ready.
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

    // MARK: - Setup (on `queue`)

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
            let tee = self.tee
            // Number of buffers the tap takes up: a single one if interleaved, one per channel otherwise.
            let tapBuffers = format.isInterleaved ? 1 : Int(format.channelCount)
            let tapList = AudioBufferList.allocate(maximumBuffers: tapBuffers)
            self.tapList = tapList

            var proc: AudioDeviceIOProcID?
            try check(AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, ioQueue) { _, inputData, inputTime, _, _ in
                // If the output is a headset with a microphone (USB, AirPods), its own inputs
                // come before the tap in the list: the system sound is always in the last buffers.
                let all = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
                guard all.count >= tapBuffers else { return }
                for index in 0..<tapBuffers {
                    tapList[index] = all[all.count - tapBuffers + index]
                }
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: tapList.unsafePointer, deallocator: nil) else { return }
                let samples = resampler.process(PCMBufferTools.monoSamples(from: buffer))
                let valid = inputTime.pointee.mFlags.contains(.hostTimeValid) && inputTime.pointee.mHostTime != 0
                let seconds = valid ? clock.seconds(hostTime: inputTime.pointee.mHostTime) : clock.now()
                writer.append(samples, at: seconds)
                tee?(samples, seconds)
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
        if let tapList {
            // Released on the audio queue, hence after the last block still pending.
            ioQueue.async { free(tapList.unsafeMutablePointer) }
            self.tapList = nil
        }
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
