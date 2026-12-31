import Foundation
import RecordCallCore
import SpeakerKit

/// Distingue les voix des autres participants, en local (SpeakerKit, modèles Pyannote).
/// Garde les modèles chargés entre deux réunions.
actor VoiceRecognizer {
    private var kit: SpeakerKit?

    /// Les tours de parole de la piste, chaque voix portant un numéro arbitraire.
    func turns(in samples: [Float]) async throws -> [VoiceTurn] {
        let result = try await loaded().diarize(audioArray: samples)
        return result.segments.compactMap { segment in
            segment.speaker.speakerId.map { VoiceTurn(start: Double(segment.startTime), end: Double(segment.endTime), voice: $0) }
        }
    }

    private func loaded() async throws -> SpeakerKit {
        if let kit { return kit }
        try FileManager.default.createDirectory(at: WhisperEngine.modelsFolder, withIntermediateDirectories: true)
        // Téléchargés au premier usage, dans le dossier de l'app comme les modèles de transcription.
        let created = try await SpeakerKit(PyannoteConfig(downloadBase: WhisperEngine.modelsFolder.path, verbose: false))
        kit = created
        return created
    }
}
