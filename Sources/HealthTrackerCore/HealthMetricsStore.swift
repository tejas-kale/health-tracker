import Foundation
public import GRDB
import SQLiteData

extension HealthStore {
    public func metricSettings() throws -> MetricSettings {
        try database.read(Self.fetchMetricSettings)
    }

    public func saveMetricSettings(_ settings: MetricSettings) throws {
        if let height = settings.heightCm, !height.isFinite || height <= 0 {
            throw MetricsError.invalidHeight
        }
        guard settings.dailyStepTarget > 0, settings.weeklyWorkoutTarget > 0 else {
            throw MetricsError.invalidTarget
        }

        try database.write { db in
            try MetricSettings.upsert { settings }.execute(db)
        }
    }

    public func saveBodyMeasurement(_ measurement: BodyMeasurement) throws {
        guard measurement.value.isFinite, measurement.value > 0 else {
            throw MetricsError.invalidMeasurement
        }
        try database.write { db in
            try BodyMeasurement.upsert { measurement }.execute(db)
        }
    }

    public func saveMovement(_ movement: Movement) throws {
        try database.write { db in
            try Movement.upsert { movement }.execute(db)
        }
    }

    public func bodyMeasurements() throws -> [BodyMeasurement] {
        try database.read(Self.fetchMeasurements)
    }

    public func movements() throws -> [Movement] {
        try database.read(Self.fetchMovements)
    }

    public func weightTrend() throws -> [WeightTrendPoint] {
        try database.read(Self.fetchWeightTrend)
    }

    public func healthMetrics() throws -> HealthMetricsSnapshot {
        try database.read(Self.fetchHealthMetrics)
    }

    public func healthMetricsUpdates() -> AsyncValueObservation<HealthMetricsSnapshot> {
        ValueObservation.tracking(Self.fetchHealthMetrics).values(in: database)
    }

    private static func fetchHealthMetrics(_ db: Database) throws -> HealthMetricsSnapshot {
        try HealthMetricsSnapshot(
            settings: fetchMetricSettings(db),
            measurements: fetchMeasurements(db),
            weightTrend: fetchWeightTrend(db),
            movements: fetchMovements(db)
        )
    }

    static func fetchMetricSettings(_ db: Database) throws -> MetricSettings {
        try MetricSettings.find(MetricSettings.singletonID).fetchOne(db) ?? MetricSettings()
    }

    private static func fetchMeasurements(_ db: Database) throws -> [BodyMeasurement] {
        try BodyMeasurement.order { $0.timestamp.desc() }.fetchAll(db)
    }

    static func fetchMovements(_ db: Database) throws -> [Movement] {
        let movements = try Movement.order { ($0.timestamp.desc(), $0.id.asc()) }.fetchAll(db)
        return Movement.resolvingAppleHealthWorkouts(in: movements)
    }

    private static func fetchWeightTrend(_ db: Database) throws -> [WeightTrendPoint] {
        try Row.fetchAll(db, sql: """
            WITH readings AS (
                SELECT id, timestamp, value, sourceValue,
                    date(timestamp, 'localtime') AS day
                FROM bodyMeasurements
                WHERE kindValue = 'weight'
            ), ranked AS (
                SELECT timestamp, value, day, ROW_NUMBER() OVER (
                    PARTITION BY day
                    ORDER BY CASE sourceValue WHEN 'manual' THEN 0 ELSE 1 END,
                        CASE WHEN sourceValue = 'manual' THEN timestamp END DESC,
                        CASE WHEN sourceValue = 'healthkit' THEN timestamp END ASC,
                        id
                ) AS priority
                FROM readings
            )
            SELECT timestamp, AVG(value) OVER (
                ORDER BY julianday(day)
                RANGE BETWEEN 6 PRECEDING AND CURRENT ROW
            ) AS kilograms
            FROM ranked
            WHERE priority = 1
            ORDER BY day
            """)
        .map { row in
            WeightTrendPoint(timestamp: row["timestamp"], kilograms: row["kilograms"])
        }
    }

    enum MetricsError: LocalizedError {
        case invalidHeight
        case invalidMeasurement
        case invalidTarget

        var errorDescription: String? {
            switch self {
            case .invalidHeight: "Enter a height greater than zero."
            case .invalidMeasurement: "Enter a measurement greater than zero."
            case .invalidTarget: "Enter Movement targets greater than zero."
            }
        }
    }
}
