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
    /// At the start of a call: checks the model is there and gets it ready to answer fast.
    func prepare() async
}

extension SuggestionProvider {
    func prepare() async {}
}

enum SuggestionProviders {
    static func make(_ choice: SuggestionModelChoice = .apple) -> SuggestionProvider {
        switch choice {
        case let .ollama(model):
            return OllamaSuggestionProvider(model: model)
        case .apple:
            #if canImport(FoundationModels)
            if #available(macOS 26.0, *) { return AppleSuggestionProvider() }
            #endif
            return UnavailableSuggestionProvider()
        }
    }
}

/// Ollama running on this Mac: the text goes to 127.0.0.1 and nowhere else.
enum Ollama {
    static let base = URL(string: "http://127.0.0.1:11434")!

    private struct Tags: Decodable {
        struct Model: Decodable {
            let name: String
            let capabilities: [String]?
        }
        let models: [Model]
    }

    /// Names of the installed models that can write text; nil when Ollama does not answer.
    static func models() async -> [String]? {
        var request = URLRequest(url: base.appendingPathComponent("api/tags"))
        request.timeoutInterval = 2
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return nil }
        return tags.models
            .filter { $0.capabilities?.contains("completion") ?? true }
            .map(\.name)
            .sorted()
    }

    static func availability(of model: String) async -> SuggestionAvailability {
        guard let models = await models() else { return .ollamaNotRunning }
        return models.contains(model) ? .available : .ollamaModelMissing
    }
}

enum OllamaError: Error {
    case http(Int)
}

final class OllamaSuggestionProvider: SuggestionProvider, @unchecked Sendable {
    private let model: String
    private let lock = NSLock()
    private var known = SuggestionAvailability.available

    init(model: String) {
        self.model = model
    }

    /// What the last check found; `prepare()` runs that check.
    var availability: SuggestionAvailability {
        lock.lock(); defer { lock.unlock() }
        return known
    }

    func supports(language: String) -> Bool { true }

    func prepare() async {
        let found = await Ollama.availability(of: model)
        lock.withLock { known = found }
        guard found == .available else { return }
        // Loads the model in memory now, so that the first reply does not wait for it.
        var request = chatRequest(messages: [], stream: false)
        request.timeoutInterval = 120
        _ = try? await URLSession.shared.data(for: request)
    }

    func suggest(instructions: String, request: String) -> AsyncThrowingStream<String, Error> {
        let urlRequest = chatRequest(messages: [
            ["role": "system", "content": instructions],
            ["role": "user", "content": request],
        ], stream: true)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
                    if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw OllamaError.http(status) }
                    var text = ""
                    // One JSON object per line, each carrying the next piece of the answer.
                    for try await line in bytes.lines {
                        guard let data = line.data(using: .utf8),
                              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        if let piece = (object["message"] as? [String: Any])?["content"] as? String, !piece.isEmpty {
                            text += piece
                            continuation.yield(text)
                        }
                        if object["done"] as? Bool == true { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func chatRequest(messages: [[String: String]], stream: Bool) -> URLRequest {
        var request = URLRequest(url: Ollama.base.appendingPathComponent("api/chat"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 30
        let body: [String: Any] = [
            "model": model,
            "messages": messages,
            "stream": stream,
            // Kept in memory for the length of a call's silences.
            "keep_alive": "15m",
            // Three short lines: no need to let it write more, nor to think out loud first.
            "think": false,
            "options": ["num_predict": 120, "temperature": 0.4],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return request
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
