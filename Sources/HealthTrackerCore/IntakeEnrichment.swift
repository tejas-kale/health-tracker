import Foundation
public import GRDB
import SQLiteData

public struct IntakeEnrichmentJob: Sendable {
    public let intake: Intake
    public let photoJPEG: Data?
    fileprivate let claimID: UUID
}

extension HealthStore {
    private static let leaseDuration: TimeInterval = 180
    private static let maximumFailures = 3

    static func registerIntakeEnrichmentMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("addIntakeEnrichmentQueue") { db in
            try db.execute(sql: """
                ALTER TABLE "intakes" ADD COLUMN "enrichmentQueuedAt" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentStartedAt" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentClaimID" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentAttempts" INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentRationale" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentConfidence" REAL;
                CREATE INDEX "intakes_enrichmentStatus" ON "intakes" ("enrichmentStatus", "occurredAt");
                """)
        }
    }

    public func intake(id: UUID) throws -> Intake? {
        try database.read { try Intake.find(id).fetchOne($0) }
    }

    public func requestIntakeEnrichment(id: UUID, on date: Date = Date()) throws {
        try database.write { db in
            guard var intake = try Intake.find(id).fetchOne(db) else { return }
            intake.captureText = intake.captureText ?? intake.label
            intake.enrichmentStatus = .pending
            intake.enrichmentQueuedAt = max(date, intake.userEditedAt ?? date)
            intake.enrichmentAttempts = 0
            intake.enrichmentConfidence = nil
            intake.enrichmentRationale = nil
            intake.clearEnrichmentClaim()
            try Intake.upsert { intake }.execute(db)
        }
    }

    public func claimIntakeEnrichment(on date: Date = Date()) throws -> IntakeEnrichmentJob? {
        try database.write { db in
            let status = EnrichmentStatus.pending
            let running = EnrichmentStatus.running
            let jobs = try Intake.where {
                $0.enrichmentStatus.eq(#bind(status, as: EnrichmentStatus.RawRepresentation.self))
                    || $0.enrichmentStatus.eq(#bind(running, as: EnrichmentStatus.RawRepresentation.self))
            }
            .order { ($0.enrichmentQueuedAt, $0.occurredAt, $0.id) }
            .fetchAll(db)

            for var intake in jobs {
                if let editedAt = intake.userEditedAt,
                   let queuedAt = intake.enrichmentQueuedAt,
                   editedAt > queuedAt {
                    intake.enrichmentStatus = .confirmed
                    intake.clearEnrichmentClaim()
                    try Intake.upsert { intake }.execute(db)
                    continue
                }
                if intake.enrichmentStatus == .running {
                    guard Self.leaseExpires(for: intake) <= date else { continue }
                    intake.enrichmentAttempts += 1
                    if intake.enrichmentAttempts >= Self.maximumFailures {
                        intake.enrichmentStatus = .failed
                        intake.clearEnrichmentClaim()
                        try Intake.upsert { intake }.execute(db)
                        continue
                    }
                }

                let photo: Data?
                if let photoID = intake.photoID {
                    guard let jpeg = try IntakePhoto.find(photoID).fetchOne(db)?.jpegData else { continue }
                    photo = jpeg
                } else {
                    photo = nil
                }

                let claimID = UUID()
                intake.enrichmentStatus = .running
                intake.enrichmentClaimID = claimID
                intake.enrichmentStartedAt = date
                try Intake.upsert { intake }.execute(db)
                return IntakeEnrichmentJob(intake: intake, photoJPEG: photo, claimID: claimID)
            }
            return nil
        }
    }

    @discardableResult
    public func completeIntakeEnrichment(
        _ job: IntakeEnrichmentJob,
        applying extraction: IntakeExtraction
    ) throws -> Bool {
        try updateClaim(job) { intake in
            intake = try extraction.applying(to: intake)
            intake.enrichmentStatus = .needsReview
            intake.enrichmentConfidence = extraction.confidence
            intake.enrichmentRationale = extraction.shortRationale
        }
    }

    @discardableResult
    public func failIntakeEnrichment(_ job: IntakeEnrichmentJob) throws -> Bool {
        try updateClaim(job) { intake in
            intake.enrichmentAttempts += 1
            intake.enrichmentStatus = intake.enrichmentAttempts < Self.maximumFailures ? .pending : .failed
        }
    }

    @discardableResult
    public func releaseIntakeEnrichment(_ job: IntakeEnrichmentJob) throws -> Bool {
        try updateClaim(job) { $0.enrichmentStatus = .pending }
    }

    public func pendingEnrichmentCountUpdates() -> AsyncValueObservation<Int> {
        ValueObservation.tracking { db in
            try #sql("""
                SELECT count(*) FROM "intakes" WHERE "enrichmentStatus" IN ('pending', 'running')
                """, as: Int.self)
                .fetchOne(db) ?? 0
        }
        .values(in: database)
    }

    /// The observed query also depends on the photo table so a late CKAsset wakes the drain.
    public func intakeEnrichmentQueueUpdates() -> AsyncValueObservation<[UUID]> {
        ValueObservation.tracking { db in
            try #sql("""
                SELECT "intakes"."id"
                FROM "intakes"
                LEFT JOIN "intakePhotos" ON "intakes"."photoID" = "intakePhotos"."id"
                WHERE "enrichmentStatus" IN ('pending', 'running')
                    AND ("intakes"."photoID" IS NULL OR "intakePhotos"."jpegData" IS NOT NULL)
                ORDER BY "intakes"."occurredAt", "intakes"."id"
                """, as: UUID.self)
                .fetchAll(db)
        }
        .values(in: database)
    }

    public func nextIntakeEnrichmentLeaseExpiry() throws -> Date? {
        try database.read { db in
            let running = EnrichmentStatus.running
            return try Intake.where {
                $0.enrichmentStatus.eq(#bind(running, as: EnrichmentStatus.RawRepresentation.self))
            }
            .order { $0.enrichmentStartedAt }
            .fetchOne(db)
            .map(Self.leaseExpires(for:))
        }
    }

    private static func leaseExpires(for intake: Intake) -> Date {
        intake.enrichmentStartedAt?.addingTimeInterval(leaseDuration) ?? .distantPast
    }

    private func updateClaim(
        _ job: IntakeEnrichmentJob,
        _ update: @Sendable (inout Intake) throws -> Void
    ) throws -> Bool {
        try database.write { db in
            guard var current = try Intake.find(job.intake.id).fetchOne(db),
                  current.enrichmentStatus == .running,
                  current.enrichmentClaimID == job.claimID,
                  current.userEditedAt == job.intake.userEditedAt else { return false }
            try update(&current)
            current.clearEnrichmentClaim()
            try Intake.upsert { current }.execute(db)
            return true
        }
    }
}

extension Intake {
    mutating func clearEnrichmentClaim() {
        enrichmentClaimID = nil
        enrichmentStartedAt = nil
    }
}
