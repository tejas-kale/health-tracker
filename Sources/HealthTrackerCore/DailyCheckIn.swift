import CryptoKit
import Foundation
import GRDB
import SQLiteData

public enum AdherenceState: String, CaseIterable, Codable, Hashable, Sendable {
    case onTarget, slip, unlogged

    public var title: String {
        switch self {
        case .onTarget: "On-Target"
        case .slip: "Slip"
        case .unlogged: "Unlogged"
        }
    }
}

public enum Cravings: String, CaseIterable, Codable, Hashable, Sendable {
    case calm, noticeable, strong

    public var title: String { rawValue.capitalized }
}

@Table("dailyCheckIns")
public struct DailyCheckIn: Identifiable, Sendable {
    public let id: UUID
    public let day: Date
    let dayKey: String
    @Column(as: [Habit: AdherenceState].JSONRepresentation.self)
    public var states: [Habit: AdherenceState]
    @Column(as: Cravings?.RawRepresentation.self)
    public var cravings: Cravings?
    public var reflection: String?
    public var fastingStartedAt: Date?
    public var fastingEndedAt: Date?

    public init(
        day: Date,
        states: [Habit: AdherenceState] = [:],
        cravings: Cravings? = nil,
        reflection: String? = nil,
        fastingStartedAt: Date? = nil,
        fastingEndedAt: Date? = nil,
        calendar: Calendar = .current
    ) {
        self.day = calendar.startOfDay(for: day)
        dayKey = Self.key(for: day, calendar: calendar)
        id = Self.identifier(for: dayKey)
        self.states = states
        self.cravings = cravings
        self.reflection = reflection
        self.fastingStartedAt = fastingStartedAt
        self.fastingEndedAt = fastingEndedAt
    }

    static func key(for date: Date, calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let components = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    private static func identifier(for key: String) -> UUID {
        // Devices editing the same calendar day use the same synced record.
        var digest = Array(SHA256.hash(data: Data("HealthTracker.DailyCheckIn.\(key)".utf8)).prefix(16))
        digest[6] = (digest[6] & 0x0F) | 0x80
        digest[8] = (digest[8] & 0x3F) | 0x80
        return UUID(uuid: (
            digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
            digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]
        ))
    }
}

extension HealthStore {
    static func registerDailyCheckInMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createDailyCheckIns") { db in
            try db.execute(sql: """
                CREATE TABLE "dailyCheckIns" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "day" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "dayKey" TEXT NOT NULL DEFAULT '',
                    "states" TEXT NOT NULL DEFAULT '[]',
                    "cravings" TEXT,
                    "reflection" TEXT,
                    "fastingStartedAt" TEXT,
                    "fastingEndedAt" TEXT
                ) STRICT;
                CREATE INDEX "dailyCheckIns_dayKey" ON "dailyCheckIns" ("dayKey");
                """)
        }
    }

    public func dailyCheckIn(on date: Date, calendar: Calendar = .current) throws -> DailyCheckIn? {
        let key = DailyCheckIn.key(for: date, calendar: calendar)
        return try database.read { db in
            try DailyCheckIn.where { $0.dayKey.eq(key) }.fetchOne(db)
        }
    }

    public func dailyCheckIns(in interval: DateInterval, calendar: Calendar = .current) throws -> [DailyCheckIn] {
        guard interval.duration > 0 else { return [] }
        return try database.read { try Self.fetchDailyCheckIns(in: interval, calendar: calendar, db: $0) }
    }

    public func saveDailyCheckIn(_ checkIn: DailyCheckIn, calendar: Calendar = .current) throws {
        switch (checkIn.fastingStartedAt, checkIn.fastingEndedAt) {
        case (nil, nil): break
        case (let start?, let end?) where start < end && DailyCheckIn.key(for: end, calendar: calendar) == checkIn.dayKey:
            break
        default: throw DailyCheckInError.invalidFastingWindow
        }
        try database.write { db in
            try DailyCheckIn.upsert { checkIn }.execute(db)
        }
    }

    static func fetchDailyCheckIns(in interval: DateInterval, calendar: Calendar, db: Database) throws -> [DailyCheckIn] {
        let start = DailyCheckIn.key(for: interval.start, calendar: calendar)
        let lastIncluded = calendar.startOfDay(for: interval.end) == interval.end
            ? interval.end.addingTimeInterval(-1) : interval.end
        let end = DailyCheckIn.key(for: lastIncluded, calendar: calendar)
        return try DailyCheckIn.where { $0.dayKey >= start && $0.dayKey <= end }
            .order { $0.dayKey }.fetchAll(db)
    }
}

public enum DailyCheckInError: LocalizedError, Sendable {
    case invalidFastingWindow

    public var errorDescription: String? {
        "The fast must end on the check-in date after it starts."
    }
}
