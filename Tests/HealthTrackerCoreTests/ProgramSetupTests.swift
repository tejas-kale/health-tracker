import Foundation
import HealthTrackerCore
import Testing

@Test func settingTheInitialStartDateMovesPhaseOneWithoutCreatingAnotherTransition() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health.sqlite"))
    let calendar = Calendar(identifier: .gregorian)
    let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: .now)))

    try store.setInitialProgramStart(yesterday, calendar: calendar)

    let program = try store.program()
    #expect(program.startedAt == yesterday)
    #expect(program.phaseStartedAt == yesterday)
    #expect(program.phase == 1)
    let transitions = try store.phaseTransitions()
    #expect(transitions.map(\.occurredAt) == [yesterday])
    #expect(try store.phase(on: yesterday, calendar: calendar) == 1)
}

@Test func onboardingCannotRewriteAnEstablishedProgram() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health.sqlite"))
    let initial = try store.program()
    try store.advancePhase(on: initial.startedAt.addingTimeInterval(60))

    #expect(try !store.programStartConfiguration().canEditStartDate)
    #expect(throws: ProgramSetupError.self) {
        try store.setInitialProgramStart(initial.startedAt.addingTimeInterval(-86_400))
    }
    #expect(try store.program().startedAt == initial.startedAt)
    #expect(try store.phaseTransitions().count == 2)
}
