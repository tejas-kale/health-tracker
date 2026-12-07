import Foundation
import HealthTrackerCore
import Testing

@Test func onlyNudgesForTheActivePhaseAndScheduledDayAreEligible() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let thursday = Date(timeIntervalSince1970: 1_767_830_400)
    let phaseOne = NudgeScheduler.occurrences(
        after: thursday, preferences: NudgePreferences(), calendar: calendar, days: 7
    ) { _ in NudgeDayState(phase: 1) }
    let phaseTwo = NudgeScheduler.occurrences(
        after: thursday, preferences: NudgePreferences(), calendar: calendar, days: 7
    ) { _ in NudgeDayState(phase: 2) }
    let phaseFour = NudgeScheduler.occurrences(
        after: thursday, preferences: NudgePreferences(), calendar: calendar, days: 7
    ) { _ in NudgeDayState(phase: 4) }

    #expect(Set(phaseOne.map(\.kind)) == [.dailyCheckIn, .waist, .weeklyReview])
    #expect(Set(phaseTwo.map(\.kind)) == [.dailyCheckIn, .dinner, .waist, .weeklyReview])
    let plant = phaseFour.filter { $0.kind == .plantSpecies }
    #expect(plant.count == 1)
    #expect(plant.allSatisfy { calendar.component(.weekday, from: $0.day) == 5 })
}

@Test func completedJournalActionsSuppressTheirNudges() {
    let completed = NudgeDayState(
        phase: 4, hasCheckIn: true, hasDinner: true, plantCount: 15, hasWaist: true, hasWeeklyReview: true
    )
    #expect(NudgeKind.allCases.allSatisfy { !completed.permits($0) })
    #expect(NudgeDayState(phase: 4, plantCount: 14).permits(.plantSpecies))
}

@Test func quietHoursDelayEveningAndMorningRemindersToTheSameEndTime() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let thursday = Date(timeIntervalSince1970: 1_767_830_400)
    let evening = try #require(calendar.date(bySettingHour: 22, minute: 5, second: 0, of: thursday))
    let friday = try #require(calendar.date(byAdding: .day, value: 1, to: thursday))
    let overnight = try #require(calendar.date(bySettingHour: 6, minute: 15, second: 0, of: friday))
    let end = try #require(calendar.date(bySettingHour: 7, minute: 30, second: 0, of: friday))
    let quietHours = NudgeQuietHours()

    #expect(quietHours.nextAllowedTime(evening, calendar: calendar) == end)
    #expect(quietHours.nextAllowedTime(overnight, calendar: calendar) == end)
    #expect(quietHours.nextAllowedTime(end, calendar: calendar) == end)
    let source = NudgeOccurrence(id: "original", kind: .dailyCheckIn, day: thursday, delivery: evening)
    #expect(source.snoozed(from: evening, quietHours: quietHours, calendar: calendar)?.delivery == end)
}

@Test func onlyConfirmedIgnoredNotificationsCountTowardAutoMute() throws {
    let delivery = Date(timeIntervalSince1970: 1_767_830_400)
    var history = NudgeHistory()
    history.settleUnactedDeliveries(asOf: delivery + 2 * 86_400)
    #expect(history.ignoreCount(.dinner) == 0)

    history.recordDelivery(id: "first", kind: .dinner, at: delivery)
    history.settleUnactedDeliveries(asOf: delivery + 43_200)
    #expect(history.ignoreCount(.dinner) == 0)
    history.settleUnactedDeliveries(asOf: delivery + 86_400)
    #expect(history.ignoreCount(.dinner) == 1)

    let saved = try JSONEncoder().encode(history)
    history = try JSONDecoder().decode(NudgeHistory.self, from: saved)
    history.recordDismissal(id: "first", kind: .dinner, deliveredAt: delivery)
    history.recordDismissal(id: "second", kind: .dinner, deliveredAt: delivery + 86_400)
    #expect(history.ignoreCount(.dinner) == 2)
    #expect(!history.isMuted(.dinner))
    #expect(history.remainingWithoutActivity(.dinner) == 1)

    history.recordDismissal(id: "third", kind: .dinner, deliveredAt: delivery + 172_800)
    #expect(history.isMuted(.dinner))
    #expect(!history.isMuted(.dailyCheckIn))
    history.recordAction(id: "third", kind: .dinner, deliveredAt: delivery + 172_800)
    #expect(history.isMuted(.dinner))
    history.reenable(.dinner)
    #expect(!history.isMuted(.dinner))
    #expect(history.ignoreCount(.dinner) == 0)
}

@Test func actingOnARecentNudgeRestartsTheIgnoreCount() {
    let time = Date(timeIntervalSince1970: 1_767_830_400)
    var history = NudgeHistory()
    history.recordDismissal(id: "first", kind: .dailyCheckIn, deliveredAt: time)
    history.recordDelivery(id: "second", kind: .dailyCheckIn, at: time + 86_400)
    history.recordAction(id: "third", kind: .dailyCheckIn, deliveredAt: time + 172_800)
    history.settleUnactedDeliveries(asOf: time + 259_200)
    #expect(history.ignoreCount(.dailyCheckIn) == 0)
}

@Test func journalChangesSuppressCheckInDinnerAndWaistReminders() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try HealthStore(databaseURL: folder.appending(path: "health.sqlite"))
    let calendar = Calendar(identifier: .gregorian)
    let sunday = PlantDiversity.week(containing: .now, calendar: calendar).end.addingTimeInterval(-5 * 3_600)
    try store.advancePhase(on: store.program().startedAt)
    let before = try store.nudgeDayState(on: sunday, calendar: calendar)
    #expect(before.permits(.dailyCheckIn))
    #expect(before.permits(.dinner))
    #expect(before.permits(.waist))

    try store.saveDailyCheckIn(DailyCheckIn(day: sunday, calendar: calendar), calendar: calendar)
    try store.saveIntake(Intake(occurredAt: sunday, label: "Dinner"))
    try store.saveBodyMeasurement(BodyMeasurement(timestamp: sunday, kind: .waist, value: 86))
    let after = try store.nudgeDayState(on: sunday, calendar: calendar)
    #expect(!after.permits(.dailyCheckIn))
    #expect(!after.permits(.dinner))
    #expect(!after.permits(.waist))
}

@Test func aPastDinnerNudgeKeepsTheOriginalConfiguredTimeAfterSnoozing() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let start = try Date.ISO8601FormatStyle().parse("2026-04-04T12:00:00Z")
    let nextMorning = try Date.ISO8601FormatStyle().parse("2026-04-05T08:00:00Z")
    let original = try Date.ISO8601FormatStyle().parse("2026-04-04T22:15:00Z")
    var preferences = NudgePreferences()
    preferences.setTime(.init(hour: 22, minute: 15), for: .dinner)
    let dinner = try #require(NudgeScheduler.occurrences(
        after: start, preferences: preferences, calendar: calendar, days: 1
    ) { _ in NudgeDayState(phase: 2) }.first { $0.kind == .dinner })
    #expect(dinner.delivery != original)
    let snooze = try #require(dinner.snoozed(from: nextMorning, quietHours: preferences.quietHours, calendar: calendar))
    preferences.setTime(.init(hour: 17, minute: 30), for: .dinner)
    #expect(snooze.defaultLogTime(asOf: nextMorning, fallbackTime: preferences.time(for: .dinner), calendar: calendar) == original)
}
