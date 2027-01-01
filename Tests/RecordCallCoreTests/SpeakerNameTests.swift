import Foundation
import Testing
@testable import RecordCallCore

private func threeLines() -> Meeting {
    var meeting = Meeting(app: nil, startedAt: Date(timeIntervalSince1970: 0))
    meeting.segments = [
        Segment(start: 0, end: 2, speaker: .others, text: "Bonjour.", voice: 1),
        Segment(start: 3, end: 5, speaker: .others, text: "Salut.", voice: 2),
        Segment(start: 6, end: 8, speaker: .me, text: "Bonjour à tous."),
    ]
    return meeting
}

@Test func aRenamedVoiceShowsItsRealName() {
    var meeting = threeLines()
    meeting.renameVoice(1, to: "Marie")
    L10n.$language.withValue("fr") {
        #expect(meeting.segments.map { meeting.speakerName(for: $0) } == ["Marie", "Personne 2", "Moi"])
    }
}

@Test func theNameIsTrimmedAndAnEmptyOneRestoresTheDefault() {
    var meeting = threeLines()
    meeting.renameVoice(2, to: "  Paul Martin \n")
    #expect(meeting.speakerName(for: meeting.segments[1]) == "Paul Martin")
    meeting.renameVoice(2, to: "   ")
    L10n.$language.withValue("fr") {
        #expect(meeting.speakerName(for: meeting.segments[1]) == "Personne 2")
    }
    #expect(meeting.speakerNames == nil)
}

@Test func theOnlyOtherVoiceCanBeNamedToo() {
    var meeting = Meeting(app: nil, startedAt: Date(timeIntervalSince1970: 0))
    meeting.segments = [Segment(start: 0, end: 2, speaker: .others, text: "Bonjour."), Segment(start: 3, end: 4, speaker: .me, text: "Salut.")]
    meeting.renameVoice(nil, to: "Paul")
    L10n.$language.withValue("fr") {
        #expect(meeting.segments.map { meeting.speakerName(for: $0) } == ["Paul", "Moi"])
    }
}

@Test func markdownUsesTheRealNames() {
    var meeting = threeLines()
    meeting.renameVoice(1, to: "Marie")
    L10n.$language.withValue("fr") {
        let markdown = MarkdownRenderer.render(meeting)
        #expect(markdown.contains("[00:00:00] Marie : Bonjour."))
        #expect(markdown.contains("[00:00:03] Personne 2 : Salut."))
    }
}

@Test func namesSurviveSavingAndMeetingsWithoutNamesStillLoad() throws {
    var named = threeLines()
    named.renameVoice(1, to: "Marie")
    let data = try JSONEncoder().encode(named)
    #expect(try JSONDecoder().decode(Meeting.self, from: data) == named)

    var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(threeLines())) as! [String: Any]
    #expect(object["speakerNames"] == nil)
    object.removeValue(forKey: "speakerNames")
    let old = try JSONDecoder().decode(Meeting.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(old.speakerNames == nil)
}

@Test func webhookCarriesTheNames() throws {
    var meeting = threeLines()
    meeting.renameVoice(1, to: "Marie")
    let body = try JSONSerialization.jsonObject(with: WebhookPayload(meeting: meeting, markdown: "").encoded()) as! [String: Any]
    #expect(body["speaker_names"] as? [String: String] == ["1": "Marie"])
    let plain = try JSONSerialization.jsonObject(with: WebhookPayload(meeting: threeLines(), markdown: "").encoded()) as! [String: Any]
    #expect(plain["speaker_names"] as? [String: String] == [:])
}
