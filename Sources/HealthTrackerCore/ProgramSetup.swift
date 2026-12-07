import Foundation
import GRDB
import SQLiteData

public struct ProgramStartConfiguration: Sendable {
    public let program: Program
    public let canEditStartDate: Bool
}

public enum ProgramSetupError: LocalizedError, Sendable {
    case programHasProgressed

    public var errorDescription: String? {
        "The initial start date can only be changed before advancing the Program."
    }
}

extension HealthStore {
    public func programStartConfiguration() throws -> ProgramStartConfiguration {
        try database.read { db in
            let program = try Self.fetchProgram(db)
            return try ProgramStartConfiguration(program: program, canEditStartDate: Self.canEditStartDate(of: program, in: db))
        }
    }

    public func setInitialProgramStart(_ date: Date, calendar: Calendar = .current) throws {
        let day = calendar.startOfDay(for: date)
        try database.write { db in
            let program = try Self.fetchProgram(db)
            guard try Self.canEditStartDate(of: program, in: db) else { throw ProgramSetupError.programHasProgressed }
            try Program.find(program.id).update {
                $0.startedAt = #bind(day)
                $0.phaseStartedAt = #bind(day)
            }.execute(db)
            try PhaseTransition.find(program.id).update {
                $0.occurredAt = #bind(day)
            }.execute(db)
        }
    }

    private static func canEditStartDate(of program: Program, in db: Database) throws -> Bool {
        guard program.phase == 1 else { return false }
        let transitions = try PhaseTransition.limit(2).fetchAll(db)
        return transitions.count == 1 && transitions.first?.id == program.id
    }
}
