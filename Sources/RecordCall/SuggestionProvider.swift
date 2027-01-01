import Foundation
import RecordCallCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The language model behind the suggested replies. One implementation for now
/// (the model built into macOS); another one can take its place without touching the rest.
protocol SuggestionProvider: Sendable {
    var availability: SuggestionAvailability { get }
    /// `language` is a code such as "fr"; empty when unknown.
    func supports(language: String) -> Bool
    /// Yields the whole answer so far, each time it grows.
    func suggest(instructions: String, request: String) -> AsyncThrowingStream<String, Error>
}

enum SuggestionProviders {
    static func make() -> SuggestionProvider {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return AppleSuggestionProvider() }
        #endif
        return UnavailableSuggestionProvider()
    }
}

/// On a macOS without an on-device model.
struct UnavailableSuggestionProvider: SuggestionProvider {
    var availability: SuggestionAvailability { .needsNewerSystem }

    func supports(language: String) -> Bool { false }

    func suggest(instructions: String, request: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.finish() }
    }
}

#if canImport(FoundationModels)
/// Apple Intelligence's on-device model: nothing to download, nothing leaves the Mac.
@available(macOS 26.0, *)
struct AppleSuggestionProvider: SuggestionProvider {
    var availability: SuggestionAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.deviceNotEligible): .deviceNotEligible
        case .unavailable(.appleIntelligenceNotEnabled): .intelligenceDisabled
        case .unavailable(.modelNotReady): .modelNotReady
        @unknown default: .unknown
        }
    }

    func supports(language: String) -> Bool {
        guard !language.isEmpty else { return true }
        return SystemLanguageModel.default.supportsLocale(Locale(identifier: language))
    }

    func suggest(instructions: String, request: String) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    // A fresh session each time: no context piling up in a small window.
                    let session = LanguageModelSession(instructions: instructions)
                    for try await partial in session.streamResponse(to: request) {
                        continuation.yield(partial.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
#endif
