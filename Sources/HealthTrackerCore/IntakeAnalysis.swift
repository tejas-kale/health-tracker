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
        intake.breaksFast = kind != .beverage || liquidSugar || !Self.isCleanFastDrink(title, evidence: base.captureText)
        return intake
    }

    private static func isCleanFastDrink(_ title: String, evidence: String?) -> Bool {
        let plainTitle = PlantCatalog.normalize(title).trimmingCharacters(in: .punctuationCharacters)
        let normalized = plainTitle
            .replacingOccurrences(
                of: #"^(?:(?:a|one|[0-9]+) )?(?:(?:small|large) )?(?:(?:cup|mug|glass)s? of )?"#,
                with: "",
                options: .regularExpression
            )
            .replacingOccurrences(of: #"^(?:(?:plain|unsweetened|decaf) )+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?:,? unsweetened)$"#, with: "", options: .regularExpression)
        let explicitlyPlainTea = normalized == "tea"
            && plainTitle.range(of: #"\b(?:plain|unsweetened)\b"#, options: .regularExpression) != nil
        guard cleanFastDrinks.contains(normalized) || explicitlyPlainTea else { return false }

        let ingredients = "milk|cream|creamer|sugar|syrup|honey|sweetener|jaggery"
        let context = PlantCatalog.normalize(evidence ?? "")
        let additions = context.replacingOccurrences(
            of: "\\b(?:no|without) (?:added )?(?:\(ingredients))(?: (?:or|and) (?:\(ingredients)))*\\b",
            with: "",
            options: .regularExpression
        )
        return additions.range(of: "\\b(?:\(ingredients))\\b", options: .regularExpression) == nil
    }

    private static let cleanFastDrinks: Set<String> = [
        "water", "sparkling water", "still water",
        "black coffee", "espresso", "black tea", "green tea",
    ]
}
