import Foundation
import Testing
@testable import RecordCallCore

@Test func everyWhisperLanguageCanBeChosenOnce() {
    let codes = TranscriptionLanguage.whisperCodes
    #expect(codes.count == 99)
    #expect(Set(codes).count == codes.count)
    #expect(TranscriptionLanguage.all.count == codes.count)
    #expect(!TranscriptionLanguage.all.contains(.auto))
}

@Test func unknownLanguageCodeIsRejected() {
    #expect(TranscriptionLanguage(rawValue: "xx") == nil)
    #expect(TranscriptionLanguage(rawValue: "") == nil)
    #expect(TranscriptionLanguage(rawValue: "auto") == .auto)
    #expect(TranscriptionLanguage(rawValue: "ja")?.rawValue == "ja")
}

@Test func languagesAreNamedInTheDisplayedLanguage() {
    L10n.$language.withValue("fr") {
        #expect(TranscriptionLanguage.auto.displayName == "Automatique")
        #expect(TranscriptionLanguage.fr.displayName == "Français")
        #expect(TranscriptionLanguage(rawValue: "ja")?.displayName == "Japonais")
        #expect(TranscriptionLanguage.all.first?.displayName == "Afrikaans")
    }
    L10n.$language.withValue("en") {
        #expect(TranscriptionLanguage(rawValue: "de")?.displayName == "German")
        #expect(TranscriptionLanguage(rawValue: "jw")?.displayName == "Javanese")
    }
}

@Test func everyLanguageHasAReadableName() {
    for language in ["fr", "en", "ja"] {
        L10n.$language.withValue(language) {
            for item in TranscriptionLanguage.all {
                #expect(item.displayName != item.rawValue.uppercased(), "pas de nom pour \(item.rawValue) en \(language)")
            }
        }
    }
}

@Test func anyChosenLanguageIsWrittenToTheMeeting() {
    let japanese = TranscriptionLanguage(rawValue: "ja")!
    #expect(TranscriptMerger.language(setting: japanese, micDetected: "en", systemDetected: "fr") == "ja")
}

@Test func savedLanguageSurvivesAndUnknownOneFallsBackToAutomatic() {
    let suite = "recordcall-language-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings(defaults: defaults)
    settings.language = TranscriptionLanguage(rawValue: "pt")!
    #expect(AppSettings(defaults: defaults).language.rawValue == "pt")
    defaults.set("klingon", forKey: "language")
    #expect(settings.language == .auto)
}
