import Foundation
import GRDB
import SQLiteData

extension HealthStore {
    public func weeklyReviewRequest(
        for week: WeeklyReviewWeek, calendar: Calendar = .current
    ) throws -> WeeklyReviewInferenceRequest {
        try database.read { db in
            let days = try Self.fetchAdherence(in: week.interval, asOf: week.end, calendar: calendar, db: db)
            let diversity = try Self.fetchPlantDiversity(on: week.start, calendar: calendar, savedDishPlants: [], in: db)
            let movements = try Self.fetchMovements(db).filter { week.start <= $0.timestamp && $0.timestamp < week.end }
            let weight = try Self.fetchWeightTrend(db).filter { week.start <= $0.timestamp && $0.timestamp < week.end }
            let statesOfMind = try StateOfMind
                .where { $0.timestamp.gte(week.start) && $0.timestamp.lt(week.end) }
                .order { $0.timestamp }.fetchAll(db)
            let intakes = try Intake
                .where { $0.occurredAt.gte(week.start) && $0.occurredAt.lt(week.end) }
                .order { $0.occurredAt }.fetchAll(db)
            let phase = try PhaseTransition
                .where { $0.occurredAt.lt(week.end) }
                .order { ($0.occurredAt.desc(), $0.id.desc()) }.fetchOne(db)
            let evidence = WeeklyReviewEvidence(
                week: week, days: days, diversity: diversity, movements: movements,
                weight: weight, statesOfMind: statesOfMind, intakes: intakes, phase: phase, calendar: calendar
            )
            return WeeklyReviewInferenceRequest(summary: evidence.summary)
        }
    }
}

private struct WeeklyReviewEvidence {
    let week: WeeklyReviewWeek
    let days: [DailyAdherence]
    let diversity: PlantDiversity
    let movements: [Movement]
    let weight: [WeightTrendPoint]
    let statesOfMind: [StateOfMind]
    let intakes: [Intake]
    let phase: PhaseTransition?
    let calendar: Calendar

    var summary: String {
        let consistency = AdherenceSummary(days: days).consistency
            .map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "unlogged"
        let unlogged = days.count { $0.state == .unlogged }
        let fermentedDays = Set(intakes.filter(\.fermentedServing).map { calendar.startOfDay(for: $0.occurredAt) }).count
        let plants = diversity.logged.prefix(36).map(\.name).joined(separator: ", ")
        return [
            "Monday–Sunday week starting \(week.key).",
            "Consistency: \(consistency) of logged days on target; \(unlogged) unlogged days.",
            "Active Habits:\n\(lines(habits))",
            "Fasting Windows ended within the week: \(fastingSummary).",
            "Logged Slips and optional context:\n\(lines(slips))",
            "Distinct Plant Species: \(diversity.count). \(plants)",
            "Days with a live Fermented Serving: \(fermentedDays).",
            "Movement: \(movementSummary).",
            "Weight Trend: \(weightSummary).",
            "Apple Health State of Mind:\n\(lines(moods))",
            "Optional Daily Check-In cravings and reflections:\n\(lines(checkIns))",
            "Phase readiness: \(phaseSummary).",
        ].joined(separator: "\n\n")
    }

    private var habits: [String] {
        Habit.allCases.compactMap { habit in
            let values = days.compactMap { $0.states[habit] }
            guard !values.isEmpty else { return nil }
            let on = values.count { $0 == .onTarget }
            let slips = values.count { $0 == .slip }
            return "\(habit.title): \(on) on-target, \(slips) Slip, \(values.count - on - slips) unlogged."
        }
    }

    private var fastingSummary: String {
        let completed = days.compactMap(\.fastingWindow)
            .filter { !$0.isLive && ($0.isManual || !$0.isCapped(asOf: week.end)) }
        guard !completed.isEmpty else { return "none logged" }
        let metTarget = completed.count { $0.duration(asOf: week.end) >= FastingWindow.minimumHours * 3_600 }
        return "\(metTarget) of \(completed.count) reached the 12-hour minimum"
    }

    private var slips: [String] {
        let phases = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0.phase) })
        let rows = intakes.compactMap { intake -> String? in
            let activePhase = phases[calendar.startOfDay(for: intake.occurredAt), default: 0]
            let habits = intake.slipHabits(activePhase: activePhase).map(\.title)
            guard !habits.isEmpty else { return nil }
            let context = intake.slipContext.map { " Context: \(quoted($0))." } ?? ""
            return "\(weekday(intake.occurredAt)): \(quoted(intake.title)); \(habits.joined(separator: ", ")).\(context)"
        }
        return Array(rows.prefix(12))
    }

    private var movementSummary: String {
        let steps = movements.compactMap(\.steps)
        let workouts = movements.filter { $0.kind == .workout }
        let activities = Dictionary(grouping: workouts, by: \.activity).sorted { $0.key < $1.key }
        let descriptions = activities.prefix(8).map { "\($0.value.count) × \(quoted($0.key))" }
        let stepSummary = steps.isEmpty
            ? "no daily step totals logged"
            : "\(steps.reduce(0, +) / steps.count) average steps across \(steps.count) logged days"
        let totalMinutes = workouts.compactMap(\.durationSeconds).reduce(0, +) / 60
        return "\(stepSummary); \(workouts.count) workouts, \(totalMinutes.formatted(.number.precision(.fractionLength(0)))) logged minutes. \(descriptions.joined(separator: ", "))"
    }

    private var weightSummary: String {
        let values = Array(weight.suffix(7)).map { point in
            "\(weekday(point.timestamp)) \(point.kilograms.formatted(.number.precision(.fractionLength(1)))) kg"
        }
        return values.isEmpty ? "no readings logged" : "7-day rolling values: " + values.joined(separator: ", ")
    }

    private var moods: [String] {
        statesOfMind.suffix(14).map {
            let descriptors = ($0.labels + $0.associations).joined(separator: ", ")
            let detail = descriptors.isEmpty ? "" : " (\(descriptors))"
            return "\(weekday($0.timestamp)): \($0.feeling)\(detail)"
        }
    }

    private var checkIns: [String] {
        days.compactMap { day in
            guard let checkIn = day.checkIn else { return nil }
            let cravings = checkIn.cravings.map { "Cravings: \($0.title)." } ?? ""
            let reflection = checkIn.reflection.map { " Reflection: \(quoted($0))." } ?? ""
            guard !cravings.isEmpty || !reflection.isEmpty else { return nil }
            return "\(weekday(day.day)): \(cravings)\(reflection)"
        }
    }

    private var phaseSummary: String {
        guard let phase else { return "the Program was not active yet" }
        if phase.phase >= 5 { return "Maintenance was active" }
        let elapsed = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: phase.occurredAt), to: week.end
        ).day ?? 0
        let readiness = elapsed >= 7 ? "the suggested 7-day cadence was reached" : "the 7-day cadence was in progress"
        return "Phase \(phase.phase); \(readiness). The user decides whether to hold or advance"
    }

    private func weekday(_ date: Date) -> String {
        var format = Date.FormatStyle().weekday(.abbreviated)
        format.timeZone = calendar.timeZone
        return date.formatted(format)
    }

    private func quoted(_ userText: String) -> String {
        let brief = String(userText.prefix(150))
        guard let encoded = try? JSONEncoder().encode(brief) else { return brief }
        return String(decoding: encoded, as: UTF8.self)
    }

    private func lines(_ values: [String]) -> String {
        values.isEmpty ? "None logged." : values.joined(separator: "\n")
    }
}
