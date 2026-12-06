import Foundation
public import GRDB
import SQLiteData

public struct WeeklyReviewWeek: Sendable, Equatable {
    public let interval: DateInterval
    public let key: String

    public var start: Date { interval.start }
    public var end: Date { interval.end }

    public static func containing(_ date: Date, calendar: Calendar = .current) -> Self {
        let interval = PlantDiversity.week(containing: date, calendar: calendar)
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let dateParts = gregorian.dateComponents([.year, .month, .day], from: interval.start)
        let key = String(format: "%04d-%02d-%02d", dateParts.year ?? 0, dateParts.month ?? 0, dateParts.day ?? 0)
        return Self(interval: interval, key: key)
    }

    public static func latestCompleted(asOf date: Date = .now, calendar: Calendar = .current) -> Self {
        let current = containing(date, calendar: calendar)
        return containing(current.start.addingTimeInterval(-1), calendar: calendar)
    }

    fileprivate func id(for origin: WeeklyReviewOrigin) -> UUID {
        let components = key.split(separator: "-").compactMap { Int($0) }
        let year = components.first ?? 0
        let month = components.dropFirst().first ?? 0
        let day = components.last ?? 0
        return UUID(uuid: (
            0xD5, 0x3D, 0x3B, 0x05, 0x7F, 0x90, 0x4C, 0xB0,
            0xAC, 0xF5, 0xE2, UInt8(truncatingIfNeeded: year >> 8), UInt8(truncatingIfNeeded: year),
            UInt8(truncatingIfNeeded: month), UInt8(truncatingIfNeeded: day),
            origin == .mac ? 1 : 0
        ))
    }
}

public enum WeeklyReviewOrigin: String, Sendable {
    case iPhone = "iphone"
    case mac

    public var title: String { self == .mac ? "Mac" : "iPhone" }
}

@Table("weeklyReviews")
public struct WeeklyReview: Sendable, Identifiable {
    public let id: UUID
    public var weekKey: String
    public var weekStart: Date
    public var weekEnd: Date
    public var generatedAt: Date
    public var originValue: String
    public var modelRepository: String
    public var headline: String
    public var highlightsJSON: String
    public var slipReflection: String
    public var nextWeekFocus: String
    public var phaseReadinessNote: String
    public var regenerationRequestedAt: Date?

    public var origin: WeeklyReviewOrigin? { WeeklyReviewOrigin(rawValue: originValue) }
    public var highlights: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(highlightsJSON.utf8))) ?? []
    }

    public var week: WeeklyReviewWeek {
        WeeklyReviewWeek(interval: DateInterval(start: weekStart, end: weekEnd), key: weekKey)
    }
}

