import Foundation

/// What is sent to the webhook after a transcription. The audio is never part of it.
public struct WebhookPayload: Equatable, Sendable {
    public static let schemaVersion = 1

    public var id: UUID
    public var test: Bool
    public var title: String
    public var app: String?
    public var startedAt: Date
    public var durationSeconds: Int
    public var language: String?
    public var segments: [Segment]
    /// Real names given to the other voices, keyed by the segments' `voice` number.
    public var speakerNames: [String: String]
    public var markdown: String

    public init(meeting: Meeting, markdown: String, test: Bool = false) {
        id = meeting.id
        self.test = test
        title = meeting.title
        app = meeting.appName
        startedAt = meeting.startedAt
        durationSeconds = meeting.durationSeconds
        language = meeting.language
        segments = meeting.segments
        speakerNames = meeting.speakerNames ?? [:]
        self.markdown = markdown
    }

    /// Sample payload for "Send a test".
    public static func sample() -> WebhookPayload {
        var meeting = Meeting(app: AudioProcess(bundleID: "dev.recordcall.app", name: "RecordCall"), startedAt: Date())
        meeting.durationSeconds = 12
        meeting.language = L10n.languageCode
        meeting.segments = [
            Segment(start: 0, end: 4, speaker: .me, text: tr("webhook.sample.me")),
            Segment(start: 5, end: 9, speaker: .others, text: tr("webhook.sample.others")),
        ]
        return WebhookPayload(meeting: meeting, markdown: MarkdownRenderer.render(meeting), test: true)
    }

    public func encoded(timeZone: TimeZone = .current) throws -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        let body = Body(
            schema_version: Self.schemaVersion,
            id: id.uuidString.lowercased(),
            test: test,
            title: title,
            app: app,
            started_at: formatter.string(from: startedAt),
            duration_seconds: durationSeconds,
            language: language,
            segments: segments,
            speaker_names: speakerNames,
            markdown: markdown
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(body)
    }

    private struct Body: Encodable {
        let schema_version: Int
        let id: String
        let test: Bool
        let title: String
        let app: String?
        let started_at: String
        let duration_seconds: Int
        let language: String?
        let segments: [Segment]
        let speaker_names: [String: String]
        let markdown: String

        // Written by hand so that missing fields go out as `null` rather than disappearing.
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(schema_version, forKey: .schema_version)
            try container.encode(id, forKey: .id)
            try container.encode(test, forKey: .test)
            try container.encode(title, forKey: .title)
            try container.encode(app, forKey: .app)
            try container.encode(started_at, forKey: .started_at)
            try container.encode(duration_seconds, forKey: .duration_seconds)
            try container.encode(language, forKey: .language)
            try container.encode(segments, forKey: .segments)
            try container.encode(speaker_names, forKey: .speaker_names)
            try container.encode(markdown, forKey: .markdown)
        }

        enum CodingKeys: String, CodingKey {
            case schema_version, id, test, title, app, started_at, duration_seconds, language, segments, speaker_names, markdown
        }
    }
}

public enum WebhookURL {
    /// Accepts only https, plus http to the local machine for testing.
    public static func validate(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              let url = components.url
        else { return nil }
        switch scheme {
        case "https": return url
        case "http": return ["localhost", "127.0.0.1"].contains(host) ? url : nil
        default: return nil
        }
    }
}

public protocol HTTPTransport: Sendable {
    /// Sends `body` as a JSON POST and returns the HTTP status code of the response.
    func post(_ body: Data, to url: URL, timeout: TimeInterval) async throws -> Int
}

public enum WebhookError: Error, Equatable {
    case httpStatus(Int)
    case network(String)
}

public struct WebhookSender: Sendable {
    public static let timeout: TimeInterval = 30

    private let transport: HTTPTransport
    /// Wait before each new attempt: two delays = three attempts in total.
    public let retryDelays: [TimeInterval]

    public init(transport: HTTPTransport, retryDelays: [TimeInterval] = [5, 30]) {
        self.transport = transport
        self.retryDelays = retryDelays
    }

    public func send(_ payload: WebhookPayload, to url: URL) async throws {
        let body = try payload.encoded()
        var lastError = WebhookError.network("aucun essai")
        for attempt in 0...retryDelays.count {
            if attempt > 0 {
                try await Task.sleep(nanoseconds: UInt64(retryDelays[attempt - 1] * 1_000_000_000))
            }
            do {
                let status = try await transport.post(body, to: url, timeout: Self.timeout)
                if (200..<300).contains(status) { return }
                lastError = .httpStatus(status)
            } catch {
                lastError = .network(error.localizedDescription)
            }
        }
        throw lastError
    }
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func post(_ body: Data, to url: URL, timeout: TimeInterval) async throws -> Int {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (_, response) = try await URLSession.shared.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? 0
    }
}
