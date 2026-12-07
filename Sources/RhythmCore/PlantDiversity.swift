import Foundation
public import GRDB
import SQLiteData

public struct PlantDiversity: Sendable {
    public let week: DateInterval
    public let logged: [PlantSpecies]
    public let suggestions: [PlantSpecies]
    public let fermentedServingToday: Bool

    public var count: Int { logged.count }

    public static let target = 20...30

    public static func week(containing date: Date, calendar: Calendar = .current) -> DateInterval {
        var mondayCalendar = calendar
        mondayCalendar.firstWeekday = 2
        return mondayCalendar.dateInterval(of: .weekOfYear, for: date)
            ?? DateInterval(start: mondayCalendar.startOfDay(for: date), duration: 0)
    }
}

extension HealthStore {
    static func preparePlantSpeciesQueries(_ db: Database) {
        db.add(function: DatabaseFunction("plant_species_source_id", argumentCount: 1, pure: true) { values in
            guard let name = String.fromDatabaseValue(values[0]) else { return nil }
            return PlantCatalog.shared.sourceID(for: name)
        })
    }

    public func plantDiversity(
        on date: Date = Date(),
        calendar: Calendar = .current,
        savedDishPlants: [String] = []
    ) throws -> PlantDiversity {
        try database.read { try Self.fetchPlantDiversity(on: date, calendar: calendar, savedDishPlants: savedDishPlants, in: $0) }
    }

    public func plantDiversityUpdates(
        on date: Date = Date(),
        calendar: Calendar = .current,
        savedDishPlants: [String] = []
    ) -> AsyncValueObservation<PlantDiversity> {
        ValueObservation.tracking {
            try Self.fetchPlantDiversity(on: date, calendar: calendar, savedDishPlants: savedDishPlants, in: $0)
        }
        .values(in: database)
    }

    static func fetchPlantDiversity(
        on date: Date,
        calendar: Calendar,
        savedDishPlants: [String],
        in db: Database
    ) throws -> PlantDiversity {
        let week = PlantDiversity.week(containing: date, calendar: calendar)
        let registry = try PlantRegistry(in: db)
        let redirects = String(decoding: try JSONEncoder().encode(registry.redirects), as: UTF8.self)
        let logged = try fetchDistinctPlants(in: week, registry: registry, redirects: redirects, db: db)
        let recentStart = calendar.date(byAdding: .weekOfYear, value: -4, to: week.start) ?? week.start
        let recent = try fetchDistinctPlants(
            in: DateInterval(start: recentStart, end: week.start),
            registry: registry,
            redirects: redirects,
            db: db
        )
        let saved = savedDishPlants.compactMap(registry.plant(for:))
        var seen = Set(logged.map(\.id))
        let suggestions = (saved + recent).filter { seen.insert($0.id).inserted }.prefix(6)

        let day = calendar.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 0)
        let fermentedServingToday = try #sql("""
            SELECT EXISTS(
                SELECT 1 FROM "effectiveIntakes"
                WHERE "fermentedServing" = 1 AND "occurredAt" >= \(day.start) AND "occurredAt" < \(day.end)
            )
            """, as: Bool.self)
            .fetchOne(db) ?? false
        return PlantDiversity(
            week: week,
            logged: logged.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending },
            suggestions: Array(suggestions),
            fermentedServingToday: fermentedServingToday
        )
    }

    private static func fetchDistinctPlants(
        in interval: DateInterval,
        registry: PlantRegistry,
        redirects: String,
        db: Database
    ) throws -> [PlantSpecies] {
        try #sql("""
            WITH item_ids AS (
                SELECT plant_species_source_id(ingredient.value) AS id, ingredient.value AS name, intake.occurredAt
                FROM effectiveIntakes AS intake
                JOIN json_each(intake.plantSpecies) AS ingredient ON ingredient.type = 'text'
                WHERE intake.occurredAt >= \(interval.start) AND intake.occurredAt < \(interval.end)
            )
            SELECT coalesce(redirect.value, item.id) AS canonicalID, MIN(item.name) AS sample
            FROM item_ids AS item
            LEFT JOIN json_each(\(bind: redirects)) AS redirect ON redirect.key = item.id
            WHERE item.id IS NOT NULL
            GROUP BY canonicalID
            ORDER BY MAX(item.occurredAt) DESC, canonicalID
            """, as: PlantLogMatch.self)
        .fetchAll(db)
        .map { registry.plant(id: $0.id, fallback: $0.sample) }
    }
}

@Selection
private struct PlantLogMatch {
    let id: String
    let sample: String
}
