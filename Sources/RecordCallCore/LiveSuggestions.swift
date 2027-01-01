import Foundation

public enum LiveSpeaker: Sendable {
    case me, others
}

/// One line of the live transcript.
public struct LiveLine: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let speaker: LiveSpeaker
    /// Seconds since the start of the recording.
    public let start: Double
    public let end: Double
    public let text: String

    public init(id: UUID = UUID(), speaker: LiveSpeaker, start: Double, end: Double, text: String) {
        self.id = id
        self.speaker = speaker
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Without headphones the microphone picks up the others' voices. Live, a microphone
/// utterance that mostly overlaps what the others were saying is dropped; the fine
/// cleaning stays with the final transcription.
public enum EchoRule {
    public static func isEcho(micStart: Double, micEnd: Double, others: [ClosedRange<Double>]) -> Bool {
        let length = micEnd - micStart
        guard length > 0 else { return false }
        let overlap = others.reduce(0.0) { total, range in
            total + max(0, min(micEnd, range.upperBound) - max(micStart, range.lowerBound))
        }
        return overlap >= length / 2
    }
}

/// When to ask for replies: the others have just finished saying something
/// substantial, and "me" is not already answering.
public enum SuggestionTrigger {
    public static let minWords = 4

    public static func shouldSuggest(after line: LiveLine, meSpeaking: Bool) -> Bool {
        guard line.speaker == .others, !meSpeaking else { return false }
        return line.text.split(whereSeparator: \.isWhitespace).count >= minWords
    }
}

/// What is sent to the language model.
public enum SuggestionPrompt {
    /// Characters of transcript sent: two to three minutes of conversation, well within
    /// the small context window of an on-device model.
    public static let budget = 6_000

    public static let instructions = """
    You are a meeting coach whispering to one participant, called Me. Read the transcript, then write what Me could say next.
    Rules:
    - Write at most 3 replies, one per line, each under 15 words, in the language of the transcript.
    - Each reply must be new: never repeat or rephrase a line Me already said.
    - Answer the last thing the Others said. Defend Me's position, politely. Good replies point out something the Others said earlier that supports Me, or ask a pointed question.
    - Never mention a number, name or fact that is not in the transcript.
    - Output only the replies, with no speaker label, numbering or comment.
    """

    /// "Me: …" / "Others: …", oldest first, keeping the most recent lines that fit the budget.
    /// The latest line is always kept.
    public static func transcript(_ lines: [LiveLine], budget: Int = budget) -> String {
        var kept: [String] = []
        var used = 0
        for line in lines.reversed() {
            let text = (line.speaker == .me ? "Me: " : "Others: ") + line.text
            if !kept.isEmpty, used + text.count + 1 > budget { break }
            kept.append(text)
            used += text.count + 1
        }
        return kept.reversed().joined(separator: "\n")
    }

    public static func request(_ lines: [LiveLine], budget: Int = budget) -> String {
        "Transcript:\n" + transcript(lines, budget: budget) + "\n\nWrite the replies Me could say now."
    }
}

/// Reads the model's answer: one reply per line, whatever decoration it added.
public enum SuggestionParser {
    public static let maxReplies = 3
    private static let quotes = CharacterSet(charactersIn: "\"'«»“”‘’ \t")
    private static let labels = ["me:", "me :", "moi:", "moi :"]

    public static func replies(from text: String) -> [String] {
        var replies: [String] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            // Bullets ("- ", "• ", "* ") and numbering ("1. ", "2) ").
            if let first = line.first, "-•*–—".contains(first) {
                line = String(line.dropFirst())
            } else if let range = line.range(of: #"^\d+[.)]\s*"#, options: .regularExpression) {
                line.removeSubrange(range)
            }
            line = line.trimmingCharacters(in: .whitespaces)
            if let label = labels.first(where: { line.lowercased().hasPrefix($0) }) {
                line = String(line.dropFirst(label.count))
            }
            line = line.trimmingCharacters(in: quotes)
            guard !line.isEmpty else { continue }
            replies.append(line)
            if replies.count == maxReplies { break }
        }
        return replies
    }
}

/// With automatic detection, Whisper guesses the language again on each short utterance
/// and sometimes gets it wrong, which garbles the line. Once the same language has been
/// heard twice, the rest of the call is transcribed in it.
public struct LanguageLock: Sendable {
    private var counts: [String: Int] = [:]
    public private(set) var locked: String?

    public init() {}

    public mutating func record(_ language: String) {
        guard locked == nil, !language.isEmpty else { return }
        counts[language, default: 0] += 1
        if counts[language] == 2 { locked = language }
    }
}

/// The live transcript must stay current rather than complete: when utterances
/// pile up faster than they are transcribed, the oldest are dropped.
public enum LiveBacklog {
    public static let limit = 3

    public static func trimmed<T>(_ pending: [T]) -> [T] {
        Array(pending.suffix(limit))
    }
}

/// Several generations failing in a row deserve a word to the user; one does not.
public struct FailureStreak: Sendable {
    public static let limit = 3
    private var failures = 0

    public init() {}

    public var isFailing: Bool { failures >= Self.limit }

    public mutating func record(success: Bool) {
        failures = success ? 0 : failures + 1
    }
}

/// Which local language model writes the replies.
public enum SuggestionModelChoice: Equatable, Hashable, Sendable {
    /// The model built into macOS (Apple Intelligence).
    case apple
    /// A model served by Ollama on this Mac, by its name ("qwen3:8b").
    case ollama(String)

    private static let ollamaPrefix = "ollama:"

    /// The stored form; anything unreadable falls back to the built-in model.
    public init(rawValue: String) {
        if rawValue.hasPrefix(Self.ollamaPrefix), rawValue.count > Self.ollamaPrefix.count {
            self = .ollama(String(rawValue.dropFirst(Self.ollamaPrefix.count)))
        } else {
            self = .apple
        }
    }

    public var rawValue: String {
        switch self {
        case .apple: "apple"
        case let .ollama(name): Self.ollamaPrefix + name
        }
    }
}

/// Whether the chosen language model can be used, and why not.
public enum SuggestionAvailability: Equatable, Sendable {
    case available, needsNewerSystem, deviceNotEligible, intelligenceDisabled, modelNotReady, unknown
    /// Ollama does not answer on this Mac.
    case ollamaNotRunning
    /// Ollama answers, but no longer has the chosen model.
    case ollamaModelMissing

    /// Text for the user; nil when available.
    public var message: String? {
        switch self {
        case .available: nil
        case .needsNewerSystem: tr("live.unavailable.needsNewerSystem")
        case .deviceNotEligible: tr("live.unavailable.deviceNotEligible")
        case .intelligenceDisabled: tr("live.unavailable.intelligenceDisabled")
        case .modelNotReady: tr("live.unavailable.modelNotReady")
        case .unknown: tr("live.unavailable.unknown")
        case .ollamaNotRunning: tr("live.unavailable.ollamaNotRunning")
        case .ollamaModelMissing: tr("live.unavailable.ollamaModelMissing")
        }
    }
}
