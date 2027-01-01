import Foundation
import Testing
@testable import RecordCallCore

/// The `%@`, `%d`, `%1$@`… of a text, sorted: they must be the same in every language.
private func placeholders(_ text: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: #"%(\d+\$)?0?\d*(@|d)"#)
    let range = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: range).map { String(text[Range($0.range, in: text)!]) }.sorted()
}

@Test func expectedLanguagesAreAvailable() {
    let expected: Set = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pt-br", "zh-hans"]
    #expect(Set(L10n.availableLanguages.map { $0.lowercased() }) == expected)
}

@Test func everyLanguageTranslatesEveryKey() {
    let reference = L10n.table(for: "en")
    #expect(reference.count > 100)
    for language in L10n.availableLanguages {
        let table = L10n.table(for: language)
        #expect(Set(table.keys) == Set(reference.keys), "clés différentes en \(language)")
        for (key, text) in table {
            #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(key) vide en \(language)")
            #expect(placeholders(text) == placeholders(reference[key] ?? ""), "variables différentes pour \(key) en \(language)")
        }
    }
}

@Test func namesWrittenToDiskAreValidFileNames() {
    for key in ["folder.meetings", "meeting.title"] {
        for (language, name) in L10n.allTranslations(of: key) {
            #expect(!name.contains("/") && !name.contains(":") && !name.hasPrefix("."), "\(key) en \(language)")
        }
    }
}

@Test func languageCanBeForcedForATask() {
    let teams = Meeting(app: AudioProcess(bundleID: "com.microsoft.teams2", name: "Microsoft Teams"), startedAt: Date())
    L10n.$language.withValue("en") {
        #expect(Meeting(app: nil, startedAt: Date()).title == "Meeting")
        #expect(teams.title == "Teams meeting")
        #expect(Speaker.me.displayName == "Me")
        #expect(PlaybackSpeed.label(1.5) == "1.5×")
        #expect(L10n.languageCode == "en")
    }
    L10n.$language.withValue("fr") {
        #expect(teams.title == "Réunion Teams")
        #expect(PlaybackSpeed.label(1.5) == "1,5×")
    }
}

@Test func unknownKeyFallsBackToItself() {
    #expect(tr("no.such.key") == "no.such.key")
}

@Test func defaultFolderTakesTheNameOfTheLanguage() throws {
    let documents = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-l10n-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: documents) }
    L10n.$language.withValue("en") {
        #expect(AppSettings.defaultMeetingsFolder(in: documents).lastPathComponent == "Meetings")
    }
    L10n.$language.withValue("fr") {
        #expect(AppSettings.defaultMeetingsFolder(in: documents).lastPathComponent == "Réunions")
    }
}

@Test func defaultFolderKeepsMeetingsRecordedInAnotherLanguage() throws {
    let documents = FileManager.default.temporaryDirectory.appendingPathComponent("recordcall-l10n-\(UUID().uuidString)")
    let old = documents.appendingPathComponent("Réunions/2026-12-29 14h30 Teams")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data("{}".utf8).write(to: old.appendingPathComponent(MeetingStore.meetingFileName))
    defer { try? FileManager.default.removeItem(at: documents) }
    L10n.$language.withValue("en") {
        #expect(AppSettings.defaultMeetingsFolder(in: documents).lastPathComponent == "Réunions")
    }
}

/// The prompt to paste into an assistant names our server and its three tools as they are
/// spelled in the protocol, whatever the language.
@Test func assistantPromptNamesTheToolsInEveryLanguage() {
    let prompts = L10n.allTranslations(of: "settings.assistants.prompt.text")
    #expect(prompts.count == L10n.availableLanguages.count)
    for (language, prompt) in prompts {
        for name in ["RecordCall", "recordcall", "list_meetings", "search_meetings", "get_meeting"] {
            #expect(prompt.contains(name), "\(name) absent en \(language)")
        }
    }
}
