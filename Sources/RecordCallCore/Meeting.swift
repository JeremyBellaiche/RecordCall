import Foundation

/// Les valeurs brutes sont le format des fichiers et du webhook : elles ne se traduisent pas.
public enum Speaker: String, Codable, Sendable {
    case me = "Moi"
    case others = "Autres"

    /// Nom affiché, dans la langue de l'utilisateur.
    public var displayName: String {
        switch self {
        case .me: tr("speaker.me")
        case .others: tr("speaker.others")
        }
    }
}

public struct Segment: Equatable, Codable, Sendable {
    public var start: Double
    public var end: Double
    public var speaker: Speaker
    public var text: String
    /// Parmi les autres, la voix reconnue (1, 2, 3… dans l'ordre de prise de parole) ;
    /// `nil` pour moi, ou quand une seule voix a été entendue en face.
    public var voice: Int?

    public init(start: Double, end: Double, speaker: Speaker, text: String, voice: Int? = nil) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
        self.voice = voice
    }

    /// Nom affiché : « Moi », « Autres », ou « Personne 2 » quand les voix ont été distinguées.
    public var speakerName: String {
        if speaker == .others, let voice { return tr("speaker.person", voice) }
        return speaker.displayName
    }
}

public enum MeetingStatus: String, Codable, Sendable {
    /// Enregistrement en cours (ou interrompu par un plantage).
    case recording
    /// Audio finalisé, transcription à faire.
    case recorded
    case transcribed
    case failed
}

public struct Meeting: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// Nom complet de l'app d'origine ; `nil` pour un enregistrement manuel.
    public var appName: String?
    public var appShortName: String?
    public var startedAt: Date
    public var durationSeconds: Int
    public var language: String?
    public var status: MeetingStatus
    public var segments: [Segment]
    public var webhookDelivered: Bool

    public init(id: UUID = UUID(), app: AudioProcess?, startedAt: Date) {
        self.id = id
        self.appName = app?.name
        self.appShortName = app?.shortName
        self.startedAt = startedAt
        self.durationSeconds = 0
        self.language = nil
        self.status = .recording
        self.segments = []
        self.webhookDelivered = false
    }

    public var title: String {
        appShortName.map { tr("meeting.titleWithApp", $0) } ?? tr("meeting.title")
    }
}
