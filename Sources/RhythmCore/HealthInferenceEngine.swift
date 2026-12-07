import Foundation

/// Local-only generation used by Intake and Weekly Review.
public protocol HealthInferenceEngine: Sendable {
    func extractIntake(_ request: IntakeInferenceRequest) async throws -> IntakeExtraction
    func generateWeeklyReview(_ request: WeeklyReviewInferenceRequest) async throws -> WeeklyReviewContent
}

public struct IntakeInferenceRequest: Sendable {
    public let text: String
    public let photo: Data?
    public let dietaryProfile: String
    public let canonicalPlantSpecies: [String]

    public init(text: String, photo: Data? = nil, dietaryProfile: String, canonicalPlantSpecies: [String]) {
        self.text = text
        self.photo = photo
        self.dietaryProfile = dietaryProfile
        self.canonicalPlantSpecies = canonicalPlantSpecies
    }
}

public struct IntakeExtraction: Codable, Equatable, Sendable {
    public let dishName: String
    public let intakeKind: String
    public let timestampHint: String?
    public let liquidSugar: Bool
    public let wholeFood: Bool
    public let fermentedServing: Bool
    public let canonicalPlantSpecies: [String]
    public let unlistedPlants: [String]
    public let confidence: Double
    public let shortRationale: String?

    public init(
        dishName: String, intakeKind: String, timestampHint: String? = nil,
        liquidSugar: Bool, wholeFood: Bool, fermentedServing: Bool,
        canonicalPlantSpecies: [String], unlistedPlants: [String],
        confidence: Double, shortRationale: String? = nil
    ) {
        self.dishName = dishName
        self.intakeKind = intakeKind
        self.timestampHint = timestampHint
        self.liquidSugar = liquidSugar
        self.wholeFood = wholeFood
        self.fermentedServing = fermentedServing
        self.canonicalPlantSpecies = canonicalPlantSpecies
        self.unlistedPlants = unlistedPlants
        self.confidence = confidence
        self.shortRationale = shortRationale
    }
}

public struct WeeklyReviewInferenceRequest: Sendable {
    public let summary: String

    public init(summary: String) {
        self.summary = summary
    }
}

public struct WeeklyReviewContent: Codable, Equatable, Sendable {
    public let headline: String
    public let highlights: [String]
    public let slipReflection: String
    public let nextWeekFocus: String
    public let phaseReadinessNote: String

    public init(
        headline: String, highlights: [String], slipReflection: String,
        nextWeekFocus: String, phaseReadinessNote: String
    ) {
        self.headline = headline
        self.highlights = highlights
        self.slipReflection = slipReflection
        self.nextWeekFocus = nextWeekFocus
        self.phaseReadinessNote = phaseReadinessNote
    }
}

public enum HealthInferenceFailure: LocalizedError, Equatable, Sendable {
    case unavailableInSimulator
    case modelNotDownloaded
    case temporaryDeferral
    case unsupportedHardware
    case contextTooLong
    case invalidResponse
    case busy
    case invalidPhoto

    public var errorDescription: String? {
        switch self {
        case .unavailableInSimulator: "Local inference requires a physical device."
        case .modelNotDownloaded: "Download a model in Settings to use local inference."
        case .temporaryDeferral: "Local inference is paused. Try again when the device is active, cool and out of Low Power Mode."
        case .unsupportedHardware: "This device does not have enough memory for the default model."
        case .contextTooLong: "This request exceeds the model’s context budget."
        case .invalidResponse: "The model returned an incomplete or invalid result."
        case .busy: "The model is busy. Try again in a moment."
        case .invalidPhoto: "The model couldn’t open this photo."
        }
    }
}
