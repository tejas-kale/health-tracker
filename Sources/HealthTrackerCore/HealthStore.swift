import Foundation
public import GRDB
import SQLiteData

public final class HealthStore: Sendable {
    public let database: any DatabaseWriter
    public let databaseURL: URL
    public let syncEngine: SyncEngine?
    public let cloudKitSetupFailed: Bool

    public init(databaseURL: URL, cloudKitContainer: String? = nil) throws {
        self.databaseURL = databaseURL
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var configuration = Configuration()
        configuration.prepareDatabase(Self.preparePlantSpeciesQueries)
        let database = try DatabasePool(path: databaseURL.path, configuration: configuration)
        self.database = database

        var migrator = DatabaseMigrator()
        migrator.registerMigration("createProgram") { db in
            try db.execute(sql: """
                CREATE TABLE "programs" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "phase" INTEGER NOT NULL DEFAULT 1,
                    "startedAt" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "phaseStartedAt" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
                ) STRICT
                """)
            let now = Date()
            try #sql("""
                INSERT INTO "programs" ("id", "phase", "startedAt", "phaseStartedAt")
                VALUES (\(Program.singletonID), 1, \(now), \(now))
                """)
                .execute(db)
        }
        migrator.registerHealthMetricsMigration()
        Self.registerProgressionMigration(in: &migrator)
        Self.registerIntakeMigration(in: &migrator)
        Self.registerPlantSpeciesMigration(in: &migrator)
        Self.registerDailyCheckInMigration(in: &migrator)
        migrator.registerAppleHealthMigration()
        Self.registerWeeklyReviewMigration(in: &migrator)
        Self.registerIntakePhotoMigration(in: &migrator)
        Self.registerSavedDishMigration(in: &migrator)
        Self.registerDietaryProfileMigration(in: &migrator)
        Self.registerIntakeEnrichmentMigration(in: &migrator)
        Self.registerEffectiveIntakeMigration(in: &migrator)
        try migrator.migrate(database)

        if let cloudKitContainer {
            do {
                syncEngine = try SyncEngine(
                    for: database,
                    // Use a CKRecord.parent reference for the child, in the Intake's private zone.
                    tables: IntakeEnrichmentRun.self,
                    privateTables: Program.self,
                    BodyMeasurement.self, Movement.self, MetricSettings.self,
                    PhaseTransition.self, Intake.self, PlantSpeciesEdit.self, DailyCheckIn.self,
                    StateOfMind.self, WeeklyReview.self,
                    IntakePhoto.self, SavedDish.self, DietaryProfile.self,
                    containerIdentifier: cloudKitContainer,
                    startImmediately: false
                )
                cloudKitSetupFailed = false
            } catch {
                syncEngine = nil
                cloudKitSetupFailed = true
            }
        } else {
            syncEngine = nil
            cloudKitSetupFailed = false
        }
    }

    public func program() throws -> Program {
        try database.read(Self.fetchProgram)
    }

    public func programUpdates() -> AsyncValueObservation<Program> {
        ValueObservation.tracking(Self.fetchProgram).values(in: database)
    }

    static func fetchProgram(_ db: Database) throws -> Program {
        guard let program = try Program.find(Program.singletonID).fetchOne(db) else {
            throw StoreError.missingProgram
        }
        return program
    }

    private enum StoreError: Error {
        case missingProgram
    }
}
