import Foundation
import HealthTrackerCore
import Testing

@Test func rollingConsistencyExcludesUnloggedDays() throws {
    try withAdherenceStore { store, calendar, today in
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))
        let noon = today.addingTimeInterval(12 * 3_600)
        try store.saveDailyCheckIn(DailyCheckIn(day: today, states: [.liquidSugar: .onTarget]), calendar: calendar)
        try store.saveIntake(Intake(kind: .beverage, occurredAt: yesterday.addingTimeInterval(12 * 3_600), liquidSugar: true))
        let start = try #require(calendar.date(byAdding: .day, value: -13, to: today))
        let days = try store.dailyAdherence(in: DateInterval(start: start, end: tomorrow), asOf: noon, calendar: calendar)

        #expect(days.count == 14)
        #expect(days.suffix(3).map(\.state) == [.unlogged, .slip, .onTarget])
        #expect(AdherenceSummary(days: days).consistency == 0.5)
    }
}

private func withAdherenceStore(
    _ example: (HealthStore, Calendar, Date) throws -> Void
) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try HealthStore(databaseURL: folder.appending(path: "health.sqlite"))
    let calendar = Calendar(identifier: .gregorian)
    let start = calendar.startOfDay(for: try store.program().startedAt)
    let testDay = try #require(calendar.date(byAdding: .day, value: 3, to: start))
    try example(store, calendar, testDay)
}

@Test func checkInOverridesIntakeButCannotScoreAnInactiveHabit() throws {
    try withAdherenceStore { store, calendar, today in
        let day = try #require(calendar.dateInterval(of: .day, for: today))
        let noon = today.addingTimeInterval(12 * 3_600)
        try store.saveIntake(Intake(kind: .beverage, occurredAt: noon, liquidSugar: true, wholeFood: false))
        let automatic = try #require(store.dailyAdherence(in: day, asOf: noon, calendar: calendar).first)
        #expect(automatic.state == .slip)

        try store.saveDailyCheckIn(DailyCheckIn(
            day: noon, states: [.liquidSugar: .onTarget, .wholeFoods: .slip],
            cravings: .noticeable, reflection: "Social dinner", calendar: calendar
        ), calendar: calendar)
        let overridden = try #require(store.dailyAdherence(in: day, asOf: noon, calendar: calendar).first)
        #expect(overridden.state == .onTarget)
        #expect(overridden.states == [.liquidSugar: .onTarget])
        #expect(overridden.checkIn?.cravings == .noticeable)
        #expect(overridden.checkIn?.reflection == "Social dinner")
    }
}

@Test func overnightFastBelongsToTheDayItEndsAndIgnoresPlainCoffee() throws {
    try withAdherenceStore { store, calendar, today in
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let tomorrow = try #require(calendar.date(byAdding: .day, value: 1, to: today))
        let dinner = yesterday.addingTimeInterval(19 * 3_600)
        let coffee = today.addingTimeInterval(6 * 3_600)
        let breakfast = today.addingTimeInterval(9 * 3_600)
        try store.advancePhase(on: yesterday)
        try store.saveIntake(Intake(occurredAt: dinner))
        try store.saveIntake(Intake(kind: .beverage, occurredAt: coffee, label: "Black coffee", breaksFast: false))
        try store.saveIntake(Intake(occurredAt: breakfast))

        let days = try store.dailyAdherence(in: DateInterval(start: yesterday, end: tomorrow), asOf: breakfast, calendar: calendar)
        #expect(days.first?.fastingWindow == nil)
        let fast = try #require(days.last?.fastingWindow)
        #expect(fast.day == today)
        #expect(fast.startedAt == dinner)
        #expect(fast.endedAt == breakfast)
        #expect(fast.duration(asOf: breakfast) == 14 * 3_600)
    }
}

@Test func aLongLiveFastIsCappedAndCheckInCanSupplyTheActualWindow() throws {
    try withAdherenceStore { store, calendar, today in
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let day = try #require(calendar.dateInterval(of: .day, for: today))
        let afternoon = today.addingTimeInterval(15 * 3_600)
        try store.advancePhase(on: yesterday)
        try store.saveIntake(Intake(occurredAt: yesterday.addingTimeInterval(18 * 3_600)))

        let live = try #require(store.dailyAdherence(in: day, asOf: afternoon, calendar: calendar).first?.fastingWindow)
        #expect(live.isLive)
        #expect(live.isCapped(asOf: afternoon))
        #expect(live.duration(asOf: afternoon) == 18 * 3_600)

        let actualStart = yesterday.addingTimeInterval(20 * 3_600)
        let actualEnd = today.addingTimeInterval(9 * 3_600)
        try store.saveDailyCheckIn(DailyCheckIn(
            day: today, fastingStartedAt: actualStart, fastingEndedAt: actualEnd, calendar: calendar
        ), calendar: calendar)
        let edited = try #require(store.dailyAdherence(in: day, asOf: afternoon, calendar: calendar).first?.fastingWindow)
        #expect(edited.isManual)
        #expect(!edited.isLive)
        #expect(edited.duration(asOf: afternoon) == 13 * 3_600)
    }
}

@Test func advanceDoesNotTurnEarlierIntakeIntoASlip() throws {
    try withAdherenceStore { store, calendar, today in
        let day = try #require(calendar.dateInterval(of: .day, for: today))
        let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
        let morning = today.addingTimeInterval(6 * 3_600)
        let transition = today.addingTimeInterval(12 * 3_600)
        let afternoon = today.addingTimeInterval(15 * 3_600)
        try store.saveIntake(Intake(occurredAt: yesterday.addingTimeInterval(20 * 3_600)))
        try store.saveIntake(Intake(kind: .snack, occurredAt: morning, label: "Morning snack"))
        try store.advancePhase(on: transition)

        let beforeAfternoon = try #require(try store.dailyAdherence(in: day, asOf: transition, calendar: calendar).first)
        #expect(beforeAfternoon.phase == 2)
        #expect(beforeAfternoon.states[.overnightFast] == .unlogged)
        #expect(beforeAfternoon.fastingWindow == nil)

        try store.saveIntake(Intake(kind: .snack, occurredAt: afternoon, label: "Afternoon snack"))
        let later = try #require(try store.dailyAdherence(in: day, asOf: afternoon, calendar: calendar).first)
        #expect(later.states[.overnightFast] == .slip)

        let week = WeeklyReviewWeek.containing(today, calendar: calendar)
        let review = try store.weeklyReviewRequest(for: week, calendar: calendar)
        #expect(!review.summary.contains("Morning snack"))
        #expect(review.summary.contains("Afternoon snack"))
    }
}
