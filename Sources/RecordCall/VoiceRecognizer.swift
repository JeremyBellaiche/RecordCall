import Foundation
import RecordCallCore
import SpeakerKit

/// Tells the other participants' voices apart, locally (SpeakerKit, Pyannote models).
/// Keeps the models loaded between two meetings.
actor VoiceRecognizer {
    private var kit: SpeakerKit?

    /// The track's speaker turns, each voice carrying an arbitrary number.
    func turns(in samples: [Float]) async throws -> [VoiceTurn] {
        let result = try await loaded().diarize(audioArray: samples)
        return result.segments.compactMap { segment in
            segment.speaker.speakerId.map { VoiceTurn(start: Double(segment.startTime), end: Double(segment.endTime), voice: $0) }
        }
    }

    private func loaded() async throws -> SpeakerKit {
        if let kit { return kit }
        try FileManager.default.createDirectory(at: WhisperEngine.modelsFolder, withIntermediateDirectories: true)
        // Downloaded on first use, into the app's folder like the transcription models.
        let created = try await SpeakerKit(PyannoteConfig(downloadBase: WhisperEngine.modelsFolder.path, verbose: false))
        kit = created
        return created
    }
}
