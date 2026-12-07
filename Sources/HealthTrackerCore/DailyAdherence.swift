import Foundation
public import GRDB
import SQLiteData

public struct FastingWindow: Sendable {
    public static let minimumHours: Double = 12
    public static let stretchHours: Double = 14
    public static let displayLimitHours: Double = 18

    public let day: Date
    public let startedAt: Date
    public let endedAt: Date?
    public let isManual: Bool

    public var isLive: Bool { endedAt == nil }

    public func duration(asOf date: Date = Date()) -> TimeInterval {
        min(elapsed(asOf: date), Self.displayLimitHours * 3_600)
    }

    public func isCapped(asOf date: Date = Date()) -> Bool {
        elapsed(asOf: date) > Self.displayLimitHours * 3_600
    }

    private func elapsed(asOf date: Date) -> TimeInterval {
        max(0, (endedAt ?? date).timeIntervalSince(startedAt))
    }
}

public struct DailyAdherence: Identifiable, Sendable {
    public var id: Date { day }
    public let day: Date
    public let phase: Int
    public let states: [Habit: AdherenceState]
    public let fastingWindow: FastingWindow?
    public let checkIn: DailyCheckIn?

    public var state: AdherenceState {
        if states.values.contains(.slip) { return .slip }
        if states.values.contains(.onTarget) { return .onTarget }
        return .unlogged
    }
}

public struct AdherenceSummary: Sendable {
    public let days: [DailyAdherence]

    public init(days: [DailyAdherence]) {
        self.days = days
    }

    public var consistency: Double? {
        let observed = days.map(\.state).filter { $0 != .unlogged }
        guard !observed.isEmpty else { return nil }
        return Double(observed.filter { $0 == .onTarget }.count) / Double(observed.count)
    }
}

extension HealthStore {
    /// Daily states in the supplied calendar interval, with the phase that was
    /// actually active on each day and Intake observed by `asOf`.
    public func dailyAdherence(
        in interval: DateInterval, asOf: Date = Date(), calendar: Calendar = .current
    ) throws -> [DailyAdherence] {
        try database.read { try Self.fetchAdherence(in: interval, asOf: asOf, calendar: calendar, db: $0) }
    }

    public func dailyAdherenceUpdates(
        in interval: DateInterval, calendar: Calendar = .current
    ) -> AsyncValueObservation<[DailyAdherence]> {
        ValueObservation.tracking {
            try Self.fetchAdherence(in: interval, asOf: Date(), calendar: calendar, db: $0)
        }
        .values(in: database)
    }

    static func fetchAdherence(
        in interval: DateInterval, asOf: Date, calendar: Calendar, db: Database
    ) throws -> [DailyAdherence] {
        guard interval.duration > 0,
              var day = calendar.dateInterval(of: .day, for: interval.start),
              let previousStart = calendar.date(byAdding: .day, value: -1, to: day.start),
              let lastDay = calendar.dateInterval(of: .day, for: interval.end) else { return [] }
        let end = lastDay.start == interval.end ? lastDay.start : lastDay.end
        let intakes = try fetchEffectiveIntakes(
            in: DateInterval(start: previousStart, end: end),
            through: asOf,
            db: db
        )
        let intakesByDay = Dictionary(grouping: intakes) { calendar.startOfDay(for: $0.occurredAt) }
        let checkIns = try fetchDailyCheckIns(
            in: DateInterval(start: day.start, end: end), calendar: calendar, db: db
        )
        let checkInsByDay = Dictionary(checkIns.map { ($0.dayKey, $0) }, uniquingKeysWith: { first, _ in first })
        let transitions = try PhaseTransition.where { $0.occurredAt < end && $0.occurredAt <= asOf }
            .order { ($0.occurredAt, $0.id) }.fetchAll(db)
        var phase = 0
        var transitionIndex = transitions.startIndex
        var result: [DailyAdherence] = []
        var yesterday = previousStart
        while day.start < end {
            while transitionIndex < transitions.endIndex, transitions[transitionIndex].occurredAt < day.end {
                phase = transitions[transitionIndex].phase
                transitionIndex += 1
            }
            result.append(evaluateAdherence(
                day: day,
                phase: phase,
                intakes: intakesByDay[day.start, default: []],
                previousIntakes: intakesByDay[yesterday, default: []],
                checkIn: checkInsByDay[DailyCheckIn.key(for: day.start, calendar: calendar)],
                transitions: transitions,
                asOf: asOf
            ))
            yesterday = day.start
            guard let next = calendar.dateInterval(of: .day, for: day.end), next.start > day.start else { break }
            day = next
        }
        return result
    }

