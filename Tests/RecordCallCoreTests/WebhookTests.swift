import Foundation
import Testing
@testable import RecordCallCore

private let paris = TimeZone(identifier: "Europe/Paris")!

private func sampleMeeting(segments: [Segment]) -> Meeting {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = paris
    let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 14, minute: 30))!
    var meeting = Meeting(
        id: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!,
        app: AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams"),
        startedAt: start
    )
    meeting.durationSeconds = 2520
    meeting.language = "fr"
    meeting.segments = segments
    meeting.status = .transcribed
    return meeting
}

private func json(_ payload: WebhookPayload) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: payload.encoded(timeZone: paris)) as! [String: Any]
}

/// Fake transport: replays a list of responses and counts the calls.
private final class ScriptedTransport: HTTPTransport, @unchecked Sendable {
    enum Step { case status(Int), failure }
    private let lock = NSLock()
    private var steps: [Step]
    private(set) var calls = 0
    private(set) var lastTimeout: TimeInterval = 0
    private(set) var lastBody = Data()

    init(_ steps: [Step]) { self.steps = steps }

    func post(_ body: Data, to url: URL, timeout: TimeInterval) async throws -> Int {
        let step: Step = lock.withLock {
            calls += 1
            lastTimeout = timeout
            lastBody = body
            return steps.isEmpty ? .status(500) : steps.removeFirst()
        }
        switch step {
        case let .status(code): return code
        case .failure: throw URLError(.notConnectedToInternet)
        }
    }
}

// MARK: - Payload

@Test func payloadHasExactlyTheSpecKeys() throws {
    let meeting = sampleMeeting(segments: [Segment(start: 4, end: 8.2, speaker: .me, text: "Bonjour à tous…")])
    let object = try json(WebhookPayload(meeting: meeting, markdown: "# Réunion Teams — …"))

    #expect(Set(object.keys) == ["schema_version", "id", "test", "title", "app", "started_at", "duration_seconds", "language", "segments", "speaker_names", "markdown"])
    #expect(object["schema_version"] as? Int == 1)
    #expect(object["id"] as? String == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
    #expect(object["test"] as? Bool == false)
    #expect(object["title"] as? String == "Réunion Teams")
    #expect(object["app"] as? String == "Microsoft Teams")
    #expect(object["started_at"] as? String == "2026-12-29T14:30:00+01:00")
    #expect(object["duration_seconds"] as? Int == 2520)
    #expect(object["language"] as? String == "fr")
    #expect(object["markdown"] as? String == "# Réunion Teams — …")

    let segment = try #require((object["segments"] as? [[String: Any]])?.first)
    #expect(Set(segment.keys) == ["start", "end", "speaker", "text"])
    #expect(segment["start"] as? Double == 4)
    #expect(segment["end"] as? Double == 8.2)
    #expect(segment["speaker"] as? String == "Moi")
    #expect(segment["text"] as? String == "Bonjour à tous…")
}

@Test func payloadIDIsStableAcrossSends() throws {
    let meeting = sampleMeeting(segments: [])
    let first = try json(WebhookPayload(meeting: meeting, markdown: "a"))
    let second = try json(WebhookPayload(meeting: meeting, markdown: "b"))
    #expect(first["id"] as? String == second["id"] as? String)
}

@Test func payloadForMeetingWithoutSpeechHasEmptySegments() throws {
    let object = try json(WebhookPayload(meeting: sampleMeeting(segments: []), markdown: ""))
    #expect((object["segments"] as? [Any])?.isEmpty == true)
}

@Test func payloadForManualRecordingHasNullAppAndLanguage() throws {
    var meeting = Meeting(app: nil, startedAt: Date(timeIntervalSince1970: 0))
    meeting.language = nil
    let object = try json(WebhookPayload(meeting: meeting, markdown: ""))
    #expect(object["app"] is NSNull)
    #expect(object["language"] is NSNull)
    #expect(object["title"] as? String == "Réunion")
}

@Test func samplePayloadIsFlaggedAsTest() throws {
    let object = try json(WebhookPayload.sample())
    #expect(object["test"] as? Bool == true)
    #expect((object["segments"] as? [Any])?.isEmpty == false)
}

// MARK: - URL validation

@Test func httpsURLsAreAccepted() {
    #expect(WebhookURL.validate("https://exemple.fr/hook")?.absoluteString == "https://exemple.fr/hook")
    #expect(WebhookURL.validate("  https://hooks.exemple.fr/a?b=c  ") != nil)
}

@Test func plainHTTPIsOnlyAcceptedForLocalhost() {
    #expect(WebhookURL.validate("http://localhost:3000/x") != nil)
    #expect(WebhookURL.validate("http://127.0.0.1:8089/") != nil)
    #expect(WebhookURL.validate("http://exemple.fr") == nil)
    #expect(WebhookURL.validate("http://localhost.exemple.fr/x") == nil)
}

@Test func invalidURLsAreRejected() {
    #expect(WebhookURL.validate("") == nil)
    #expect(WebhookURL.validate("   ") == nil)
    #expect(WebhookURL.validate("exemple") == nil)
    #expect(WebhookURL.validate("ftp://exemple.fr/x") == nil)
    #expect(WebhookURL.validate("https://") == nil)
    #expect(WebhookURL.validate("file:///etc/passwd") == nil)
}

// MARK: - Sending

private let hook = URL(string: "https://exemple.fr/hook")!

@Test func successfulSendPostsOnceWithThirtySecondTimeout() async throws {
    let transport = ScriptedTransport([.status(200)])
    let payload = WebhookPayload(meeting: sampleMeeting(segments: []), markdown: "")
    try await WebhookSender(transport: transport, retryDelays: [0, 0]).send(payload, to: hook)
    #expect(transport.calls == 1)
    #expect(transport.lastTimeout == 30)
    #expect(transport.lastBody == (try payload.encoded()))
}

@Test func sendRetriesUntilThirdAttemptSucceeds() async throws {
    let transport = ScriptedTransport([.status(500), .status(502), .status(200)])
    try await WebhookSender(transport: transport, retryDelays: [0, 0]).send(.sample(), to: hook)
    #expect(transport.calls == 3)
}

@Test func sendGivesUpAfterThreeAttempts() async {
    let transport = ScriptedTransport([.status(500), .status(500), .status(500), .status(200)])
    await #expect(throws: WebhookError.self) {
        try await WebhookSender(transport: transport, retryDelays: [0, 0]).send(.sample(), to: hook)
    }
    #expect(transport.calls == 3)
}

@Test func sendRetriesAfterNetworkError() async throws {
    let transport = ScriptedTransport([.failure, .status(204)])
    try await WebhookSender(transport: transport, retryDelays: [0, 0]).send(.sample(), to: hook)
    #expect(transport.calls == 2)
}

@Test func defaultSenderMakesThreeAttempts() {
    #expect(WebhookSender(transport: ScriptedTransport([])).retryDelays == [5, 30])
}
