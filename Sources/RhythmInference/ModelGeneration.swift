import Foundation
import FoundationModels
import RhythmCore

#if !targetEnvironment(simulator)
import CoreImage
import MLX
import MLXGuidedGeneration
import MLXHuggingFace
import MLXLMCommon
import MLXVLM
import Tokenizers
#endif

struct ModelGeneration: Sendable {
    enum Format: Sendable {
        case intake, review, diagnostic

        func schema() throws -> String {
            if #available(iOS 26, macOS 26, *) {
                let schema: GenerationSchema = switch self {
                case .intake: GeneratedIntake.generationSchema
                case .review: GeneratedReview.generationSchema
                case .diagnostic: GeneratedDiagnostic.generationSchema
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = .sortedKeys
                return String(decoding: try encoder.encode(schema), as: UTF8.self)
            }
            // MLX grammar constraints still apply on OS versions before FoundationModels.
            return switch self {
            case .intake:
                #"{"type":"object","additionalProperties":false,"required":["dishName","intakeKind","liquidSugar","wholeFood","fermentedServing","canonicalPlantSpecies","unlistedPlants","confidence","shortRationale"],"properties":{"dishName":{"type":"string"},"intakeKind":{"type":"string","enum":["Meal","Snack","Beverage"]},"timestampHint":{"type":"string"},"liquidSugar":{"type":"boolean"},"wholeFood":{"type":"boolean"},"fermentedServing":{"type":"boolean"},"canonicalPlantSpecies":{"type":"array","items":{"type":"string"}},"unlistedPlants":{"type":"array","items":{"type":"string"}},"confidence":{"type":"number","minimum":0,"maximum":1},"shortRationale":{"type":"string"}}}"#
            case .review:
                #"{"type":"object","additionalProperties":false,"required":["headline","highlights","slipReflection","nextWeekFocus","phaseReadinessNote"],"properties":{"headline":{"type":"string"},"highlights":{"type":"array","items":{"type":"string"}},"slipReflection":{"type":"string"},"nextWeekFocus":{"type":"string"},"phaseReadinessNote":{"type":"string"}}}"#
            case .diagnostic:
                #"{"type":"object","additionalProperties":false,"required":["ready"],"properties":{"ready":{"type":"boolean"}}}"#
            }
        }
    }

    let prompt: String
    let photo: Data?
    let format: Format
    let outputBudget: Int
    let thinking: Bool

    init(prompt: String, photo: Data? = nil, format: Format, outputBudget: Int, thinking: Bool = false) {
        self.prompt = prompt
        self.photo = photo
        self.format = format
        self.outputBudget = outputBudget
        self.thinking = thinking
    }
}

@available(iOS 26, macOS 26, *)
@Generable
private struct GeneratedIntake {
    let dishName: String
    @Guide(.anyOf(["Meal", "Snack", "Beverage"])) let intakeKind: String
    let timestampHint: String?
    let liquidSugar: Bool
    let wholeFood: Bool
    let fermentedServing: Bool
    let canonicalPlantSpecies: [String]
    let unlistedPlants: [String]
    @Guide(.range(0.0...1.0)) let confidence: Double
    let shortRationale: String
}

@available(iOS 26, macOS 26, *)
@Generable
private struct GeneratedReview {
    let headline: String
    let highlights: [String]
    let slipReflection: String
    let nextWeekFocus: String
    let phaseReadinessNote: String
}

@available(iOS 26, macOS 26, *)
@Generable
private struct GeneratedDiagnostic {
    let ready: Bool
}

struct ModelGenerationResult: Sendable {
    let json: Data
    let tokensPerSecond: Double
    let firstTokenSeconds: Double

    func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
        do {
            return try JSONDecoder().decode(type, from: json)
        } catch {
            throw HealthInferenceFailure.invalidResponse
        }
    }
}

