import Foundation
public import GRDB
import SQLiteData

public enum EnrichmentStatus: String, Codable, Hashable, Sendable {
    case none, pending, running, needsReview, confirmed, failed
}

@Table("intakePhotos")
public struct IntakePhoto: Sendable, Identifiable {
    public let id: UUID
    public let intakeID: UUID
    public let jpegData: Data?
}

extension HealthStore {
    static func registerIntakePhotoMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("addIntakePhotosAndEnrichment") { db in
            try db.execute(sql: """
                ALTER TABLE "intakes" ADD COLUMN "photoID" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "captureText" TEXT;
                ALTER TABLE "intakes" ADD COLUMN "enrichmentStatus" TEXT NOT NULL DEFAULT 'none';
                ALTER TABLE "intakes" ADD COLUMN "userEditedAt" TEXT;
                CREATE TABLE "intakePhotos" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "intakeID" TEXT NOT NULL REFERENCES "intakes"("id") ON DELETE CASCADE,
                    "jpegData" BLOB
                ) STRICT;
                CREATE INDEX "intakePhotos_intakeID" ON "intakePhotos" ("intakeID");
                """)
        }
    }

    public func intakePhoto(id: UUID) throws -> IntakePhoto? {
        try database.read { try IntakePhoto.find(id).fetchOne($0) }
    }

    public func intakePhotoUpdates(id: UUID) -> AsyncValueObservation<IntakePhoto?> {
        ValueObservation.tracking { try IntakePhoto.find(id).fetchOne($0) }.values(in: database)
    }
}
