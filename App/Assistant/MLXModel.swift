// Compiled only in the "UndertonePlus" project, which includes the MLX packages.
#if canImport(MLXLLM)
import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import Tokenizers
import UndertoneCore

/// Keeps one downloaded model in memory while it's being used.
actor MLXRuntime {
    static let shared = MLXRuntime()
    private var container: ModelContainer?
    private var loaded: URL?

    func load(_ directory: URL) async throws -> ModelContainer {
        if let container, loaded == directory { return container }
        unload()
        MLX.Memory.cacheLimit = 32 * 1024 * 1024
        let c = try await loadModelContainer(from: directory, using: TokenizerFiles())
        container = c
        loaded = directory
        return c
    }

    func unload() {
        container = nil
        loaded = nil
        MLX.Memory.clearCache()
    }
}

struct MLXModel: TextModel {
    let info: LocalModelInfo
    let directory: URL
    var name: String { info.name }
    var contextTokens: Int { get async { info.context } }

    func generate(instructions: String, prompt: String, maxTokens: Int, temperature: Double) async throws -> String {
        let container: ModelContainer
        do { container = try await MLXRuntime.shared.load(directory) } catch {
            throw ModelError.unavailable("\(info.name) couldn’t be loaded. Remove it and download it again. (\(error.localizedDescription))")
        }
        let session = ChatSession(container, instructions: instructions,
                                  generateParameters: GenerateParameters(maxTokens: maxTokens, temperature: Float(temperature), topP: 0.9, repetitionPenalty: 1.05, repetitionContextSize: 64),
                                  additionalContext: ["enable_thinking": false])
        var out = ""
        for try await piece in session.streamResponse(to: prompt) {
            try Task.checkCancellation()
            out += piece
        }
        return out
    }
}

/// Reads the tokenizer that came with the model.
private struct TokenizerFiles: MLXLMCommon.TokenizerLoader {
    func load(from directory: URL) async throws -> any MLXLMCommon.Tokenizer {
        Bridge(upstream: try await AutoTokenizer.from(modelFolder: directory))
    }

    private struct Bridge: MLXLMCommon.Tokenizer {
        let upstream: any Tokenizers.Tokenizer
        func encode(text: String, addSpecialTokens: Bool) -> [Int] { upstream.encode(text: text, addSpecialTokens: addSpecialTokens) }
        func decode(tokenIds: [Int], skipSpecialTokens: Bool) -> String { upstream.decode(tokens: tokenIds, skipSpecialTokens: skipSpecialTokens) }
        func convertTokenToId(_ token: String) -> Int? { upstream.convertTokenToId(token) }
        func convertIdToToken(_ id: Int) -> String? { upstream.convertIdToToken(id) }
        var bosToken: String? { upstream.bosToken }
        var eosToken: String? { upstream.eosToken }
        var unknownToken: String? { upstream.unknownToken }
        func applyChatTemplate(messages: [[String: any Sendable]], tools: [[String: any Sendable]]?, additionalContext: [String: any Sendable]?) throws -> [Int] {
            try upstream.applyChatTemplate(messages: messages, tools: tools, additionalContext: additionalContext)
        }
    }
}
#endif