    private static func evaluateAdherence(
        day: DateInterval, phase: Int, intakes: [Intake], previousIntakes: [Intake],
        checkIn: DailyCheckIn?, transitions: [PhaseTransition], asOf: Date
    ) -> DailyAdherence {
        let activeIntakes = intakes.map {
            (intake: $0, phase: PhaseTransition.phase(at: $0.occurredAt, in: transitions))
        }
        let inferredWindow = phase >= Habit.overnightFast.rawValue
            ? fastingWindow(day: day, intakes: intakes, previousIntakes: previousIntakes, checkIn: checkIn, asOf: asOf)
            : nil
        let window = inferredWindow.flatMap { fast -> FastingWindow? in
            if !fast.isManual, let endedAt = fast.endedAt,
               PhaseTransition.phase(at: endedAt, in: transitions) < Habit.overnightFast.rawValue {
                return nil
            }
            return fast
        }
        let slips = Set(activeIntakes.flatMap { $0.intake.slipHabits(activePhase: $0.phase) })
        var states: [Habit: AdherenceState] = [:]
        for habit in Habit.active(in: phase) {
            states[habit] = checkIn?.states[habit] ?? {
                if slips.contains(habit) { return .slip }
                let scoredIntakes = activeIntakes.filter { $0.phase >= habit.rawValue }.map(\.intake)
                switch habit {
                case .liquidSugar: return .unlogged
                case .overnightFast: return fastingState(window: window, intakes: scoredIntakes, asOf: asOf)
                case .wholeFoods: return scoredIntakes.contains { $0.kind != .beverage && $0.wholeFood == true } ? .onTarget : .unlogged
                case .plantDiversity: return scoredIntakes.contains(where: \.fermentedServing) ? .onTarget : .unlogged
                }
            }()
        }
        return DailyAdherence(day: day.start, phase: phase, states: states, fastingWindow: window, checkIn: checkIn)
    }

    private static func fastingState(window: FastingWindow?, intakes: [Intake], asOf: Date) -> AdherenceState {
        let meals = intakes.filter { $0.kind == .meal }.count
        if meals > 3 { return .slip }
        guard let window, !window.isLive, window.isManual || !window.isCapped(asOf: asOf) else { return .unlogged }
        if window.duration(asOf: asOf) < FastingWindow.minimumHours * 3_600 { return .slip }
        return meals >= 2 ? .onTarget : .unlogged
    }

    private static func fastingWindow(
        day: DateInterval, intakes: [Intake], previousIntakes: [Intake], checkIn: DailyCheckIn?, asOf: Date
    ) -> FastingWindow? {
        if let start = checkIn?.fastingStartedAt, let end = checkIn?.fastingEndedAt,
           start < end, end <= asOf {
            return FastingWindow(day: day.start, startedAt: start, endedAt: end, isManual: true)
        }
        guard let last = previousIntakes.last(where: isCaloric) else { return nil }
        if let first = intakes.first(where: isCaloric) {
            return FastingWindow(day: day.start, startedAt: last.occurredAt, endedAt: first.occurredAt, isManual: false)
        }
        guard day.start <= asOf, asOf < day.end else { return nil }
        return FastingWindow(day: day.start, startedAt: last.occurredAt, endedAt: nil, isManual: false)
    }

    private static func isCaloric(_ intake: Intake) -> Bool {
        intake.kind != .beverage || intake.liquidSugar || intake.breaksFast
    }
}
