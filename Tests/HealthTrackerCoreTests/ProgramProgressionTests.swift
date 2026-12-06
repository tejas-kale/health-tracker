import Foundation
import HealthTrackerCore
import Testing

@Test func programAdvancesOnlyOnRequestAndPreservesEarlierPhases() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "journal.sqlite"))
    let program = try store.program()
    let calendar = Calendar(identifier: .gregorian)
    let start = calendar.startOfDay(for: program.phaseStartedAt)
    let day8 = try #require(calendar.date(byAdding: .day, value: 7, to: start))
    let day15 = try #require(calendar.date(byAdding: .day, value: 14, to: start))

    #expect(!program.isReadyToAdvance(on: start, calendar: calendar))
    #expect(program.isReadyToAdvance(on: day8, calendar: calendar))
    #expect(try store.program().phase == 1)
    try store.holdPhase(on: day8, calendar: calendar)
    #expect(!(try store.program()).isReadyToAdvance(on: day8, calendar: calendar))
    #expect((try store.program()).isReadyToAdvance(on: day15, calendar: calendar))

    try store.advancePhase(on: day8, from: 1)
    try store.advancePhase(on: day8, from: 1)
    #expect(try store.program().phase == 2)
    #expect(try store.phase(on: start, calendar: calendar) == 1)
    #expect(try store.phase(on: day8, calendar: calendar) == 2)

    for phase in 2...4 {
        try store.advancePhase(on: day8.addingTimeInterval(Double(phase)), from: phase)
    }
    #expect(try store.program().isInMaintenance)
    try store.startFocusWeek(.wholeFoods, on: day15, calendar: calendar)
    #expect((try store.program()).focusHabit(on: day15) == .wholeFoods)
    try store.resetProgram(on: day15)
    #expect(try store.program().phase == 1)
    #expect(try store.phase(on: day8, calendar: calendar) == 5)
    #expect(try store.phase(on: day15, calendar: calendar) == 1)
}
