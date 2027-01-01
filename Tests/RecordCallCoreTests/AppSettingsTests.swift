import Foundation
import Testing
@testable import RecordCallCore

private func freshDefaults() -> UserDefaults {
    let name = "recordcall-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Test func settingsDefaultsMatchSpec() {
    let settings = AppSettings(defaults: freshDefaults())
    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    #expect(settings.meetingsFolder.path == documents.appendingPathComponent("Réunions").path)
    #expect(settings.modelID == "large-v3-turbo")
    #expect(settings.language == .auto)
    #expect(settings.webhookURL == "")
    #expect(settings.ignoredApps.isEmpty)
}

@Test func settingsPersistAcrossInstances() {
    let defaults = freshDefaults()
    let first = AppSettings(defaults: defaults)
    first.meetingsFolder = URL(fileURLWithPath: "/tmp/mes réunions")
    first.modelID = "small"
    first.language = .fr
    first.webhookURL = "https://exemple.fr/hook"
    first.ignoredApps = [AudioProcess(bundleID: "com.apple.QuickTimePlayerX", name: "QuickTime Player")]

    let second = AppSettings(defaults: defaults)
    #expect(second.meetingsFolder.path == "/tmp/mes réunions")
    #expect(second.modelID == "small")
    #expect(second.language == .fr)
    #expect(second.webhookURL == "https://exemple.fr/hook")
    #expect(second.ignoredApps == [AudioProcess(bundleID: "com.apple.QuickTimePlayerX", name: "QuickTime Player")])
}

@Test func unknownModelIDFallsBackToDefault() {
    let defaults = freshDefaults()
    defaults.set("modele-disparu", forKey: "modelID")
    #expect(AppSettings(defaults: defaults).modelID == "large-v3-turbo")
}

@Test func excludedBundleIDsCombineBuiltInAndIgnoredApps() {
    let settings = AppSettings(defaults: freshDefaults())
    settings.ignoredApps = [AudioProcess(bundleID: "com.example.dictaphone", name: "Dictaphone")]
    #expect(settings.excludedBundleIDs.contains("dev.recordcall.app"))
    // Observed on macOS 27: corespeechd ("Hey Siri") holds the microphone permanently.
    #expect(settings.excludedBundleIDs.contains("com.apple.CoreSpeech"))
    #expect(settings.excludedBundleIDs.contains("com.example.dictaphone"))
}

@Test func catalogOffersThreeModelsWithTurboAsDefault() {
    #expect(ModelCatalog.all.map(\.id) == ["small", "large-v3-turbo", "large-v3"])
    #expect(ModelCatalog.model(id: ModelCatalog.defaultID)?.id == "large-v3-turbo")
    #expect(ModelCatalog.model(id: "inconnu") == nil)
}

@Test func usableModelFallsBackToOneOnDisk() {
    // On disk: kept.
    #expect(ModelCatalog.usableID(selected: "small", downloaded: ["small", "large-v3"]) == "small")
    // Nothing on disk: kept, it is downloaded on first use.
    #expect(ModelCatalog.usableID(selected: "large-v3", downloaded: []) == "large-v3")
    // Not on disk: the recommended one first, then the most accurate.
    #expect(ModelCatalog.usableID(selected: "large-v3", downloaded: ["small", "large-v3-turbo"]) == "large-v3-turbo")
    #expect(ModelCatalog.usableID(selected: "large-v3-turbo", downloaded: ["small", "large-v3"]) == "large-v3")
    #expect(ModelCatalog.usableID(selected: "large-v3-turbo", downloaded: ["small"]) == "small")
}
