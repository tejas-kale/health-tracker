import Foundation
public import GRDB
import SQLiteData

public enum IntakeKind: String, CaseIterable, Codable, Hashable, Sendable {
    case meal, snack, beverage

    public var title: String { rawValue.capitalized }

    public var icon: String {
        switch self {
        case .meal: "fork.knife"
        case .snack: "leaf"
        case .beverage: "cup.and.saucer"
        }
    }
}

public enum Habit: Int, CaseIterable, Codable, Hashable, Sendable {
    case liquidSugar = 1
    case overnightFast
    case wholeFoods
    case plantDiversity

    public var title: String {
        switch self {
        case .liquidSugar: "Remove sweetened drinks"
        case .overnightFast: "Fast overnight and skip snacks"
        case .wholeFoods: "Choose whole foods and natural fats"
        case .plantDiversity: "Eat a variety of plants and fermented foods"
        }
    }

    public static func active(in phase: Int) -> [Habit] {
        allCases.filter { $0.rawValue <= phase }
    }
}

@Table("intakes")
public struct Intake: Identifiable, Sendable {
    public let id: UUID
    @Column(as: IntakeKind.RawRepresentation.self)
    public var kind: IntakeKind
    public var occurredAt: Date
    public var label: String
    public var liquidSugar: Bool
    public var wholeFood: Bool?
    public var fermentedServing: Bool
    public var breaksFast: Bool
    @Column(as: [String].JSONRepresentation.self)
    public var plantSpecies: [String]
    public var slipContext: String?

    public var photoID: UUID?
    public var captureText: String?
    @Column(as: EnrichmentStatus.RawRepresentation.self)
    public var enrichmentStatus: EnrichmentStatus
    public var userEditedAt: Date?
    public var enrichmentQueuedAt: Date?
    public var enrichmentStartedAt: Date?
    public var enrichmentClaimID: UUID?
    public var enrichmentAttempts: Int
    public var enrichmentRationale: String?
    public var enrichmentConfidence: Double?

    var editRevision: String?
    @Column(as: IntakeEnrichmentRequest?.JSONRepresentation.self)
    var enrichmentRequest: IntakeEnrichmentRequest?
    @Column(as: IntakeEnrichmentProgress?.JSONRepresentation.self)
    var enrichmentProgress: IntakeEnrichmentProgress?

    public init(
        id: UUID = UUID(),
        kind: IntakeKind = .meal,
        occurredAt: Date = Date(),
        label: String = "",
        liquidSugar: Bool = false,
        wholeFood: Bool? = nil,
        fermentedServing: Bool = false,
        breaksFast: Bool = true,
        plantSpecies: [String] = [],
        slipContext: String? = nil,
        photoID: UUID? = nil,
        captureText: String? = nil,
        enrichmentStatus: EnrichmentStatus = .none,
        userEditedAt: Date? = nil,
        enrichmentQueuedAt: Date? = nil,
        enrichmentStartedAt: Date? = nil,
        enrichmentClaimID: UUID? = nil,
        enrichmentAttempts: Int = 0,
        enrichmentRationale: String? = nil,
        enrichmentConfidence: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.occurredAt = occurredAt
        self.label = label
        self.liquidSugar = liquidSugar
        self.wholeFood = wholeFood
        self.fermentedServing = fermentedServing
        self.breaksFast = breaksFast
        self.plantSpecies = plantSpecies
        self.slipContext = slipContext
        self.photoID = photoID
        self.captureText = captureText
        self.enrichmentStatus = enrichmentStatus
        self.userEditedAt = userEditedAt
        self.enrichmentQueuedAt = enrichmentQueuedAt
        self.enrichmentStartedAt = enrichmentStartedAt
        self.enrichmentClaimID = enrichmentClaimID
        self.enrichmentAttempts = enrichmentAttempts
        self.enrichmentRationale = enrichmentRationale
        self.enrichmentConfidence = enrichmentConfidence
    }

    public var title: String { label.isEmpty ? kind.title : label }

    public func hasSameSignals(as other: Intake) -> Bool {
        kind == other.kind
            && liquidSugar == other.liquidSugar
            && wholeFood == other.wholeFood
            && fermentedServing == other.fermentedServing
            && breaksFast == other.breaksFast
            && Set(plantSpecies) == Set(other.plantSpecies)
    }

