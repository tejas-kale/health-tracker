import Foundation
public import GRDB
import SQLiteData

public enum AppleHealthDataKind: String, Sendable {
    case weight, workout, stateOfMind, steps, height
}

public struct AppleHealthCheckpoint: Sendable {
    public let startDate: Date
    public let anchorData: Data

    public init(startDate: Date, anchorData: Data) {
        self.startDate = startDate
        self.anchorData = anchorData
    }
}

public enum AppleHealthBatch: Sendable {
    case weights([BodyMeasurement])
    case workouts([Movement])
    case statesOfMind([StateOfMind])

    var kind: AppleHealthDataKind {
        switch self {
        case .weights: .weight
        case .workouts: .workout
        case .statesOfMind: .stateOfMind
        }
    }
}

public struct AppleHealthStepTotal: Sendable {
    public let date: Date
    public let count: Int

    public init(date: Date, count: Int) {
        self.date = date
        self.count = count
    }

    func record(calendar: Calendar) -> Movement {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let year = day.year ?? 0
        let month = day.month ?? 0
        let dayOfMonth = day.day ?? 0
        // The account has one HealthKit day total per local calendar day.
        let id = UUID(uuid: (
            0xB8, 0x51, 0x86, 0x30, 0x5C, 0xBC, 0x44, 0x4D,
            0x8E, 0x84, 0x11, 0x72, UInt8(truncatingIfNeeded: year >> 8),
            UInt8(truncatingIfNeeded: year), UInt8(month), UInt8(dayOfMonth)
        ))
        return Movement(
            id: id,
            timestamp: calendar.startOfDay(for: date),
            kind: .steps,
            activity: "Steps",
            steps: count,
            source: .healthkit
        )
    }
}

extension HealthStore {
    public func appleHealthCheckpoint(for kind: AppleHealthDataKind) throws -> AppleHealthCheckpoint? {
        try database.read { db in
            try Row.fetchOne(db, sql: """
                SELECT startDate, anchorData FROM appleHealthImportProgress WHERE kind = ?
                """, arguments: [kind.rawValue])
                .map { AppleHealthCheckpoint(startDate: $0["startDate"], anchorData: $0["anchorData"]) }
        }
    }

    public func applyAppleHealthBatch(
        _ batch: AppleHealthBatch,
        deleting ids: [UUID],
        checkpoint: AppleHealthCheckpoint
    ) throws {
        try database.write { db in
            switch batch {
            case .weights(let weights):
                for weight in weights {
                    guard weight.source == .healthkit, weight.kind == .weight, weight.hkUUID == weight.id,
                          weight.value.isFinite, weight.value > 0 else { throw ImportError.invalidSample }
                    try BodyMeasurement.upsert { weight }.execute(db)
                }
                for id in ids {
                    try BodyMeasurement
                        .where { $0.hkUUID.eq(id) && $0.sourceValue.eq("healthkit") }
                        .delete()
                        .execute(db)
                }
            case .workouts(let workouts):
                for workout in workouts {
                    guard workout.source == .healthkit, workout.kind == .workout,
                          workout.hkUUID == workout.id else { throw ImportError.invalidSample }
                    try Movement.upsert { workout }.execute(db)
                }
                for id in ids {
                    try Movement
                        .where {
                            $0.hkUUID.eq(id) && $0.sourceValue.eq("healthkit") && $0.kindValue.eq("workout")
                        }
                        .delete()
                        .execute(db)
                }
            case .statesOfMind(let states):
                for state in states {
                    guard state.hkUUID == state.id, state.valence.isFinite,
                          (-1...1).contains(state.valence) else { throw ImportError.invalidSample }
                    try StateOfMind.upsert { state }.execute(db)
                }
                for id in ids {
                    try StateOfMind.where { $0.hkUUID.eq(id) }.delete().execute(db)
                }
            }
            try Self.saveCheckpoint(checkpoint, for: batch.kind, in: db)
        }
    }

