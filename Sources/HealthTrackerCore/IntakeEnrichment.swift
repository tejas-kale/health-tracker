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
        try database.read { db in
            try #sql("""
                SELECT * FROM "effectiveIntakes" WHERE "id" = \(id)
                """, as: Intake.self)
                .fetchOne(db)
        }
    }

    public func requestIntakeEnrichment(id: UUID, on date: Date = Date()) throws {
        try database.write { db in
            guard let intake = try Intake.find(id).fetchOne(db) else { return }
            let request = IntakeEnrichmentRequest(editRevision: intake.editRevision)
            let currentDescription = intake.captureText ?? intake.label
            let captureText = intake.editRevision != nil ? intake.label : currentDescription
            try Intake.find(id).update {
                $0.enrichmentRequest = #bind(request, as: IntakeEnrichmentRequest?.JSONRepresentation.self)
                $0.enrichmentQueuedAt = #bind(date)
                $0.captureText = #bind(captureText)
            }
            .execute(db)
        }
    }

    public func claimIntakeEnrichment(on date: Date = Date()) throws -> IntakeEnrichmentJob? {
        try database.write { db in
            let candidates = try #sql("""
                SELECT * FROM "effectiveIntakes"
                WHERE "enrichmentStatus" IN ('pending', 'running')
                ORDER BY "enrichmentQueuedAt", "occurredAt", "id"
                """, as: Intake.self)
                .fetchAll(db)

            for intake in candidates {
                guard let request = intake.enrichmentRequest else { continue }
                var progress = intake.enrichmentProgress.flatMap { $0.requestID == request.id ? $0 : nil }
                    ?? IntakeEnrichmentProgress(requestID: request.id)
                if progress.status == .running {
                    guard Self.leaseExpires(for: progress) <= date else { continue }
                    progress.attempts += 1
                    if progress.attempts >= Self.maximumFailures {
                        progress.status = .failed
                        progress.clearClaim()
                        try Self.saveEnrichmentProgress(progress, for: intake.id, in: db)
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
                progress.status = .running
                progress.claimID = claimID
                progress.startedAt = date.timeIntervalSince1970
                try Self.saveEnrichmentProgress(progress, for: intake.id, in: db)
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
        try updateClaim(job) { progress, intake in
            progress.result = try IntakeEnrichmentResult(extraction: extraction, base: intake)
            progress.status = .needsReview
        }
    }

    @discardableResult
    public func failIntakeEnrichment(_ job: IntakeEnrichmentJob) throws -> Bool {
        try updateClaim(job) { progress, _ in
            progress.attempts += 1
            progress.status = progress.attempts < Self.maximumFailures ? .pending : .failed
        }
    }

    @discardableResult
    public func releaseIntakeEnrichment(_ job: IntakeEnrichmentJob) throws -> Bool {
        try updateClaim(job) { progress, _ in progress.status = .pending }
    }

    public func pendingEnrichmentCountUpdates() -> AsyncValueObservation<Int> {
        ValueObservation.tracking { db in
            try #sql("""
                SELECT count(*) FROM "effectiveIntakes" WHERE "enrichmentStatus" IN ('pending', 'running')
                """, as: Int.self)
                .fetchOne(db) ?? 0
        }
        .values(in: database)
    }

    /// The observed query also depends on the photo table so a late CKAsset wakes the drain.
    public func intakeEnrichmentQueueUpdates() -> AsyncValueObservation<[UUID]> {
        ValueObservation.tracking { db in
            try #sql("""
                SELECT intake."id"
                FROM "effectiveIntakes" AS intake
                LEFT JOIN "intakePhotos" ON intake."photoID" = "intakePhotos"."id"
                WHERE intake."enrichmentStatus" IN ('pending', 'running')
                    AND (intake."photoID" IS NULL OR "intakePhotos"."jpegData" IS NOT NULL)
                ORDER BY intake."occurredAt", intake."id"
                """, as: UUID.self)
                .fetchAll(db)
        }
        .values(in: database)
    }

    public func nextIntakeEnrichmentLeaseExpiry() throws -> Date? {
        try database.read { db in
            let startedAt = try #sql("""
                SELECT MIN("enrichmentStartedAt") FROM "effectiveIntakes"
                WHERE "enrichmentStatus" = 'running'
                """, as: Date?.self)
                .fetchOne(db) ?? nil
            return startedAt?.addingTimeInterval(Self.leaseDuration)
        }
    }

    private static func leaseExpires(for progress: IntakeEnrichmentProgress) -> Date {
        progress.startedAt.map { Date(timeIntervalSince1970: $0 + leaseDuration) } ?? .distantPast
    }

    private static func saveEnrichmentProgress(_ progress: IntakeEnrichmentProgress, for intakeID: UUID, in db: Database) throws {
        guard let id = UUID(uuidString: progress.requestID) else { throw HealthInferenceFailure.invalidResponse }
        try IntakeEnrichmentRun.upsert {
            IntakeEnrichmentRun(id: id, intakeID: intakeID, progress: progress)
        }
        .execute(db)
    }

    private func updateClaim(
        _ job: IntakeEnrichmentJob,
        _ update: @Sendable (inout IntakeEnrichmentProgress, Intake) throws -> Void
    ) throws -> Bool {
        try database.write { db in
            guard let current = try Intake.find(job.intake.id).fetchOne(db),
                  let request = current.enrichmentRequest,
                  request.id == job.intake.enrichmentRequest?.id,
                  request.editRevision == current.editRevision,
                  current.userEditedAt == job.intake.userEditedAt,
                  let requestID = UUID(uuidString: request.id),
                  let run = try IntakeEnrichmentRun.find(requestID).fetchOne(db),
                  run.intakeID == current.id,
                  run.progress.requestID == request.id,
                  run.progress.status == .running,
                  run.progress.claimID == job.claimID else { return false }
            var progress = run.progress
            try update(&progress, current)
            progress.clearClaim()
            try Self.saveEnrichmentProgress(progress, for: current.id, in: db)
            return true
        }
    }
}
