import Foundation

public struct IntakeAnalysis: Sendable {
    public let store: HealthStore
    public let engine: any HealthInferenceEngine

    public init(store: HealthStore, engine: any HealthInferenceEngine) {
        self.store = store
        self.engine = engine
    }

    public func extract(text: String, photo: Data?, timeout: Duration) async throws -> IntakeExtraction {
        let request = IntakeInferenceRequest(
            text: text,
            photo: photo,
            dietaryProfile: try store.dietaryProfile().text,
            canonicalPlantSpecies: PlantCatalog.shared.species.map(\.name)
        )
        let (responses, continuation) = AsyncThrowingStream<IntakeExtraction, any Error>.makeStream()
        let generation = Task {
            do {
                continuation.yield(try await engine.extractIntake(request))
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        let deadline = Task {
            do {
                try await Task.sleep(for: timeout)
                continuation.finish(throwing: AnalysisError.timedOut)
            } catch {
                // Inference completed or the caller cancelled.
            }
        }
        defer {
            generation.cancel()
            deadline.cancel()
            continuation.finish()
        }

        var iterator = responses.makeAsyncIterator()
        guard let extraction = try await iterator.next() else {
            try Task.checkCancellation()
            throw HealthInferenceFailure.invalidResponse
        }
        try Task.checkCancellation()
        return extraction
    }

    private enum AnalysisError: LocalizedError {
        case timedOut

        var errorDescription: String? { "Intake extraction took too long." }
    }
}

extension IntakeExtraction {
    public func applying(to base: Intake) throws -> Intake {
        let title = dishName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, (0...1).contains(confidence),
              let kind = IntakeKind(rawValue: intakeKind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
            throw HealthInferenceFailure.invalidResponse
        }

        var intake = base
        intake.kind = kind
        intake.label = title
        intake.liquidSugar = liquidSugar
        intake.wholeFood = wholeFood
        intake.fermentedServing = fermentedServing
        let plants = canonicalPlantSpecies + unlistedPlants
        var seen = Set<String>()
        intake.plantSpecies = plants.compactMap { name in
            PlantCatalog.shared.sourceID(for: name).flatMap { id in
                guard seen.insert(id).inserted else { return nil }
                return PlantCatalog.shared.plant(id: id)?.id ?? name
            }
        }
        intake.breaksFast = kind != .beverage || liquidSugar || !Self.cleanFastDrinks.contains(PlantCatalog.normalize(title))
        return intake
    }

    private static let cleanFastDrinks: Set<String> = [
        "water", "plain water", "sparkling water", "still water",
        "black coffee", "unsweetened black coffee", "espresso", "plain tea",
        "unsweetened tea", "black tea", "green tea", "plain black tea", "plain green tea",
    ]
}
