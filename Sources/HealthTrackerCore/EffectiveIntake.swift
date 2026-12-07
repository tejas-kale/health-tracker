import Foundation
import SQLiteData

public struct IntakeEnrichmentRequest: Codable, Sendable {
    let id: String
    let editRevision: String?

    init(editRevision: String?) {
        self.id = UUID().uuidString.lowercased()
        self.editRevision = editRevision
    }
}

public struct IntakeEnrichmentProgress: Codable, Sendable {
    let requestID: String
    var status: EnrichmentStatus = .pending
    var claimID: UUID?
    var startedAt: TimeInterval?
    var attempts = 0
    var result: IntakeEnrichmentResult?

    mutating func clearClaim() {
        claimID = nil
        startedAt = nil
    }
}

public struct IntakeEnrichmentResult: Codable, Sendable {
    let kind: IntakeKind
    let label: String
    let liquidSugar: Bool
    let wholeFood: Bool?
    let fermentedServing: Bool
    let breaksFast: Bool
    let plantSpecies: [String]
    let rationale: String?
    let confidence: Double

    init(extraction: IntakeExtraction, base: Intake) throws {
        let analyzed = try extraction.applying(to: base)
        kind = analyzed.kind
        label = analyzed.label
        liquidSugar = analyzed.liquidSugar
        wholeFood = analyzed.wholeFood
        fermentedServing = analyzed.fermentedServing
        breaksFast = analyzed.breaksFast
        plantSpecies = analyzed.plantSpecies
        rationale = extraction.shortRationale
        confidence = extraction.confidence
    }
}

extension HealthStore {
    static func registerEffectiveIntakeMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("projectIntakeEnrichment") { db in
            try db.execute(sql: """
                ALTER TABLE "intakes" ADD COLUMN "editRevision" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentRequest" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentProgress" TEXT;

                UPDATE "intakes"
                SET "enrichmentRequest" = json_object('id', uuid()),
                    "enrichmentQueuedAt" = coalesce("enrichmentQueuedAt", "occurredAt")
                WHERE "enrichmentStatus" IN ('pending', 'running');

                CREATE VIEW "effectiveIntakes" AS
                WITH revisions AS (
                    SELECT *,
                        "enrichmentRequest" IS NOT NULL
                            AND json_extract("enrichmentRequest", '$.editRevision') IS "editRevision" AS requestCurrent,
                        json_extract("enrichmentRequest", '$.id')
                            = json_extract("enrichmentProgress", '$.requestID') AS progressMatches
                    FROM "intakes"
                ), decisions AS (
                    SELECT *,
                        requestCurrent AND progressMatches
                            AND json_extract("enrichmentProgress", '$.status') = 'needsReview'
                            AND json_type("enrichmentProgress", '$.result') = 'object' AS applyResult
                    FROM revisions
                )
                SELECT
                    "id",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.kind') ELSE "kind" END AS "kind",
                    "occurredAt",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.label') ELSE "label" END AS "label",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.liquidSugar') ELSE "liquidSugar" END AS "liquidSugar",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.wholeFood') ELSE "wholeFood" END AS "wholeFood",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.fermentedServing') ELSE "fermentedServing" END AS "fermentedServing",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.breaksFast') ELSE "breaksFast" END AS "breaksFast",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.plantSpecies') ELSE "plantSpecies" END AS "plantSpecies",
                    "slipContext", "photoID", "captureText",
                    CASE
                        WHEN "enrichmentRequest" IS NULL THEN "enrichmentStatus"
                        WHEN NOT requestCurrent THEN 'confirmed'
                        WHEN progressMatches THEN json_extract("enrichmentProgress", '$.status')
                        ELSE 'pending'
                    END AS "enrichmentStatus",
                    "userEditedAt", "enrichmentQueuedAt",
                    CASE WHEN requestCurrent AND progressMatches
                        THEN strftime('%Y-%m-%d %H:%M:%f', json_extract("enrichmentProgress", '$.startedAt'), 'unixepoch')
                        ELSE "enrichmentStartedAt" END AS "enrichmentStartedAt",
                    CASE WHEN requestCurrent AND progressMatches
                        THEN lower(json_extract("enrichmentProgress", '$.claimID'))
                        ELSE "enrichmentClaimID" END AS "enrichmentClaimID",
                    CASE WHEN requestCurrent AND progressMatches
                        THEN json_extract("enrichmentProgress", '$.attempts')
                        ELSE "enrichmentAttempts" END AS "enrichmentAttempts",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.rationale')
                        ELSE "enrichmentRationale" END AS "enrichmentRationale",
                    CASE WHEN applyResult THEN json_extract("enrichmentProgress", '$.result.confidence')
                        ELSE "enrichmentConfidence" END AS "enrichmentConfidence",
                    "editRevision", "enrichmentRequest", "enrichmentProgress"
                FROM decisions
                """)
        }
    }

    static func fetchEffectiveIntakes(
        in interval: DateInterval,
        through cutoff: Date? = nil,
        db: Database
    ) throws -> [Intake] {
        try #sql("""
            SELECT * FROM "effectiveIntakes"
            WHERE "occurredAt" >= \(interval.start) AND "occurredAt" < \(interval.end)
                AND "occurredAt" <= \(cutoff ?? interval.end)
            ORDER BY "occurredAt", "id"
            """, as: Intake.self)
        .fetchAll(db)
    }
}
