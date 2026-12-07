import Foundation
public import GRDB
import SQLiteData

@Table("savedDishes")
public struct SavedDish: Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let nameKey: String
    @Column(as: IntakeKind.RawRepresentation.self)
    public let kind: IntakeKind
    public let liquidSugar: Bool
    public let wholeFood: Bool?
    public let fermentedServing: Bool
    public let breaksFast: Bool
    @Column(as: [String].JSONRepresentation.self)
    public let plantSpecies: [String]
    public let lastUsedAt: Date

    init(intake: Intake, name: String, now: Date) {
        nameKey = Self.matchKey(for: name)
        id = deterministicUUID(for: "health-tracker:dish:\(nameKey)")
        self.name = name
        kind = intake.kind
        liquidSugar = intake.liquidSugar
        wholeFood = intake.wholeFood
        fermentedServing = intake.fermentedServing
        breaksFast = intake.breaksFast
        plantSpecies = intake.plantSpecies
        lastUsedAt = now
    }

    public func intake(at date: Date) -> Intake {
        Intake(
            kind: kind,
            occurredAt: date,
            label: name,
            liquidSugar: liquidSugar,
            wholeFood: wholeFood,
            fermentedServing: fermentedServing,
            breaksFast: breaksFast,
            plantSpecies: plantSpecies
        )
    }

    static func matchKey(for name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCanonicalMapping
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
    }
}

extension HealthStore {
    static func registerSavedDishMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createSavedDishes") { db in
            try db.execute(sql: """
                CREATE TABLE "savedDishes" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "name" TEXT NOT NULL DEFAULT '',
                    "nameKey" TEXT NOT NULL DEFAULT '',
                    "kind" TEXT NOT NULL DEFAULT 'meal',
                    "liquidSugar" INTEGER NOT NULL DEFAULT 0,
                    "wholeFood" INTEGER,
                    "fermentedServing" INTEGER NOT NULL DEFAULT 0,
                    "breaksFast" INTEGER NOT NULL DEFAULT 1,
                    "plantSpecies" TEXT NOT NULL DEFAULT '[]',
                    "lastUsedAt" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
                ) STRICT;
                CREATE INDEX "savedDishes_nameKey" ON "savedDishes" ("nameKey");
                CREATE INDEX "savedDishes_lastUsedAt" ON "savedDishes" ("lastUsedAt");
                """)
        }
    }

    public func savedDish(matching input: String) throws -> SavedDish? {
        let key = SavedDish.matchKey(for: input)
        guard !key.isEmpty else { return nil }
        return try database.read { db in
            try SavedDish.where { $0.nameKey.eq(key) }.order { $0.lastUsedAt.desc() }.fetchOne(db)
        }
    }

    public func recentSavedDishes(limit: Int = 3) throws -> [SavedDish] {
        try database.read { db in
            try SavedDish.order { ($0.lastUsedAt.desc(), $0.id) }.limit(max(0, limit)).fetchAll(db)
        }
    }

    public func savedDishPlantUpdates() -> AsyncValueObservation<[String]> {
        ValueObservation.tracking { db in
            try SavedDish.order { $0.lastUsedAt.desc() }
                .select(\.plantSpecies)
                .fetchAll(db)
                .flatMap { $0 }
        }
        .values(in: database)
    }
}
