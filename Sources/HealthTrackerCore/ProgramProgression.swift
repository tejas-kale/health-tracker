import Foundation
public import GRDB
import SQLiteData

@Table("phaseTransitions")
public struct PhaseTransition: Identifiable, Sendable {
    public let id: UUID
    public let occurredAt: Date
    public let phase: Int

    public static func phase(at date: Date, in orderedTransitions: [PhaseTransition]) -> Int {
        orderedTransitions.last { $0.occurredAt <= date }?.phase ?? 0
    }
}

extension Program {
    public var advanceTitle: String {
        phase == 4 ? "Enter Maintenance" : "Advance to Phase \(phase + 1)"
    }

    public func isReadyToAdvance(on date: Date, calendar: Calendar = .current) -> Bool {
        guard !isInMaintenance, phaseDay(on: date, calendar: calendar) >= 8 else { return false }
        return calendar.startOfDay(for: date) >= (deferredUntil ?? .distantPast)
    }

    public func focusHabit(on date: Date) -> Habit? {
        guard isInMaintenance, let focusUntil, date < focusUntil else { return nil }
        return focus
    }
}

extension HealthStore {
    static func registerProgressionMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("recordProgramPhaseTransitions") { db in
            try db.execute(sql: """
                ALTER TABLE "programs" ADD COLUMN "deferredUntil" TEXT;
                ALTER TABLE "programs" ADD COLUMN "focus" INTEGER;
                ALTER TABLE "programs" ADD COLUMN "focusUntil" TEXT;
                CREATE TABLE "phaseTransitions" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "occurredAt" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "phase" INTEGER NOT NULL DEFAULT 1
                ) STRICT;
                CREATE INDEX "phaseTransitions_occurredAt" ON "phaseTransitions" ("occurredAt");
                INSERT INTO "phaseTransitions" ("id", "occurredAt", "phase")
                SELECT "id", "phaseStartedAt", "phase" FROM "programs";
                """)
        }
    }

    public func phaseTransitions() throws -> [PhaseTransition] {
        try database.read(Self.fetchPhaseTransitions)
    }

    public func phaseTransitionUpdates() -> AsyncValueObservation<[PhaseTransition]> {
        ValueObservation.tracking(Self.fetchPhaseTransitions).values(in: database)
    }

    private static func fetchPhaseTransitions(_ db: Database) throws -> [PhaseTransition] {
        try PhaseTransition.order { ($0.occurredAt, $0.id) }.fetchAll(db)
    }

    public func phase(at date: Date) throws -> Int? {
        try database.read { db in
            try PhaseTransition.where { $0.occurredAt <= date }
                .order { ($0.occurredAt.desc(), $0.id.desc()) }
                .fetchOne(db)?.phase
        }
    }

    public func phase(on date: Date, calendar: Calendar = .current) throws -> Int? {
        let start = calendar.startOfDay(for: date)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
        return try database.read { db in
            try PhaseTransition.where { $0.occurredAt < end }
                .order { ($0.occurredAt.desc(), $0.id.desc()) }
                .fetchOne(db)?.phase
        }
    }

    public func advancePhase(on date: Date = Date(), from expectedPhase: Int? = nil) throws {
        try database.write { db in
            var program = try Self.fetchProgram(db)
            guard !program.isInMaintenance, date >= program.phaseStartedAt else { return }
            if let expectedPhase, program.phase != expectedPhase { return }
            program.phase += 1
            program.phaseStartedAt = date
            program.deferredUntil = nil
            try Program.upsert { program }.execute(db)
            try Self.recordTransition(of: program, in: db)
        }
    }

    public func holdPhase(on date: Date = Date(), calendar: Calendar = .current) throws {
        let today = calendar.startOfDay(for: date)
        guard let nextWeek = calendar.date(byAdding: .day, value: 7, to: today) else { return }
        try database.write { db in
            let program = try Self.fetchProgram(db)
            guard program.isReadyToAdvance(on: date, calendar: calendar) else { return }
            try Program.find(program.id).update { $0.deferredUntil = #bind(nextWeek) }.execute(db)
        }
    }

    public func resetProgram(on date: Date = Date()) throws {
        try database.write { db in
            var program = try Self.fetchProgram(db)
            guard program.isInMaintenance, date >= program.phaseStartedAt else { return }
            program.phase = 1
            program.startedAt = date
            program.phaseStartedAt = date
            program.deferredUntil = nil
            program.focus = nil
            program.focusUntil = nil
            try Program.upsert { program }.execute(db)
            try Self.recordTransition(of: program, in: db)
        }
    }

    public func startFocusWeek(
        _ habit: Habit,
        on date: Date = Date(),
        calendar: Calendar = .current
    ) throws {
        guard let end = calendar.date(byAdding: .day, value: 7, to: date) else { return }
        try database.write { db in
            let program = try Self.fetchProgram(db)
            guard program.isInMaintenance else { return }
            try Program.find(program.id).update {
                $0.focus = #bind(habit, as: Habit?.RawRepresentation.self)
                $0.focusUntil = #bind(end)
            }
            .execute(db)
        }
    }

    private static func recordTransition(of program: Program, in db: Database) throws {
        try PhaseTransition.insert {
            PhaseTransition(id: UUID(), occurredAt: program.phaseStartedAt, phase: program.phase)
        }
        .execute(db)
    }
}
