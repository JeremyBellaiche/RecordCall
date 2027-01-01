import Foundation
import Testing
@testable import RecordCallCore

private func line(_ speaker: LiveSpeaker, _ text: String, at start: Double = 0) -> LiveLine {
    LiveLine(speaker: speaker, start: start, end: start + 1, text: text)
}

@Test func micUtteranceMostlyOverOthersIsEcho() {
    #expect(EchoRule.isEcho(micStart: 10, micEnd: 20, others: [4...16]))
    #expect(!EchoRule.isEcho(micStart: 10, micEnd: 20, others: [4...14]))
    #expect(!EchoRule.isEcho(micStart: 10, micEnd: 20, others: []))
    #expect(EchoRule.isEcho(micStart: 10, micEnd: 20, others: [9...13, 15...18]))
    #expect(!EchoRule.isEcho(micStart: 10, micEnd: 10, others: [0...30]))
}

@Test func suggestsAfterSubstantialLineFromOthers() {
    #expect(SuggestionTrigger.shouldSuggest(after: line(.others, "votre prix est trop élevé"), meSpeaking: false))
    #expect(!SuggestionTrigger.shouldSuggest(after: line(.others, "oui d'accord merci"), meSpeaking: false))
    #expect(!SuggestionTrigger.shouldSuggest(after: line(.me, "on inclut la maintenance dedans"), meSpeaking: false))
    #expect(!SuggestionTrigger.shouldSuggest(after: line(.others, "votre prix est trop élevé"), meSpeaking: true))
}

@Test func transcriptIsChronologicalWithSpeakerLabels() {
    let text = SuggestionPrompt.transcript([line(.others, "bonjour à tous"), line(.me, "bonjour")])
    #expect(text == "Others: bonjour à tous\nMe: bonjour")
}

@Test func transcriptKeepsMostRecentLinesWithinBudget() {
    let lines = [line(.others, "un"), line(.me, "deux"), line(.others, "trois")]
    // "Others: trois" (13) + "Me: deux" (8) + separators fit in 24; the oldest line does not.
    #expect(SuggestionPrompt.transcript(lines, budget: 24) == "Me: deux\nOthers: trois")
    // The latest line stays even when it alone exceeds the budget.
    #expect(SuggestionPrompt.transcript(lines, budget: 5) == "Others: trois")
    #expect(SuggestionPrompt.transcript([]) == "")
}

@Test func requestWrapsTheTranscript() {
    let request = SuggestionPrompt.request([line(.others, "bonjour à tous")])
    #expect(request.contains("Others: bonjour à tous"))
    #expect(request.hasSuffix("Write the replies Me could say now."))
}

@Test func parserStripsDecorationAndKeepsThreeReplies() {
    #expect(SuggestionParser.replies(from: "- a\n2. b\n\n• « c »\nd") == ["a", "b", "c"])
    #expect(SuggestionParser.replies(from: "") == [])
    #expect(SuggestionParser.replies(from: "  \n\n") == [])
    #expect(SuggestionParser.replies(from: "Me: \"Sur trois ans, que comparez-vous ?\"  ") == ["Sur trois ans, que comparez-vous ?"])
    #expect(SuggestionParser.replies(from: "1) Vous disiez l'inverse.\r\n2) Pourquoi ?") == ["Vous disiez l'inverse.", "Pourquoi ?"])
    // A reply that starts with a number is not numbering.
    #expect(SuggestionParser.replies(from: "3 ans, c'est long.") == ["3 ans, c'est long."])
}

@Test func languageLocksOnceHeardTwice() {
    var lock = LanguageLock()
    lock.record("fr")
    #expect(lock.locked == nil)
    lock.record("en")
    lock.record("")
    #expect(lock.locked == nil)
    lock.record("fr")
    #expect(lock.locked == "fr")
    lock.record("en")
    lock.record("en")
    #expect(lock.locked == "fr")
}

@Test func backlogDropsOldest() {
    #expect(LiveBacklog.trimmed([1, 2, 3, 4, 5]) == [3, 4, 5])
    #expect(LiveBacklog.trimmed([1, 2]) == [1, 2])
}

@Test func failureStreakNeedsThreeInARow() {
    var streak = FailureStreak()
    streak.record(success: false)
    streak.record(success: false)
    #expect(!streak.isFailing)
    streak.record(success: false)
    #expect(streak.isFailing)
    streak.record(success: true)
    #expect(!streak.isFailing)
}

@Test func availabilityExplainsItselfExceptWhenAvailable() {
    #expect(SuggestionAvailability.available.message == nil)
    for state in [SuggestionAvailability.needsNewerSystem, .deviceNotEligible, .intelligenceDisabled, .modelNotReady, .unknown, .ollamaNotRunning, .ollamaModelMissing] {
        #expect(state.message?.isEmpty == false)
        #expect(state.message?.hasPrefix("live.") == false)
    }
}

@Test func modelChoiceRoundTripsAndFallsBackToApple() {
    #expect(SuggestionModelChoice(rawValue: "apple") == .apple)
    #expect(SuggestionModelChoice(rawValue: "") == .apple)
    #expect(SuggestionModelChoice(rawValue: "ollama:") == .apple)
    #expect(SuggestionModelChoice(rawValue: "something else") == .apple)
    #expect(SuggestionModelChoice(rawValue: "ollama:qwen3:8b") == .ollama("qwen3:8b"))
    #expect(SuggestionModelChoice.ollama("qwen3:8b").rawValue == "ollama:qwen3:8b")
    #expect(SuggestionModelChoice.apple.rawValue == "apple")
}

@Test func modelChoiceIsAppleByDefaultAndPersists() {
    let name = "recordcall-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    #expect(AppSettings(defaults: defaults).suggestionModel == .apple)
    AppSettings(defaults: defaults).suggestionModel = .ollama("llama3.2:3b")
    #expect(AppSettings(defaults: defaults).suggestionModel == .ollama("llama3.2:3b"))
}

@Test func liveSuggestionsAreOffByDefaultAndPersist() {
    let name = "recordcall-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    #expect(AppSettings(defaults: defaults).liveSuggestionsEnabled == false)
    AppSettings(defaults: defaults).liveSuggestionsEnabled = true
    #expect(AppSettings(defaults: defaults).liveSuggestionsEnabled)
}
