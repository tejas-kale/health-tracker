import Foundation
import HealthTrackerCore
import Testing

@Test func replayingAHealthKitSampleKeepsOneRecordAndDeletionPreservesManualRecords() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let importedID = UUID()
    let imported = BodyMeasurement(
        id: importedID, timestamp: .now, kind: .weight, value: 71,
        source: .healthkit, hkUUID: importedID
    )
    let manual = BodyMeasurement(timestamp: .now, kind: .weight, value: 72)
    let first = AppleHealthCheckpoint(startDate: .now, anchorData: Data([1]))
    let second = AppleHealthCheckpoint(startDate: first.startDate, anchorData: Data([2]))

    try store.saveBodyMeasurement(manual)
    try store.applyAppleHealthBatch(.weights([imported]), deleting: [], checkpoint: first)
    try store.applyAppleHealthBatch(.weights([imported]), deleting: [], checkpoint: first)
    #expect(try store.bodyMeasurements().count == 2)

    try store.applyAppleHealthBatch(.weights([]), deleting: [importedID, manual.id], checkpoint: second)
    #expect(try store.bodyMeasurements().map(\.id) == [manual.id])
    #expect(try store.appleHealthCheckpoint(for: .weight)?.anchorData == second.anchorData)
}

@Test func aFailedHealthKitBatchCanRetryFromTheLastSuccessfulAnchor() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let id = UUID()
    let good = BodyMeasurement(id: id, timestamp: .now, kind: .weight, value: 71, source: .healthkit, hkUUID: id)
    let invalid = BodyMeasurement(timestamp: .now, kind: .weight, value: 72)
    let initial = AppleHealthCheckpoint(startDate: .now, anchorData: Data([1]))
    let next = AppleHealthCheckpoint(startDate: initial.startDate, anchorData: Data([2]))
    try store.applyAppleHealthBatch(.weights([]), deleting: [], checkpoint: initial)

    #expect(throws: (any Error).self) {
        try store.applyAppleHealthBatch(.weights([good, invalid]), deleting: [], checkpoint: next)
    }
    #expect(try store.bodyMeasurements().isEmpty)
    #expect(try store.appleHealthCheckpoint(for: .weight)?.anchorData == initial.anchorData)

    try store.applyAppleHealthBatch(.weights([good]), deleting: [], checkpoint: next)
    #expect(try store.bodyMeasurements().map(\.id) == [good.id])
    #expect(try store.appleHealthCheckpoint(for: .weight)?.anchorData == next.anchorData)
}

@Test func sameDayWeightPrefersManualAndThenTheEarliestAppleHealthReading() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let midnight = Calendar.current.startOfDay(for: .now)
    let morningID = UUID()
    let afternoonID = UUID()
    let morning = BodyMeasurement(
        id: morningID, timestamp: midnight.addingTimeInterval(8 * 3_600), kind: .weight,
        value: 72, source: .healthkit, hkUUID: morningID
    )
    let afternoon = BodyMeasurement(
        id: afternoonID, timestamp: midnight.addingTimeInterval(16 * 3_600), kind: .weight,
        value: 73, source: .healthkit, hkUUID: afternoonID
    )
    let anchor = AppleHealthCheckpoint(startDate: midnight, anchorData: Data([1]))
    try store.applyAppleHealthBatch(.weights([afternoon, morning]), deleting: [], checkpoint: anchor)
    #expect(try store.weightTrend().map(\.kilograms) == [72])

    let noon = BodyMeasurement(timestamp: midnight.addingTimeInterval(12 * 3_600), kind: .weight, value: 71)
    try store.saveBodyMeasurement(noon)
    #expect(try store.weightTrend().map(\.kilograms) == [71])
}

@Test func overlappingWorkoutsKeepHealthKitMetricsAndTheManualNote() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let date = Date()
    let sampleID = UUID()
    let matched = Movement(timestamp: date.addingTimeInterval(-30 * 60), activity: "Walking", note: "Park")
    let separate = Movement(timestamp: date.addingTimeInterval(31 * 60), activity: "Cycling")
    try store.saveMovement(matched)
    try store.saveMovement(separate)
    let imported = Movement(
        id: sampleID, timestamp: date, activity: "Hiking", durationSeconds: 3000,
        distanceMeters: 5000, source: .healthkit, hkUUID: sampleID
    )
    let anchor = AppleHealthCheckpoint(startDate: date, anchorData: Data([1]))
    try store.applyAppleHealthBatch(.workouts([imported]), deleting: [], checkpoint: anchor)

    let visible = try store.movements()
    #expect(visible.map(\.id) == [separate.id, sampleID])
    let merged = try #require(visible.last)
    #expect(merged.note == "Park")
    #expect(merged.activity == "Hiking")
    #expect(merged.durationSeconds == 3000)
    #expect(merged.distanceMeters == 5000)

    try store.applyAppleHealthBatch(.workouts([]), deleting: [sampleID], checkpoint: anchor)
    #expect(try store.movements().map(\.id) == [separate.id, matched.id])
}

@Test func importedStateOfMindRetainsItsLabelsAndAssociations() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let date = Date()
    let state = StateOfMind(
        hkUUID: UUID(), timestamp: date, kind: 2, valence: 0.6,
        classification: 6, labels: [7, 8], associations: [8]
    )
    try store.applyAppleHealthBatch(
        .statesOfMind([state]), deleting: [],
        checkpoint: AppleHealthCheckpoint(startDate: date, anchorData: Data([1]))
    )
    let persisted = try #require(store.statesOfMind(from: .distantPast, until: .distantFuture).first)
    #expect(persisted.valence == 0.6)
    #expect(persisted.feeling == "Pleasant")
    #expect(persisted.labels == ["Calm", "Content"])
    #expect(persisted.associations == ["Health"])
}
