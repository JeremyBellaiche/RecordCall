import Foundation
import Testing
@testable import RecordCallCore

@Test func greetingFollowsTheHour() {
    for hour in [5, 8, 11] { #expect(Greeting.key(hour: hour) == "home.greeting.morning") }
    for hour in [12, 15, 17] { #expect(Greeting.key(hour: hour) == "home.greeting.afternoon") }
    for hour in [18, 23, 0, 4] { #expect(Greeting.key(hour: hour) == "home.greeting.evening") }
}

@Test func greetingIsTranslated() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let morning = Date(timeIntervalSince1970: 9 * 3600)
    L10n.$language.withValue("fr") {
        #expect(Greeting.text(at: morning, calendar: calendar) == "Bonjour.")
    }
    L10n.$language.withValue("en") {
        #expect(Greeting.text(at: morning, calendar: calendar) == "Good morning.")
    }
}
