import Foundation
import SQLiteData

@Table("programs")
public struct Program: Sendable, Identifiable {
    public static let singletonID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))

    public let id: UUID
    public var phase: Int
    public var startedAt: Date
    public var phaseStartedAt: Date

    public var isInMaintenance: Bool { phase == 5 }

    public var phaseTitle: String {
        isInMaintenance ? "Maintenance" : "Phase \(phase)"
    }

    public var currentHabit: String {
        switch phase {
        case 1: "Remove sweetened drinks"
        case 2: "Fast overnight and skip snacks"
        case 3: "Choose whole foods and natural fats"
        case 4: "Eat a variety of plants and fermented foods"
        default: "Keep all four Habits active"
        }
    }

    public func phaseDay(on date: Date, calendar: Calendar = .current) -> Int {
        let start = calendar.startOfDay(for: phaseStartedAt)
        let today = calendar.startOfDay(for: date)
        return Swift.max(1, (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1)
    }
}