    public func applyAppleHealthStepTotals(
        _ totals: [AppleHealthStepTotal],
        startDate: Date,
        calendar: Calendar = .current
    ) throws {
        try database.write { db in
            for total in totals {
                let record = total.record(calendar: calendar)
                // Skip unchanged totals so foreground refresh doesn’t send duplicate writes.
                if try Movement.find(record.id).select(\.steps).fetchOne(db) != total.count {
                    try Movement.upsert { record }.execute(db)
                }
            }
            if !totals.isEmpty {
                try Self.saveCheckpoint(
                    AppleHealthCheckpoint(startDate: startDate, anchorData: Data()),
                    for: .steps,
                    in: db
                )
            }
        }
    }

    public func prefillHeightFromAppleHealth(_ centimeters: Double) throws {
        guard centimeters.isFinite, centimeters > 0 else { throw ImportError.invalidSample }
        try database.write { db in
            var settings = try Self.fetchMetricSettings(db)
            guard settings.heightCm == nil else { return }
            settings.heightCm = centimeters
            let updated = settings
            try MetricSettings.upsert { updated }.execute(db)
            try Self.saveCheckpoint(AppleHealthCheckpoint(startDate: .now, anchorData: Data()), for: .height, in: db)
        }
    }

    public func statesOfMind(from start: Date, until end: Date) throws -> [StateOfMind] {
        try database.read { db in
            try StateOfMind
                .where { $0.timestamp.gte(start) && $0.timestamp.lt(end) }
                .order { $0.timestamp.asc() }
                .fetchAll(db)
        }
    }

    public func todayHealthUpdates(for day: DateInterval) -> AsyncValueObservation<TodayHealthSnapshot> {
        ValueObservation.tracking { db in
            let recent = try StateOfMind
                .where { $0.timestamp.gte(day.start) && $0.timestamp.lt(day.end) }
                .order { $0.timestamp.asc() }
                .fetchAll(db)
            return try TodayHealthSnapshot(statesOfMind: recent, movements: Self.fetchMovements(db))
        }
        .values(in: database)
    }

    private static func saveCheckpoint(
        _ value: AppleHealthCheckpoint,
        for kind: AppleHealthDataKind,
        in db: Database
    ) throws {
        try db.execute(sql: """
            INSERT INTO appleHealthImportProgress (kind, startDate, anchorData)
            VALUES (?, ?, ?)
            ON CONFLICT(kind) DO UPDATE SET startDate = excluded.startDate, anchorData = excluded.anchorData
            """, arguments: [kind.rawValue, value.startDate, value.anchorData])
    }

    private enum ImportError: Error {
        case invalidSample
    }
}

public struct TodayHealthSnapshot: Sendable {
    public let statesOfMind: [StateOfMind]
    public let movements: [Movement]
}

extension DatabaseMigrator {
    mutating func registerAppleHealthMigration() {
        registerMigration("createAppleHealthImport") { db in
            try db.execute(sql: """
                CREATE TABLE "stateOfMind" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "timestamp" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "kind" INTEGER NOT NULL DEFAULT 0,
                    "valence" REAL NOT NULL DEFAULT 0,
                    "classification" INTEGER NOT NULL DEFAULT 0,
                    "labelValues" TEXT NOT NULL DEFAULT '',
                    "associationValues" TEXT NOT NULL DEFAULT '',
                    "sourceValue" TEXT NOT NULL DEFAULT 'healthkit',
                    "hkUUID" TEXT NOT NULL DEFAULT ''
                ) STRICT;
                CREATE INDEX "stateOfMind_timestamp" ON "stateOfMind" ("timestamp");
                CREATE INDEX "stateOfMind_hkUUID" ON "stateOfMind" ("hkUUID");

                CREATE TABLE "appleHealthImportProgress" (
                    "kind" TEXT PRIMARY KEY NOT NULL,
                    "startDate" TEXT NOT NULL,
                    "anchorData" BLOB NOT NULL
                ) STRICT;
                """)
        }
    }
}
