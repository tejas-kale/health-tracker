import Foundation
import HealthTrackerCore
import Testing

@Test func aNewProgramRemainsTheSameAcrossLaunches() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let database = directory.appending(path: "health-tracker.sqlite")

    let initial = try HealthStore(databaseURL: database).program()
    let reopened = try HealthStore(databaseURL: database).program()

    #expect(initial.phase == 1)
    #expect(Calendar.current.isDateInToday(initial.startedAt))
    #expect(initial.phaseStartedAt == initial.startedAt)
    #expect(reopened.id == initial.id)
    #expect(reopened.startedAt == initial.startedAt)
}

@Test func theSeededProgramSupportsPrivateSync() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }

    let store = try HealthStore(
        databaseURL: directory.appending(path: "health-tracker.sqlite"),
        cloudKitContainer: "iCloud.com.tejaskale.healthtracker"
    )
    let engine = try #require(store.syncEngine)
    try await engine.start()

    #expect(engine.isRunning)
    #expect(try store.program().phase == 1)
    engine.stop()
}
