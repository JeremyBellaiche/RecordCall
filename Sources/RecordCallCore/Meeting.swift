import Foundation

/// The raw values are the format of the files and the webhook: they are not translated.
public enum Speaker: String, Codable, Sendable {
    case me = "Moi"
    case others = "Autres"

    /// Displayed name, in the user's language.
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
    /// Among the others, the recognised voice (1, 2, 3... in order of first speaking);
    /// `nil` for me, or when only one voice was heard on the other side.
    public var voice: Int?

    public init(start: Double, end: Double, speaker: Speaker, text: String, voice: Int? = nil) {
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
        self.voice = voice
    }

    /// Displayed name: "Me", "Others", or "Person 2" when the voices were told apart.
    public var speakerName: String {
        if speaker == .others, let voice { return tr("speaker.person", voice) }
        return speaker.displayName
    }
}

public enum MeetingStatus: String, Codable, Sendable {
    /// Recording in progress (or interrupted by a crash).
    case recording
    /// Audio finalised, transcription still to do.
    case recorded
    case transcribed
    case failed
}

public struct Meeting: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// Full name of the originating app; `nil` for a manual recording.
    public var appName: String?
    public var appShortName: String?
    public var startedAt: Date
    public var durationSeconds: Int
    public var language: String?
    public var status: MeetingStatus
    public var segments: [Segment]
    public var webhookDelivered: Bool
    /// Real names given to the other voices, keyed by voice number ("0" for the single,
    /// unnumbered voice); `nil` when none has been named.
    public var speakerNames: [String: String]?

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

    public var title: String { Self.title(appShortName: appShortName) }

    static func title(appShortName: String?) -> String {
        appShortName.map { tr("meeting.titleWithApp", $0) } ?? tr("meeting.title")
    }

    /// Displayed name of a segment's speaker: the real name if one was given, else "Person 2", "Others", "Me".
    public func speakerName(for segment: Segment) -> String {
        if segment.speaker == .others, let name = speakerNames?[Self.nameKey(segment.voice)] { return name }
        return segment.speakerName
    }

    /// Names one of the other voices (`nil`: the single, unnumbered one). An empty name restores the default.
    public mutating func renameVoice(_ voice: Int?, to name: String) {
        var names = speakerNames ?? [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        names[Self.nameKey(voice)] = trimmed.isEmpty ? nil : trimmed
        speakerNames = names.isEmpty ? nil : names
    }

    private static func nameKey(_ voice: Int?) -> String { String(voice ?? 0) }
}

/// A meeting without its transcript: what a list needs.
public struct MeetingHeader: Decodable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var appName: String?
    public var appShortName: String?
    public var startedAt: Date
    public var durationSeconds: Int
    public var language: String?
    public var status: MeetingStatus

    public init(_ meeting: Meeting) {
        id = meeting.id
        appName = meeting.appName
        appShortName = meeting.appShortName
        startedAt = meeting.startedAt
        durationSeconds = meeting.durationSeconds
        language = meeting.language
        status = meeting.status
    }

    public var title: String { Meeting.title(appShortName: appShortName) }
}