extension HealthStore {
    static func registerWeeklyReviewMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createWeeklyReviews") { db in
            try db.execute(sql: """
                CREATE TABLE "weeklyReviews" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "weekKey" TEXT NOT NULL DEFAULT '',
                    "weekStart" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "weekEnd" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "generatedAt" TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                    "originValue" TEXT NOT NULL DEFAULT '',
                    "modelRepository" TEXT NOT NULL DEFAULT '',
                    "headline" TEXT NOT NULL DEFAULT '',
                    "highlightsJSON" TEXT NOT NULL DEFAULT '[]',
                    "slipReflection" TEXT NOT NULL DEFAULT '',
                    "nextWeekFocus" TEXT NOT NULL DEFAULT '',
                    "phaseReadinessNote" TEXT NOT NULL DEFAULT '',
                    "regenerationRequestedAt" TEXT
                ) STRICT;
                CREATE INDEX "weeklyReviews_weekKey" ON "weeklyReviews" ("weekKey");
                """)
        }
    }

    public func weeklyReview(on date: Date, calendar: Calendar = .current) throws -> WeeklyReview? {
        let week = WeeklyReviewWeek.containing(date, calendar: calendar)
        return try weeklyReview(for: week)
    }

    public func weeklyReview(for week: WeeklyReviewWeek) throws -> WeeklyReview? {
        try database.read { try Self.fetchWeeklyReview(for: week, in: $0) }
    }

    public func weeklyReviews() throws -> [WeeklyReview] {
        try database.read(Self.fetchWeeklyReviews)
    }

    public func weeklyReviewUpdates() -> AsyncValueObservation<[WeeklyReview]> {
        ValueObservation.tracking(Self.fetchWeeklyReviews).values(in: database)
    }

    public func pendingWeeklyReviewRegenerations() throws -> [WeeklyReview] {
        try database.read(Self.fetchPendingWeeklyReviews)
    }

    public func pendingWeeklyReviewRegenerationUpdates() -> AsyncValueObservation<[WeeklyReview]> {
        ValueObservation.tracking(Self.fetchPendingWeeklyReviews).values(in: database)
    }

    public func requestWeeklyReviewRegeneration(for week: WeeklyReviewWeek, at date: Date = .now) throws {
        try database.write { db in
            guard let review = try Self.fetchWeeklyReview(for: week, in: db),
                  review.origin == .iPhone, review.regenerationRequestedAt == nil else { return }
            try WeeklyReview.find(review.id).update { $0.regenerationRequestedAt = #bind(date) }.execute(db)
        }
    }

    public func generateWeeklyReview(
        for week: WeeklyReviewWeek,
        using engine: any HealthInferenceEngine,
        origin: WeeklyReviewOrigin,
        modelRepository: String,
        asOf date: Date = .now,
        calendar: Calendar = .current
    ) async throws -> WeeklyReview {
        guard week.interval.duration > 0, week.end <= date else { throw ReviewError.weekInProgress }

        if let existing = try weeklyReview(for: week), origin == .iPhone || existing.origin == .mac {
            return existing
        }

        let request = try weeklyReviewRequest(for: week, calendar: calendar)
        let content = try await engine.generateWeeklyReview(request)
        try Task.checkCancellation()
        guard !content.headline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw HealthInferenceFailure.invalidResponse
        }
        let review = WeeklyReview(
            id: week.id(for: origin), weekKey: week.key, weekStart: week.start, weekEnd: week.end,
            generatedAt: date, originValue: origin.rawValue, modelRepository: modelRepository,
            headline: content.headline,
            highlightsJSON: String(decoding: try JSONEncoder().encode(content.highlights), as: UTF8.self),
            slipReflection: content.slipReflection,
            nextWeekFocus: content.nextWeekFocus,
            phaseReadinessNote: content.phaseReadinessNote,
            regenerationRequestedAt: nil
        )
        return try await database.write { db in
            if let existing = try Self.fetchWeeklyReview(for: week, in: db),
               origin == .iPhone || existing.origin == .mac {
                return existing
            }
            try WeeklyReview.insert { review }.execute(db)
            return review
        }
    }

    private static func fetchWeeklyReview(for week: WeeklyReviewWeek, in db: Database) throws -> WeeklyReview? {
        if let mac = try WeeklyReview.find(week.id(for: .mac)).fetchOne(db) { return mac }
        return try WeeklyReview.find(week.id(for: .iPhone)).fetchOne(db)
    }

    private static func fetchWeeklyReviews(_ db: Database) throws -> [WeeklyReview] {
        let reviews = try WeeklyReview
            .order { ($0.weekKey.desc(), $0.originValue.desc()) }
            .fetchAll(db)
        var seen = Set<String>()
        return reviews.filter { seen.insert($0.weekKey).inserted }
    }

    private static func fetchPendingWeeklyReviews(_ db: Database) throws -> [WeeklyReview] {
        try fetchWeeklyReviews(db).filter { $0.origin == .iPhone && $0.regenerationRequestedAt != nil }
    }

    private enum ReviewError: LocalizedError {
        case weekInProgress

        var errorDescription: String? { "This week is still in progress." }
    }
}
