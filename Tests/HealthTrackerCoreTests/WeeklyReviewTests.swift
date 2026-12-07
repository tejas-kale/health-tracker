import Foundation
import HealthTrackerCore
import Testing

@Test func aCompletedWeekCanGenerateAndArchiveAReviewThenPreferMacRegeneration() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let calendar = Calendar(identifier: .gregorian)
    let date = Date()
    let week = WeeklyReviewWeek.latestCompleted(asOf: date, calendar: calendar)

    let engine = ReviewFixtureEngine()
    let phone = try await store.generateWeeklyReview(
        for: week, using: engine, origin: .iPhone, modelRepository: "local/iphone",
        asOf: date, calendar: calendar
    )
    #expect(phone.headline == "A week of observations")
    #expect(try store.weeklyReview(on: week.start, calendar: calendar)?.origin == .iPhone)
    try store.requestWeeklyReviewRegeneration(for: week, at: date)
    #expect(try store.pendingWeeklyReviewRegenerations().map(\.weekKey) == [week.key])

    let regeneratedAt = date.addingTimeInterval(60)
    _ = try await store.generateWeeklyReview(
        for: week, using: engine, origin: .mac, modelRepository: "local/mac",
        asOf: regeneratedAt, calendar: calendar
    )
    #expect(try store.weeklyReview(on: week.start, calendar: calendar)?.origin == .mac)
    #expect(try store.weeklyReviews().count == 1)
    #expect(try store.pendingWeeklyReviewRegenerations().isEmpty)
}

private struct ReviewFixtureEngine: HealthInferenceEngine {
    func extractIntake(_ request: IntakeInferenceRequest) async throws -> IntakeExtraction {
        throw HealthInferenceFailure.invalidResponse
    }

    func generateWeeklyReview(_ request: WeeklyReviewInferenceRequest) async throws -> WeeklyReviewContent {
        WeeklyReviewContent(
            headline: "A week of observations",
            highlights: ["You took time to reflect."],
            slipReflection: "Unlogged days can stay open.",
            nextWeekFocus: "Keep it simple.",
            phaseReadinessNote: "You can take another week."
        )
    }
}

@Test func aReviewPromptIncludesJournalSignalsFromTheSelectedWeek() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let week = WeeklyReviewWeek.containing(.now)
    let sunday = week.end.addingTimeInterval(-12 * 3_600)
    let previousWeek = week.start.addingTimeInterval(-1)

    try store.saveIntake(Intake(
        occurredAt: sunday, label: "Sweetened chai", liquidSugar: true,
        fermentedServing: true, plantSpecies: ["spinach"], slipContext: "Social gathering"
    ))
    try store.saveDailyCheckIn(DailyCheckIn(day: sunday, cravings: .noticeable, reflection: "A busy day"))
    try store.saveDailyCheckIn(DailyCheckIn(day: previousWeek, reflection: "Outside the review"))
    try store.saveMovement(Movement(timestamp: sunday, activity: "Walking", durationSeconds: 1800))
    try store.saveBodyMeasurement(BodyMeasurement(timestamp: sunday, kind: .weight, value: 72))
    let state = StateOfMind(hkUUID: UUID(), timestamp: sunday, kind: 2, valence: 0.6, classification: 6, labels: [7])
    try store.applyAppleHealthBatch(
        .statesOfMind([state]), deleting: [],
        checkpoint: AppleHealthCheckpoint(startDate: sunday, anchorData: Data([1]))
    )

    let request = try store.weeklyReviewRequest(for: week)
    #expect(request.summary.contains("Social gathering"))
    #expect(request.summary.contains("Distinct Plant Species: 1"))
    #expect(request.summary.contains("Days with a live Fermented Serving: 1"))
    #expect(request.summary.contains("1 workouts, 30 logged minutes"))
    #expect(request.summary.contains("7-day rolling values"))
    #expect(request.summary.contains("Pleasant (Calm)"))
    #expect(request.summary.contains("Cravings: Noticeable"))
    #expect(request.summary.contains("A busy day"))
    #expect(!request.summary.contains("Outside the review"))
    #expect(request.summary.contains("Phase readiness: Phase 1"))
}

@Test func anArchivedWeeklyReviewSuppressesTheSundayNudge() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "health-tracker.sqlite"))
    let calendar = Calendar(identifier: .gregorian)
    let sunday = WeeklyReviewWeek.containing(.now, calendar: calendar).end.addingTimeInterval(-3_600)
    let previousWeek = WeeklyReviewWeek.latestCompleted(asOf: sunday, calendar: calendar)

    #expect(try store.nudgeDayState(on: sunday, calendar: calendar).permits(.weeklyReview))
    _ = try await store.generateWeeklyReview(
        for: previousWeek, using: ReviewFixtureEngine(), origin: .mac, modelRepository: "local/mac",
        asOf: sunday, calendar: calendar
    )
    #expect(try !store.nudgeDayState(on: sunday, calendar: calendar).permits(.weeklyReview))
}