actor LocalMLXModel {
    #if !targetEnvironment(simulator)
    private var container: ModelContainer?
    private var loadedDirectory: URL?
    private var epoch = 0
    #endif

    func unload() {
        #if !targetEnvironment(simulator)
        let didLoad = container != nil
        epoch += 1
        container = nil
        loadedDirectory = nil
        if didLoad { Memory.clearCache() }
        #endif
    }

    func run(_ request: ModelGeneration, directory: URL) async throws -> ModelGenerationResult {
        #if targetEnvironment(simulator)
        throw HealthInferenceFailure.unavailableInSimulator
        #else
        let container = try await load(directory)
        do {
            let reasoning = request.thinking ? try await think(in: container, prompt: request.prompt) : ""
            let schema = try request.format.schema()
            let prompt = if reasoning.isEmpty {
                request.prompt
            } else {
                "\(request.prompt)\n\nUse these private notes to inform the result without repeating them verbatim:\n\(reasoning)"
            }
            return try await generate(request, prompt: prompt, schema: schema, in: container)
        } catch is CancellationError {
            Memory.clearCache()
            throw CancellationError()
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    private static let contextLimit = 6_144

    private func load(_ directory: URL) async throws -> ModelContainer {
        if let container, loadedDirectory == directory { return container }
        let loadEpoch = epoch
        let loaded = try await VLMModelFactory.shared.loadContainer(from: directory, using: #huggingFaceTokenizerLoader())
        guard loadEpoch == epoch, !Task.isCancelled else {
            Memory.clearCache()
            throw CancellationError()
        }
        container = loaded
        loadedDirectory = directory
        return loaded
    }

    private func think(in container: ModelContainer, prompt: String) async throws -> String {
        let input = try await container.prepare(input: UserInput(
            prompt: "\(prompt)\nConsider the observations before assembling the review.",
            additionalContext: ["enable_thinking": true]
        ))
        let stream = try await container.generate(input: input, parameters: .init(maxTokens: 512))
        var notes = ""
        for await event in stream {
            try Task.checkCancellation()
            if case .reasoning(let content) = event { notes += content }
        }
        return notes
    }

    private func generate(
        _ request: ModelGeneration, prompt: String, schema: String, in container: ModelContainer
    ) async throws -> ModelGenerationResult {
        try await container.perform { context in
            try Task.checkCancellation()
            var images: [UserInput.Image] = []
            if let bytes = request.photo {
                guard let image = CIImage(data: bytes) else { throw HealthInferenceFailure.invalidPhoto }
                images = [.ciImage(image)]
            }
            let start = ContinuousClock.now
            let input = try await context.processor.prepare(input: UserInput(
                prompt: "\(prompt)\n\nReturn an object that conforms to this JSON schema:\n\(schema)",
                images: images,
                additionalContext: ["enable_thinking": false]
            ))
            #if os(iOS)
            if input.text.tokens.dim(-1) + request.outputBudget > Self.contextLimit {
                throw HealthInferenceFailure.contextTooLong
            }
            #endif
            let tokenizer = context.tokenizer
            let vocabulary = TokenizerVocabExtractor.extractForGrammar(from: tokenizer)
            let grammarTokenizer = try GrammarTokenizer(
                vocab: vocabulary.vocab, vocabType: vocabulary.vocabType,
                eosTokenId: Int32(tokenizer.eosTokenId ?? 0)
            )
            let constraint = try GrammarConstraint(
                tokenizer: grammarTokenizer, jsonSchema: schema, fastForward: true, hostTokenizer: tokenizer
            )
            var output = ""
            var firstToken: ContinuousClock.Instant?
            let count = try GuidedGenerationLoop.run(
                input: input, context: context, constraint: constraint, maxTokens: request.outputBudget,
                vocabSize: grammarTokenizer.vocabSize
            ) { delta in
                if firstToken == nil, !delta.isEmpty { firstToken = .now }
                output += delta
                return true
            }
            guard let firstToken, count > 0 else { throw HealthInferenceFailure.invalidResponse }
            let afterFirst = max(0.001, firstToken.duration(to: .now).secondsValue)
            return ModelGenerationResult(
                json: Data(output.utf8),
                tokensPerSecond: Double(count - 1) / afterFirst,
                firstTokenSeconds: start.duration(to: firstToken).secondsValue
            )
        }
    }
    #endif
}

private extension Duration {
    var secondsValue: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
