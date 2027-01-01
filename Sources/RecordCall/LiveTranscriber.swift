import Foundation
import RecordCallAudio
import RecordCallCore

/// Transcribes a call while it is being recorded: cuts each track into utterances
/// and hands them to Whisper one at a time. Nothing is written to disk.
final class LiveTranscriber: @unchecked Sendable {
    private struct Track {
        var resampler = try? MonoResampler(inputRate: AudioFiles.sampleRate, outputRate: UtteranceDetector.sampleRate)
        var detector = UtteranceDetector()
    }

    private let engine: WhisperEngine
    private let model: TranscriptionModel
    private let language: TranscriptionLanguage
    /// Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "dev.recordcall.live", qos: .userInitiated)
    private var mic = Track()
    private var system = Track()
    private var pending: [(speaker: LiveSpeaker, utterance: Utterance)] = []
    /// When the others spoke lately, to tell their echo in the microphone from "me".
    private var othersRanges: [ClosedRange<Double>] = []
    private var meSpeaking = false
    private var started = false
    private var stopped = false
    private var working = false
    private var languageLock = LanguageLock()
    // Prints what is heard: never in a distributed build.
    #if DEBUG || RECORDCALL_DIAGNOSTICS
    private let debug = ProcessInfo.processInfo.environment["RECORDCALL_DEBUG_LIVE"] != nil
    #else
    private let debug = false
    #endif

    /// A line was transcribed; the second value is the language Whisper heard.
    var onLine: (@MainActor (LiveLine, String) -> Void)?
    /// "Me" started or stopped speaking.
    var onMeSpeaking: (@MainActor (Bool) -> Void)?

    init(engine: WhisperEngine, model: TranscriptionModel, language: TranscriptionLanguage) {
        self.engine = engine
        self.model = model
        self.language = language
    }

    /// From the audio threads: returns at once.
    func ingest(_ speaker: LiveSpeaker, _ samples: [Float], at seconds: Double) {
        queue.async { self.process(speaker, samples, at: seconds) }
    }

    /// Utterances are cut from the first block, but only transcribed from here on.
    func start() {
        queue.async {
            self.started = true
            self.pump()
        }
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.pending = []
        }
    }

    private func process(_ speaker: LiveSpeaker, _ samples: [Float], at seconds: Double) {
        guard !stopped else { return }
        let finished: [Utterance]
        switch speaker {
        case .me:
            guard let resampled = mic.resampler?.process(samples) else { return }
            finished = mic.detector.feed(resampled, at: seconds)
        case .others:
            guard let resampled = system.resampler?.process(samples) else { return }
            finished = system.detector.feed(resampled, at: seconds)
        }
        for utterance in finished {
            if debug { print(String(format: "  live: %@ utterance %.1f-%.1f", speaker == .me ? "mic" : "system", utterance.start, utterance.end)) }
            switch speaker {
            case .others:
                othersRanges.append(utterance.start...utterance.end)
                if othersRanges.count > 20 { othersRanges.removeFirst(othersRanges.count - 20) }
            case .me:
                var others = othersRanges
                // The others may still be talking: their utterance in progress counts too.
                if let start = system.detector.currentStart, start < utterance.end { others.append(start...utterance.end) }
                if EchoRule.isEcho(micStart: utterance.start, micEnd: utterance.end, others: others) {
                    if debug { print("  live: dropped as echo") }
                    continue
                }
            }
            pending = LiveBacklog.trimmed(pending + [(speaker, utterance)])
        }
        // Sound in the microphone while the others talk is most likely their echo.
        let speaking = mic.detector.isSpeaking && !system.detector.isSpeaking
        if speaking != meSpeaking {
            meSpeaking = speaking
            let notify = onMeSpeaking
            Task { @MainActor in notify?(speaking) }
        }
        pump()
    }

    private func pump() {
        guard started, !stopped, !working, !pending.isEmpty else { return }
        let (speaker, utterance) = pending.removeFirst()
        working = true
        let engine = self.engine, model = self.model
        // Automatic detection only until the call's language is known.
        let language = self.language == .auto
            ? languageLock.locked.flatMap(TranscriptionLanguage.init(rawValue:)) ?? .auto
            : self.language
        Task {
            let result: (text: String, language: String)?
            do {
                result = try await engine.transcribeLive(utterance.samples, model: model, language: language)
            } catch {
                NSLog("RecordCall : transcription en direct en échec : %@", String(describing: error))
                result = nil
            }
            if self.debug { print("  live: transcribed [\(result?.language ?? "-")] \"\(result?.text ?? "(failed)")\"") }
            self.queue.async {
                self.working = false
                guard !self.stopped else { return }
                if let result, !result.text.isEmpty {
                    self.languageLock.record(result.language)
                    let line = LiveLine(speaker: speaker, start: utterance.start, end: utterance.end, text: result.text)
                    let notify = self.onLine
                    Task { @MainActor in notify?(line, result.language) }
                }
                self.pump()
            }
        }
    }
}
