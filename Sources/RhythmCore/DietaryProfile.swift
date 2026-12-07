import Foundation
public import GRDB
import SQLiteData

@Table("dietaryProfiles")
public struct DietaryProfile: Sendable, Identifiable {
    public static let defaultText = "Egg-free vegetarian, with Maharashtrian and Berlin staples."
    static let singletonID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 4))

    public let id: UUID
    public var text: String
}

extension HealthStore {
    static func registerDietaryProfileMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createDietaryProfile") { db in
            try db.execute(sql: """
                CREATE TABLE "dietaryProfiles" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "text" TEXT NOT NULL DEFAULT ''
                ) STRICT
                """)
        }
    }

    public func dietaryProfile() throws -> DietaryProfile {
        try database.read(Self.fetchDietaryProfile)
    }

    public func dietaryProfileUpdates() -> AsyncValueObservation<DietaryProfile> {
        ValueObservation.tracking(Self.fetchDietaryProfile).values(in: database)
    }

    public func saveDietaryProfile(text: String) throws {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        try database.write { db in
            try DietaryProfile.upsert {
                DietaryProfile(id: DietaryProfile.singletonID, text: value)
            }
            .execute(db)
        }
    }

    private static func fetchDietaryProfile(_ db: Database) throws -> DietaryProfile {
        try DietaryProfile.find(DietaryProfile.singletonID).fetchOne(db)
            ?? DietaryProfile(id: DietaryProfile.singletonID, text: DietaryProfile.defaultText)
    }
}
