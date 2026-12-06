import Foundation
import SQLiteData

public enum HealthRecordSource: String, Sendable {
    case manual, healthkit
}

public enum BodyMeasurementKind: String, CaseIterable, Identifiable, Sendable {
    case weight, waist

    public var id: Self { self }

    public var title: String {
        switch self {
        case .weight: "Weight"
        case .waist: "Waist Circumference"
        }
    }
}

public enum MeasurementUnit: String, CaseIterable, Identifiable, Sendable {
    case metric, imperial

    public var id: Self { self }
    public var title: String { rawValue.capitalized }

    public func symbol(for kind: BodyMeasurementKind) -> String {
        switch (self, kind) {
        case (.metric, .weight): "kg"
        case (.metric, .waist): "cm"
        case (.imperial, .weight): "lb"
        case (.imperial, .waist): "in"
        }
    }

    public func displayValue(_ metricValue: Double, for kind: BodyMeasurementKind) -> Double {
        metricValue / metricValuePerUnit(for: kind)
    }

    public func metricValue(_ displayValue: Double, for kind: BodyMeasurementKind) -> Double {
        displayValue * metricValuePerUnit(for: kind)
    }

    private func metricValuePerUnit(for kind: BodyMeasurementKind) -> Double {
        switch (self, kind) {
        case (.metric, _): 1
        case (.imperial, .weight): 0.45359237
        case (.imperial, .waist): 2.54
        }
    }
}

@Table("bodyMeasurements")
public struct BodyMeasurement: Identifiable, Sendable {
    public let id: UUID
    public var timestamp: Date
    public var kindValue: String
    public var value: Double
    public var sourceValue: String
    public var hkUUID: UUID?

    public var kind: BodyMeasurementKind? { BodyMeasurementKind(rawValue: kindValue) }
    public var source: HealthRecordSource? { HealthRecordSource(rawValue: sourceValue) }

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        kind: BodyMeasurementKind,
        value: Double,
        source: HealthRecordSource = .manual,
        hkUUID: UUID? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kindValue = kind.rawValue
        self.value = value
        self.sourceValue = source.rawValue
        self.hkUUID = hkUUID
    }
}

public enum MovementKind: String, Sendable {
    case workout, steps
}

@Table("movements")
public struct Movement: Identifiable, Sendable {
    public let id: UUID
    public var timestamp: Date
    public var kindValue: String
    public var activity: String
    public var durationSeconds: Double?
    public var distanceMeters: Double?
    public var steps: Int?
    public var note: String?
    public var sourceValue: String
    public var hkUUID: UUID?

    public var kind: MovementKind? { MovementKind(rawValue: kindValue) }
    public var source: HealthRecordSource? { HealthRecordSource(rawValue: sourceValue) }

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        kind: MovementKind = .workout,
        activity: String,
        durationSeconds: Double? = nil,
        distanceMeters: Double? = nil,
        steps: Int? = nil,
        note: String? = nil,
        source: HealthRecordSource = .manual,
        hkUUID: UUID? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kindValue = kind.rawValue
        self.activity = activity
        self.durationSeconds = durationSeconds
        self.distanceMeters = distanceMeters
        self.steps = steps
        self.note = note
        self.sourceValue = source.rawValue
        self.hkUUID = hkUUID
    }
}

@Table("metricSettings")
public struct MetricSettings: Sendable {
    public static let singletonID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2))

    public let id: UUID
    public var heightCm: Double?
    public var unitValue: String
    public var dailyStepTarget: Int
    public var weeklyWorkoutTarget: Int

    public var unit: MeasurementUnit {
        get { MeasurementUnit(rawValue: unitValue) ?? .metric }
        set { unitValue = newValue.rawValue }
    }

    public init(
        heightCm: Double? = nil,
        unit: MeasurementUnit = .metric,
        dailyStepTarget: Int = 8_000,
        weeklyWorkoutTarget: Int = 3
    ) {
        self.id = Self.singletonID
        self.heightCm = heightCm
        self.unitValue = unit.rawValue
        self.dailyStepTarget = dailyStepTarget
        self.weeklyWorkoutTarget = weeklyWorkoutTarget
    }

    public static let waistToHeightReference = 0.50

    public func waistToHeightRatio(waistCm: Double) -> Double? {
        guard let heightCm, heightCm.isFinite, heightCm > 0,
              waistCm.isFinite, waistCm > 0 else { return nil }
        return waistCm / heightCm
    }
}

public struct WeightTrendPoint: Identifiable, Sendable {
    public var id: Date { timestamp }
    public let timestamp: Date
    public let kilograms: Double
}

public struct MovementSummary: Sendable {
    public let todaySteps: Int?
    public let weeklyWorkoutCount: Int
}

public struct HealthMetricsSnapshot: Sendable {
    public let settings: MetricSettings
    public let measurements: [BodyMeasurement]
    public let weightTrend: [WeightTrendPoint]
    public let movements: [Movement]

    public func movementSummary(on date: Date = .now, calendar: Calendar = .current) -> MovementSummary {
        let stepTotal = movements.first {
            $0.kind == .steps && calendar.isDate($0.timestamp, inSameDayAs: date)
        }?.steps
        var weekCalendar = calendar
        weekCalendar.firstWeekday = 2
        let week = weekCalendar.dateInterval(of: .weekOfYear, for: date)
        let workouts = week.map { week in
            movements.count {
                $0.kind == .workout && $0.timestamp >= week.start && $0.timestamp < week.end
            }
        } ?? 0
        return MovementSummary(todaySteps: stepTotal, weeklyWorkoutCount: workouts)
    }
}
