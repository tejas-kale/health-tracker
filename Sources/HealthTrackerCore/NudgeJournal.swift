import Foundation
public import GRDB
import SQLiteData

extension HealthStore {
    public func nudgeDayState(on date: Date, calendar: Calendar = .current) throws -> NudgeDayState {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return NudgeDayState(phase: 0) }
        let week = PlantDiversity.week(containing: date, calendar: calendar)
        let weekday = calendar.component(.weekday, from: date)
        return try database.read { db in
            let phase = try PhaseTransition.where { $0.occurredAt < day.end }
                .order { ($0.occurredAt.desc(), $0.id.desc()) }.fetchOne(db)?.phase ?? 0
            guard phase > 0 else { return NudgeDayState(phase: 0) }

            let checkInKey = DailyCheckIn.key(for: date, calendar: calendar)
            let checkIn = try DailyCheckIn.where { $0.dayKey.eq(checkInKey) }.fetchOne(db) != nil
            let dinnerStart = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: day.start) ?? day.start
            let dinner = try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM intakes WHERE kind = 'meal' AND occurredAt >= ? AND occurredAt < ?)
                """, arguments: [dinnerStart, day.end]) ?? false
            let plants = phase >= Habit.plantDiversity.rawValue && weekday == 5
                ? try Self.fetchPlantDiversity(on: date, calendar: calendar, savedDishPlants: [], in: db).count : 0
            let waist = weekday == 1 ? try Bool.fetchOne(db, sql: """
                SELECT EXISTS(SELECT 1 FROM bodyMeasurements WHERE kindValue = 'waist' AND timestamp >= ? AND timestamp < ?)
                """, arguments: [week.start, week.end]) ?? false : false
            let reviewed = weekday == 1 ? try Self.hasCompletedReview(before: week.start, calendar: calendar, db: db) : false

            return NudgeDayState(phase: phase, hasCheckIn: checkIn, hasDinner: dinner, plantCount: plants, hasWaist: waist, hasWeeklyReview: reviewed)
        }
    }

    public func nudgeJournalUpdates() -> AsyncValueObservation<Void> {
        ValueObservation.tracking { db in
            // Read only the tables that feed Nudge completion; edits and CloudKit merges both refresh the schedule.
            let tables = ["phaseTransitions", "dailyCheckIns", "intakes", "plantSpeciesEdits", "bodyMeasurements", "weeklyReviews"]
            for table in tables where try db.tableExists(table) {
                _ = try Int.fetchOne(db, sql: "SELECT count(*) FROM \(table)")
            }
        }
        .values(in: database)
    }

    private static func hasCompletedReview(before currentWeek: Date, calendar: Calendar, db: Database) throws -> Bool {
        guard try db.tableExists("weeklyReviews"),
              let previousSunday = calendar.date(byAdding: .day, value: -1, to: currentWeek) else { return false }
        let weekStart = PlantDiversity.week(containing: previousSunday, calendar: calendar).start
        let weekKey = DailyCheckIn.key(for: weekStart, calendar: calendar)
        return try Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM weeklyReviews WHERE weekKey = ?)
            """, arguments: [weekKey]) ?? false
    }
}
