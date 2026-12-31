import Foundation
import Testing
@testable import RecordCallCore

private func meeting(app: String? = "Dia", _ texts: [String] = []) -> Meeting {
    var m = Meeting(app: app.map { AudioProcess(bundleID: "x.\($0)", name: $0) }, startedAt: Date(timeIntervalSince1970: 0))
    m.segments = texts.enumerated().map { Segment(start: Double($0.offset), end: Double($0.offset) + 1, speaker: .me, text: $0.element) }
    return m
}

private var paris: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Paris")!
    return c
}

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    paris.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
}

@Test func emptyQueryMatchesEverything() {
    #expect(MeetingLibrary.matches(meeting(), query: "  "))
}

@Test func queryMatchesTranscriptTextIgnoringCaseAndAccents() {
    let m = meeting(["Bonjour à tous", "on parle du Budget prévisionnel"])
    #expect(MeetingLibrary.matches(m, query: "budget previsionnel"))
    #expect(MeetingLibrary.matches(m, query: "facture") == false)
}

@Test func queryMatchesTitleAndAppName() {
    #expect(MeetingLibrary.matches(meeting(app: "Microsoft Teams"), query: "teams"))
    #expect(MeetingLibrary.matches(meeting(app: nil), query: "reunion"))
}

@Test func dayTitleNamesTodayAndYesterday() {
    let now = date(2026, 12, 31, 14)
    #expect(MeetingLibrary.dayTitle(for: date(2026, 12, 31, 1), now: now, calendar: paris) == "Aujourd'hui")
    #expect(MeetingLibrary.dayTitle(for: date(2026, 12, 30, 23), now: now, calendar: paris) == "Hier")
}

@Test func dayTitleSpellsOlderDates() {
    let now = date(2026, 12, 31, 14)
    #expect(MeetingLibrary.dayTitle(for: date(2026, 12, 24), now: now, calendar: paris) == "Jeudi 24 décembre")
    #expect(MeetingLibrary.dayTitle(for: date(2025, 3, 2), now: now, calendar: paris) == "Dimanche 2 mars 2025")
}

@Test func clockShowsHoursOnlyWhenNeeded() {
    #expect(MeetingLibrary.clock(8.9) == "00:08")
    #expect(MeetingLibrary.clock(754) == "12:34")
    #expect(MeetingLibrary.clock(3725) == "1:02:05")
}

@Test func playbackSpeedCyclesLikeAVoiceMessage() {
    #expect(PlaybackSpeed.next(after: 1) == 1.5)
    #expect(PlaybackSpeed.next(after: 1.5) == 2)
    #expect(PlaybackSpeed.next(after: 2) == 1)
    #expect(PlaybackSpeed.next(after: 0.3) == 1)
}

@Test func playbackSpeedLabelUsesFrenchDecimalComma() {
    #expect(PlaybackSpeed.label(1) == "1×")
    #expect(PlaybackSpeed.label(1.5) == "1,5×")
    #expect(PlaybackSpeed.label(2) == "2×")
}
