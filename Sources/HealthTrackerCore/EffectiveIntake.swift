import Foundation
import SQLiteData

public struct IntakeEnrichmentRequest: Codable, Sendable {
    let id: UUID
    let editRevision: String?

    init(editRevision: String?) {
        self.id = UUID()
        self.editRevision = editRevision
    }

    private enum CodingKeys: String, CodingKey {
        case id, editRevision
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        editRevision = try container.decodeIfPresent(String.self, forKey: .editRevision)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // The SQLite projection joins this stored identifier to lowercase UUID primary keys.
        try container.encode(id.uuidString.lowercased(), forKey: .id)
        try container.encodeIfPresent(editRevision, forKey: .editRevision)
    }
}

public struct IntakeEnrichmentProgress: Codable, Sendable {
    let requestID: UUID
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

@Table("intakeEnrichmentRuns")
struct IntakeEnrichmentRun: Sendable {
    let id: UUID
    let intakeID: UUID
    @Column(as: IntakeEnrichmentProgress.JSONRepresentation.self)
    var progress: IntakeEnrichmentProgress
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

                """)
        }
        migrator.registerMigration("isolateIntakeEnrichmentProgress") { db in
            try db.execute(sql: """
                CREATE TABLE "intakeEnrichmentRuns" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "intakeID" TEXT NOT NULL REFERENCES "intakes"("id") ON DELETE CASCADE,
                    "progress" TEXT NOT NULL DEFAULT '{"requestID":"00000000-0000-0000-0000-000000000000","status":"pending","attempts":0}'
                ) STRICT;
                CREATE INDEX "intakeEnrichmentRuns_intakeID" ON "intakeEnrichmentRuns" ("intakeID");

                INSERT INTO "intakeEnrichmentRuns" ("id", "intakeID", "progress")
                SELECT lower(json_extract("enrichmentProgress", '$.requestID')), "id", "enrichmentProgress"
                FROM "intakes"
                WHERE json_extract("enrichmentProgress", '$.requestID') IS NOT NULL;
                UPDATE "intakes" SET "enrichmentProgress" = NULL WHERE "enrichmentProgress" IS NOT NULL;

                DROP VIEW IF EXISTS "effectiveIntakes";
                CREATE VIEW "effectiveIntakes" AS
                WITH revisions AS (
                    SELECT intake.*, run."progress" AS currentProgress,
                        intake."enrichmentRequest" IS NOT NULL
                            AND json_extract(intake."enrichmentRequest", '$.editRevision') IS intake."editRevision" AS requestCurrent,
                        run."id" IS NOT NULL AS progressMatches
                    FROM "intakes" AS intake
                    LEFT JOIN "intakeEnrichmentRuns" AS run
                        ON run."id" = json_extract(intake."enrichmentRequest", '$.id') AND run."intakeID" = intake."id"
                ), decisions AS (
                    SELECT *,
                        requestCurrent AND progressMatches
                            AND json_extract(currentProgress, '$.status') = 'needsReview'
                            AND json_type(currentProgress, '$.result') = 'object' AS applyResult
                    FROM revisions
                )
                SELECT
                    "id",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.kind') ELSE "kind" END AS "kind",
                    "occurredAt",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.label') ELSE "label" END AS "label",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.liquidSugar') ELSE "liquidSugar" END AS "liquidSugar",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.wholeFood') ELSE "wholeFood" END AS "wholeFood",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.fermentedServing') ELSE "fermentedServing" END AS "fermentedServing",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.breaksFast') ELSE "breaksFast" END AS "breaksFast",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.plantSpecies') ELSE "plantSpecies" END AS "plantSpecies",
                    "slipContext", "photoID", "captureText",
                    CASE
                        WHEN "enrichmentRequest" IS NULL THEN "enrichmentStatus"
                        WHEN NOT requestCurrent THEN 'confirmed'
                        WHEN progressMatches THEN json_extract(currentProgress, '$.status')
                        ELSE 'pending'
                    END AS "enrichmentStatus",
                    "userEditedAt", "enrichmentQueuedAt",
                    CASE WHEN requestCurrent AND progressMatches
                        THEN strftime('%Y-%m-%d %H:%M:%f', json_extract(currentProgress, '$.startedAt'), 'unixepoch')
                        ELSE "enrichmentStartedAt" END AS "enrichmentStartedAt",
                    CASE WHEN requestCurrent AND progressMatches
                        THEN lower(json_extract(currentProgress, '$.claimID'))
                        ELSE "enrichmentClaimID" END AS "enrichmentClaimID",
                    CASE WHEN requestCurrent AND progressMatches
                        THEN json_extract(currentProgress, '$.attempts')
                        ELSE "enrichmentAttempts" END AS "enrichmentAttempts",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.rationale')
                        ELSE "enrichmentRationale" END AS "enrichmentRationale",
                    CASE WHEN applyResult THEN json_extract(currentProgress, '$.result.confidence')
                        ELSE "enrichmentConfidence" END AS "enrichmentConfidence",
                    "editRevision", "enrichmentRequest", currentProgress AS "enrichmentProgress"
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