    public func slipHabits(activePhase: Int) -> [Habit] {
        Habit.active(in: activePhase).filter { habit in
            switch habit {
            case .liquidSugar: liquidSugar
            case .overnightFast: kind == .snack
            case .wholeFoods: kind != .beverage && wholeFood == false
            case .plantDiversity: false
            }
        }
    }
}

extension HealthStore {
    static func registerIntakeMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createIntake") { db in
            try db.execute(sql: """
                CREATE TABLE "intakes" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "kind" TEXT NOT NULL DEFAULT 'meal',
                    "occurredAt" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "label" TEXT NOT NULL DEFAULT '',
                    "liquidSugar" INTEGER NOT NULL DEFAULT 0,
                    "wholeFood" INTEGER,
                    "fermentedServing" INTEGER NOT NULL DEFAULT 0,
                    "breaksFast" INTEGER NOT NULL DEFAULT 1,
                    "plantSpecies" TEXT NOT NULL DEFAULT '[]',
                    "slipContext" TEXT
                ) STRICT;
                CREATE INDEX "intakes_occurredAt" ON "intakes" ("occurredAt");
                """)
        }
    }

    public func intakes(in interval: DateInterval) throws -> [Intake] {
        try database.read { try Self.fetchEffectiveIntakes(in: interval, db: $0) }
    }

    public func intakeUpdates(in interval: DateInterval) -> AsyncValueObservation<[Intake]> {
        ValueObservation.tracking { try Self.fetchEffectiveIntakes(in: interval, db: $0) }.values(in: database)
    }

    public func saveIntake(_ intake: Intake, photoJPEG: Data? = nil, rememberDish: Bool = false) throws {
        try database.write { db in
            var saved = intake
            if let original = try Intake.find(intake.id).fetchOne(db) {
                saved.photoID = saved.photoID ?? original.photoID
                if photoJPEG != nil, saved.photoID == nil { saved.photoID = UUID() }
                let revision = UUID().uuidString.lowercased()
                let now = Date()
                let status: EnrichmentStatus = original.enrichmentRequest != nil || original.enrichmentStatus != .none
                    ? .confirmed : .none
                try Intake.find(saved.id).update {
                    $0.kind = #bind(saved.kind, as: IntakeKind.RawRepresentation.self)
                    $0.occurredAt = #bind(saved.occurredAt)
                    $0.label = #bind(saved.label)
                    $0.liquidSugar = #bind(saved.liquidSugar)
                    $0.wholeFood = #bind(saved.wholeFood)
                    $0.fermentedServing = #bind(saved.fermentedServing)
                    $0.breaksFast = #bind(saved.breaksFast)
                    $0.plantSpecies = #bind(saved.plantSpecies, as: [String].JSONRepresentation.self)
                    $0.slipContext = #bind(saved.slipContext)
                    $0.photoID = #bind(saved.photoID)
                    $0.userEditedAt = #bind(now)
                    $0.editRevision = #bind(revision)
                    $0.enrichmentStatus = #bind(status, as: EnrichmentStatus.RawRepresentation.self)
                    $0.enrichmentRationale = #bind(String?.none)
                    $0.enrichmentConfidence = #bind(Double?.none)
                }
                .execute(db)
            } else {
                if saved.enrichmentStatus == .pending, saved.enrichmentRequest == nil {
                    saved.enrichmentRequest = IntakeEnrichmentRequest(editRevision: saved.editRevision)
                    saved.enrichmentQueuedAt = Date()
                }
                if photoJPEG != nil, saved.photoID == nil { saved.photoID = UUID() }
                saved.enrichmentProgress = nil
                try Intake.insert { saved }.execute(db)
            }
            if let photoJPEG, let photoID = saved.photoID {
                try IntakePhoto.upsert {
                    IntakePhoto(id: photoID, intakeID: saved.id, jpegData: photoJPEG)
                }
                .execute(db)
            }
            let name = saved.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if rememberDish, !name.isEmpty {
                try SavedDish.upsert { SavedDish(intake: saved, name: name, now: Date()) }.execute(db)
            }
        }
    }

    public func deleteIntake(id: UUID) throws {
        try database.write { db in
            try Intake.find(id).delete().execute(db)
        }
    }

}
