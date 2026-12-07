import Foundation

public enum NudgeKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case dailyCheckIn, dinner, plantSpecies, waist, weeklyReview

    public var id: Self { self }

    public var title: String {
        switch self {
        case .dailyCheckIn: "Daily Check-In"
        case .dinner: "Kitchen closed"
        case .plantSpecies: "Plant Species"
        case .waist: "Waist Circumference"
        case .weeklyReview: "Weekly Review"
        }
    }

    public var defaultTime: NudgeClockTime {
        switch self {
        case .dailyCheckIn: .init(hour: 20, minute: 30)
        case .dinner: .init(hour: 18, minute: 45)
        case .plantSpecies: .init(hour: 15, minute: 0)
        case .waist: .init(hour: 9, minute: 0)
        case .weeklyReview: .init(hour: 20, minute: 0)
        }
    }

    public var weekday: Int? {
        switch self {
        case .plantSpecies: 5
        case .waist, .weeklyReview: 1
        case .dailyCheckIn, .dinner: nil
        }
    }

    fileprivate var minimumPhase: Int {
        switch self {
        case .dinner: Habit.overnightFast.rawValue
        case .plantSpecies: Habit.plantDiversity.rawValue
        case .dailyCheckIn, .waist, .weeklyReview: 1
        }
    }
}

public struct NudgeClockTime: Codable, Equatable, Sendable {
    public let hour: Int
    public let minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour.clamped(to: 0...23)
        self.minute = minute.clamped(to: 0...59)
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        self.init(hour: components.hour ?? 0, minute: components.minute ?? 0)
    }

    public func date(on day: Date, calendar: Calendar = .current) -> Date? {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
    }

    fileprivate var minutesSinceMidnight: Int { hour * 60 + minute }
}

public struct NudgeQuietHours: Codable, Equatable, Sendable {
    public var startsAt: NudgeClockTime
    public var endsAt: NudgeClockTime

    public init(
        startsAt: NudgeClockTime = .init(hour: 21, minute: 30),
        endsAt: NudgeClockTime = .init(hour: 7, minute: 30)
    ) {
        self.startsAt = startsAt
        self.endsAt = endsAt
    }

    public func nextAllowedTime(_ date: Date, calendar: Calendar = .current) -> Date? {
        let minute = NudgeClockTime(date, calendar: calendar).minutesSinceMidnight
        let start = startsAt.minutesSinceMidnight
        let end = endsAt.minutesSinceMidnight
        if start == end { return date }
        if start < end {
            return (start..<end).contains(minute) ? endsAt.date(on: date, calendar: calendar) : date
        }
        if minute < end { return endsAt.date(on: date, calendar: calendar) }
        if minute >= start {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date)) else { return nil }
            return endsAt.date(on: nextDay, calendar: calendar)
        }
        return date
    }
}

public struct NudgePreferences: Codable, Equatable, Sendable {
    public var quietHours = NudgeQuietHours()
    private var disabled: Set<NudgeKind> = []
    private var times: [NudgeKind: NudgeClockTime] = [:]

    public init() {}

    public func isEnabled(_ kind: NudgeKind) -> Bool { !disabled.contains(kind) }

    public mutating func setEnabled(_ enabled: Bool, for kind: NudgeKind) {
        if enabled { disabled.remove(kind) }
        else { disabled.insert(kind) }
    }

    public func time(for kind: NudgeKind) -> NudgeClockTime { times[kind] ?? kind.defaultTime }

    public mutating func setTime(_ time: NudgeClockTime, for kind: NudgeKind) { times[kind] = time }
}

public struct NudgeDayState: Equatable, Sendable {
    public let phase: Int
    public let hasCheckIn: Bool
    public let hasDinner: Bool
    public let plantCount: Int
    public let hasWaist: Bool
    public let hasWeeklyReview: Bool

    public init(
        phase: Int,
        hasCheckIn: Bool = false,
        hasDinner: Bool = false,
        plantCount: Int = 0,
        hasWaist: Bool = false,
        hasWeeklyReview: Bool = false
    ) {
        self.phase = phase
        self.hasCheckIn = hasCheckIn
        self.hasDinner = hasDinner
        self.plantCount = plantCount
        self.hasWaist = hasWaist
        self.hasWeeklyReview = hasWeeklyReview
    }

    public func isComplete(_ kind: NudgeKind) -> Bool {
        switch kind {
        case .dailyCheckIn: hasCheckIn
        case .dinner: hasDinner
        case .plantSpecies: plantCount >= 15
        case .waist: hasWaist
        case .weeklyReview: hasWeeklyReview
        }
    }

    public func permits(_ kind: NudgeKind) -> Bool {
        phase >= kind.minimumPhase && !isComplete(kind)
    }
}

public struct NudgeOccurrence: Codable, Equatable, Identifiable, Sendable {
    public static let identifierPrefix = "health-tracker.nudge."
    public let id: String
    public let kind: NudgeKind
    public let day: Date
    public let delivery: Date
    public let scheduledTime: Date?

    public init(id: String, kind: NudgeKind, day: Date, delivery: Date, scheduledTime: Date? = nil) {
        self.id = id
        self.kind = kind
        self.day = day
        self.delivery = delivery
        self.scheduledTime = scheduledTime
    }

    public func snoozed(from date: Date, quietHours: NudgeQuietHours, calendar: Calendar) -> Self? {
        guard let delivery = quietHours.nextAllowedTime(date.addingTimeInterval(3_600), calendar: calendar) else { return nil }
        return .init(
            id: Self.identifierPrefix + "snooze." + UUID().uuidString,
            kind: kind, day: day, delivery: delivery, scheduledTime: scheduledTime
        )
    }

    public func defaultLogTime(asOf now: Date, fallbackTime: NudgeClockTime, calendar: Calendar = .current) -> Date {
        if calendar.isDate(day, inSameDayAs: now) { return now }
        return scheduledTime ?? fallbackTime.date(on: day, calendar: calendar) ?? day
    }
}

public enum NudgeScheduler {
    public static func occurrences(
        after date: Date,
        preferences: NudgePreferences,
        calendar: Calendar = .current,
        days: Int = 14,
        stateForDay: (Date) throws -> NudgeDayState
    ) rethrows -> [NudgeOccurrence] {
        let today = calendar.startOfDay(for: date)
        let enabled = NudgeKind.allCases.filter { preferences.isEnabled($0) }
        return try (0..<max(0, days)).flatMap { offset -> [NudgeOccurrence] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return [] }
            let weekday = calendar.component(.weekday, from: day)
            let candidates = enabled.filter { $0.weekday == nil || $0.weekday == weekday }
            guard !candidates.isEmpty else { return [] }
            let state = try stateForDay(day)
            return candidates.compactMap { kind in
                guard state.permits(kind), let time = preferences.time(for: kind).date(on: day, calendar: calendar),
                      let delivery = preferences.quietHours.nextAllowedTime(time, calendar: calendar), delivery > date else { return nil }
                let id = NudgeOccurrence.identifierPrefix + "\(kind.rawValue).\(Int64(day.timeIntervalSince1970))"
                return NudgeOccurrence(id: id, kind: kind, day: day, delivery: delivery, scheduledTime: time)
            }
        }
        .sorted { ($0.delivery, $0.id) < ($1.delivery, $1.id) }
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
