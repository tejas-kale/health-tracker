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
        slipContext: String? = nil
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
    }

    public var title: String { label.isEmpty ? kind.title : label }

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
        try database.read { try Self.fetchIntakes(in: interval, db: $0) }
    }

    public func intakeUpdates(in interval: DateInterval) -> AsyncValueObservation<[Intake]> {
        ValueObservation.tracking { try Self.fetchIntakes(in: interval, db: $0) }.values(in: database)
    }

    public func saveIntake(_ intake: Intake) throws {
        try database.write { db in
            try Intake.upsert { intake }.execute(db)
        }
    }

    public func deleteIntake(id: UUID) throws {
        try database.write { db in
            try Intake.find(id).delete().execute(db)
        }
    }

    private static func fetchIntakes(in interval: DateInterval, db: Database) throws -> [Intake] {
        try Intake
            .where { $0.occurredAt >= interval.start && $0.occurredAt < interval.end }
            .order { ($0.occurredAt, $0.id) }
            .fetchAll(db)
    }
}
