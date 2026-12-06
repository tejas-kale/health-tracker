import Foundation
import HealthTrackerCore
import Testing

@Test func weightTrendAveragesMeasurementsFromSevenCalendarDays() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let calendar = Calendar.current
    let today = try #require(calendar.date(bySettingHour: 12, minute: 0, second: 0, of: .now))

    for (daysAgo, kg) in [(7, 100.0), (6, 90.0), (3, 80.0), (0, 70.0)] {
        let timestamp = try #require(calendar.date(byAdding: .day, value: -daysAgo, to: today))
        try store.saveBodyMeasurement(BodyMeasurement(timestamp: timestamp, kind: .weight, value: kg))
    }

    let trend = try store.weightTrend()
    #expect(trend.map(\.kilograms) == [100, 95, 90, 80])
}

@Test func waistRatioUsesTheSavedMetricHeight() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))

    #expect(try store.metricSettings().waistToHeightRatio(waistCm: 90) == nil)
    try store.saveMetricSettings(MetricSettings(heightCm: 180, unit: .imperial))

    let settings = try store.metricSettings()
    #expect(settings.unit == .imperial)
    #expect(settings.waistToHeightRatio(waistCm: 90) == 0.50)
}

@Test func imperialMeasurementsUseTheStandardConversionFactors() {
    let units = MeasurementUnit.imperial
    #expect(abs(units.metricValue(100, for: .weight) - 45.359237) < 0.000001)
    #expect(abs(units.displayValue(10, for: .weight) - 22.0462262) < 0.000001)
    #expect(abs(units.metricValue(35, for: .waist) - 88.9) < 0.000001)
    #expect(abs(units.displayValue(91.44, for: .waist) - 36) < 0.000001)
}
