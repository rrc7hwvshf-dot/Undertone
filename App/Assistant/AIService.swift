import Foundation
import FoundationModels
import SwiftUI
import UndertoneCore

/// Apple's on-device model. Free, private, offline, and already on the phone when Apple Intelligence is on.
struct AppleModel: TextModel {
    let name = "Apple Intelligence"

    static var status: AIService.Status {
        switch SystemLanguageModel.default.availability {
        case .available: return .ready
        case .unavailable(.deviceNotEligible): return .off("This iPhone can’t run Apple’s on-device model.")
        case .unavailable(.appleIntelligenceNotEnabled): return .off("Turn on Apple Intelligence in the Settings app to use the AI tools. It’s free and works offline.")
        case .unavailable(.modelNotReady): return .off("Apple’s model is still downloading. Keep the iPhone on Wi-Fi and power, then try again.")
        case .unavailable: return .off("Apple’s on-device model isn’t available right now.")
        }
    }

    var contextTokens: Int {
        get async {
            if #available(iOS 26.4, *) { return SystemLanguageModel.default.contextSize }
            return 4096
        }
    }

    func generate(instructions: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String {
        // Fiction contains fights, grief and danger. This setting lets the model edit such text rather than refuse it.
        let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
        guard model.isAvailable else {
            if case .off(let why) = Self.status { throw ModelError.unavailable(why) }
            throw ModelError.unavailable("Apple’s on-device model isn’t available right now.")
        }
        // A new session each time, so one passage never leaks into the next.
        let session = LanguageModelSession(model: model, instructions: instructions)
        do {
            return try await session.respond(to: prompt, options: GenerationOptions(temperature: temperature, maximumResponseTokens: maxTokens)).content
        } catch let e as LanguageModelSession.GenerationError {
            switch e {
            case .exceededContextWindowSize: throw ModelError.tooLong
            case .guardrailViolation, .refusal: throw ModelError.refused
            case .assetsUnavailable: throw ModelError.unavailable("Apple’s model isn’t ready yet. Try again in a few minutes.")
            case .unsupportedLanguageOrLocale: throw ModelError.failed("Apple’s model doesn’t support this language.")
            case .rateLimited: throw ModelError.failed("iOS paused the model for a moment. Try again.")
            default: throw ModelError.failed(e.localizedDescription)
            }
        }
    }
}

/// Chooses the model, runs one job at a time and reports progress.
@Observable @MainActor
final class AIService {
    enum Status: Equatable {
        case ready, off(String)
        var isReady: Bool { self == .ready }
    }
    enum Phase: Equatable { case idle, working(done: Int, total: Int) }

    private(set) var phase: Phase = .idle
    var preferLocal = false
    let local = LocalModelStore()
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var interrupted: (() -> Void)?

    var status: Status {
        if preferLocal, local.isReady { return .ready }
        let apple = AppleModel.status
        return apple.isReady || !local.isReady ? apple : .ready
    }
    var modelName: String { usesLocal ? local.activeName : "Apple Intelligence" }
    private var usesLocal: Bool { local.isReady && (preferLocal || !AppleModel.status.isReady) }

    func model() -> (any TextModel)? {
        if usesLocal, let m = local.model() { return m }
        return AppleModel.status.isReady ? AppleModel() : nil
    }

    /// Starts a job. `finish` is always called once, on the main actor, unless the job was cancelled.
    func run<T: Sendable>(_ body: @escaping @Sendable (any TextModel, @escaping @Sendable (Int, Int) -> Void) async throws -> T,
                          finish: @escaping @MainActor (Result<T, Error>) -> Void) {
        cancel()
        guard let model = model() else {
            if case .off(let why) = status { finish(.failure(ModelError.unavailable(why))) }
            return
        }
        phase = .working(done: 0, total: 1)
        interrupted = { finish(.failure(ModelError.failed("Stopped because Undertone left the screen. Nothing was changed."))) }
        job = Task { [weak self] in
            let result: Result<T, Error>
            do {
                result = .success(try await body(model) { done, total in
                    Task { @MainActor in
                        if let self, case .working = self.phase { self.phase = .working(done: done, total: max(1, total)) }
                    }
                })
            } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            self?.phase = .idle
            self?.job = nil
            self?.interrupted = nil
            finish(result)
        }
    }

    func cancel() {
        job?.cancel()
        job = nil
        interrupted = nil
        phase = .idle
    }

    /// iOS stops apps that use the graphics chip in the background, so a local model must let go.
    func pauseForBackground() {
        guard usesLocal else { return }
        let tell = interrupted
        cancel()
        tell?()
        local.unload()
    }
}
