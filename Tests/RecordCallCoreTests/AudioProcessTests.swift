import Testing
@testable import RecordCallCore

@Test func shortNameForTeams() {
    #expect(AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams").shortName == "Teams")
}

@Test func shortNameForZoom() {
    #expect(AudioProcess(bundleID: "us.zoom.xos", name: "zoom.us").shortName == "Zoom")
}

@Test func shortNameForSlack() {
    #expect(AudioProcess(bundleID: "com.tinyspeck.slackmacgap", name: "Slack").shortName == "Slack")
}

@Test func shortNameFallsBackToAppName() {
    #expect(AudioProcess(bundleID: "com.google.Chrome", name: "Google Chrome").shortName == "Google Chrome")
}
