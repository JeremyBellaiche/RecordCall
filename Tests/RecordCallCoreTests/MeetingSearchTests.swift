import Foundation
import Testing
@testable import RecordCallCore

private let teams = AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams")

private func meeting(app: AudioProcess? = nil, _ texts: [String]) -> Meeting {
    var meeting = Meeting(app: app, startedAt: Date(timeIntervalSince1970: 1_800_000_000))
    meeting.status = .transcribed
    meeting.segments = texts.enumerated().map { index, text in
        Segment(start: Double(index * 10), end: Double(index * 10 + 5), speaker: index % 2 == 0 ? .me : .others, text: text)
    }
    return meeting
}

@Test func termsAreSplitOnWhitespace() {
    #expect(MeetingSearch.terms("  budget\tmartin \n") == ["budget", "martin"])
}

@Test func everyTermMustAppearSomewhere() {
    let both = meeting(["Le Budget est validé.", "Merci Martin."])
    let one = meeting(["Parlons du budget."])
    let hits = MeetingSearch.search([one, both], query: "budget martin", limit: 10)
    #expect(hits.map(\.meeting.id) == [both.id])
}

@Test func matchingIgnoresCaseAndAccents() {
    let found = meeting(["La Décision est prise."])
    #expect(MeetingSearch.search([found], query: "decision", limit: 10).count == 1)
}

@Test func termCanMatchAppNameOrTitle() {
    let found = meeting(app: teams, ["Bonjour."])
    let hits = MeetingSearch.search([found, meeting(["Bonjour."])], query: "teams", limit: 10)
    #expect(hits.map(\.meeting.id) == [found.id])
    #expect(hits[0].excerpts.isEmpty)
}

@Test func excerptsAreSegmentsWithAnyTerm() {
    let texts = (1...7).map { "budget point \($0)" } + ["autre sujet", "avec Martin"]
    let found = meeting(texts)
    let hits = MeetingSearch.search([found], query: "budget martin", limit: 10)
    #expect(hits[0].excerpts == Array(found.segments.prefix(5)))
    let wider = MeetingSearch.search([found], query: "budget martin", limit: 10, excerptLimit: 20)
    #expect(wider[0].excerpts.count == 8)
}

@Test func limitCapsTheNumberOfMeetings() {
    let all = [meeting(["budget a"]), meeting(["budget b"]), meeting(["budget c"])]
    let hits = MeetingSearch.search(all, query: "budget", limit: 2)
    #expect(hits.map(\.meeting.id) == [all[0].id, all[1].id])
}

@Test func blankQueryFindsNothing() {
    #expect(MeetingSearch.search([meeting(["budget"])], query: "   ", limit: 10).isEmpty)
}
