import Foundation
import HealthTrackerCore
import Testing

@Test func savedDishPrefillsARepeatAndLearnsUpdatedSignals() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "journal.sqlite"))
    var dal = Intake(kind: .meal, label: "Dal", wholeFood: true, plantSpecies: ["masoor", "jeera"])
    try store.saveIntake(dal, rememberDish: true)

    let original = try #require(try store.savedDish(matching: "  dAL "))
    let repeatIntake = original.intake(at: dal.occurredAt.addingTimeInterval(3600))
    #expect(repeatIntake.id != dal.id)
    #expect(repeatIntake.wholeFood == true)
    #expect(repeatIntake.plantSpecies == ["masoor", "jeera"])
    #expect(try store.savedDish(matching: "Dal with extra rice") == nil)

    dal.plantSpecies.append("tamarind")
    try store.saveIntake(dal, rememberDish: true)
    #expect(try store.recentSavedDishes(limit: 3).map(\.id) == [original.id])
    #expect(try store.savedDish(matching: "Dal")?.plantSpecies == dal.plantSpecies)
}

@Test func pendingPhotoIntakePersistsImmediatelyAndDeletionRemovesTheAsset() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let dbURL = directory.appending(path: "journal.sqlite")
    let store = try HealthStore(databaseURL: dbURL)
    let date = try Date.ISO8601FormatStyle().parse("2026-04-04T18:00:00Z")
    let capture = IntakeCapture(text: "Dal and rice", capturedAt: date)
    let pending = capture.pendingDraft()
    let bytes = Data([0xFF, 0xD8, 0xFF, 0xD9])
    try store.saveIntake(pending, photoJPEG: bytes)

    let reopened = try HealthStore(databaseURL: dbURL)
    let interval = DateInterval(start: date, duration: 1)
    let logged = try #require(try reopened.intakes(in: interval).first)
    #expect(logged.enrichmentStatus == .pending)
    #expect(logged.captureText == "Dal and rice")
    #expect(logged.occurredAt == date)
    #expect(logged.breaksFast)
    let assetID = try #require(logged.photoID)
    #expect(try reopened.intakePhoto(id: assetID)?.jpegData == bytes)

    try reopened.deleteIntake(id: pending.id)
    #expect(try reopened.intakes(in: interval).isEmpty)
    #expect(try reopened.intakePhoto(id: assetID) == nil)
}
