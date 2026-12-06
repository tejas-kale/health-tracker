import Foundation
import HealthTrackerCore
import Testing

@Test func catalogResolvesCommonNamesToACanonicalSpecies() throws {
    let catalog = PlantCatalog.shared
    #expect((200...300).contains(catalog.species.count))
    let spinach = try #require(catalog.species.first { $0.name == "Spinach" })
    #expect(catalog.sourceID(for: " Baby Spinach ") == spinach.id)
    #expect(catalog.sourceID(for: "palak") == spinach.id)
    #expect(catalog.sourceID(for: "Spinacia oleracea") == spinach.id)
    #expect(catalog.sourceID(for: "toor dal") == catalog.sourceID(for: "pigeon pea"))
    #expect(catalog.sourceID(for: "coffee") != catalog.sourceID(for: "tea"))
}

@Test func plantDiversityCountsUniqueSpeciesAcrossTheLocalMondayToSundayWeek() throws {
    let (store, directory) = try plantStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Berlin"))
    let beforeMonday = try Date.ISO8601FormatStyle().parse("2026-03-22T22:59:59Z")
    let monday = try Date.ISO8601FormatStyle().parse("2026-03-22T23:00:00Z")
    let lastSunday = try Date.ISO8601FormatStyle().parse("2026-03-29T21:59:59Z")
    let nextMonday = try Date.ISO8601FormatStyle().parse("2026-03-29T22:00:00Z")

    try store.saveIntake(Intake(occurredAt: beforeMonday, plantSpecies: ["Pear"]))
    try store.saveIntake(Intake(occurredAt: monday, plantSpecies: ["Baby Spinach", "Chana Dal"]))
    try store.saveIntake(Intake(occurredAt: lastSunday, plantSpecies: ["Spinach", "Chickpea", "Rye"]))
    try store.saveIntake(Intake(occurredAt: nextMonday, plantSpecies: ["Apple"]))

    let summary = try store.plantDiversity(on: lastSunday, calendar: calendar)
    #expect(summary.week.start == monday)
    #expect(summary.week.end == nextMonday)
    #expect(summary.count == 3)
    #expect(Set(summary.logged.map(\.name)) == ["Spinach", "Chickpea", "Rye"])
    #expect(summary.suggestions.map(\.name) == ["Pear"])
    #expect(try store.plantDiversity(on: nextMonday, calendar: calendar).logged.map(\.name) == ["Apple"])
}

private func plantStore() throws -> (HealthStore, URL) {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    return (try HealthStore(databaseURL: directory.appending(path: "journal.sqlite")), directory)
}

@Test func renamingAndMergingSpeciesPreservesHistoricalIntake() throws {
    let (store, directory) = try plantStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let timestamp = try Date.ISO8601FormatStyle().parse("2026-03-26T13:00:00Z")
    let custom = try store.addPlantSpecies(named: "Garden spinach")
    let spinach = try #require(try store.canonicalPlantSpecies(for: ["spinach"]).first)
    try store.saveIntake(Intake(
        occurredAt: timestamp,
        plantSpecies: [custom.id, "garden spinach", "palak"]
    ))
    #expect(try store.plantDiversity(on: timestamp).count == 2)

    let renamed = try store.renamePlantSpecies(custom.id, to: "Spinach from the balcony")
    #expect(renamed.id == custom.id)
    #expect(try store.plantDiversity(on: timestamp).logged.contains(renamed))
    #expect(try store.canonicalPlantSpecies(for: ["Spinach from the balcony"]) == [renamed])

    try store.mergePlantSpecies(custom.id, into: spinach.id)
    #expect(try store.plantDiversity(on: timestamp).logged == [spinach])
    #expect(try store.canonicalPlantSpecies(for: [custom.id, "Spinach from the balcony", "baby spinach"]) == [spinach])
    let week = PlantDiversity.week(containing: timestamp)
    #expect(try store.intakes(in: week).first?.plantSpecies == [custom.id, "garden spinach", "palak"])
}

@Test func dailyFermentedServingIsIndependentOfPlantDiversity() throws {
    let (store, directory) = try plantStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let monday = try Date.ISO8601FormatStyle().parse("2026-03-23T09:00:00Z")
    let tuesday = try Date.ISO8601FormatStyle().parse("2026-03-24T09:00:00Z")
    try store.saveIntake(Intake(
        occurredAt: monday,
        label: "Idli",
        fermentedServing: false,
        plantSpecies: ["rice", "urad"]
    ))
    try store.saveIntake(Intake(occurredAt: tuesday, label: "Plain dahi", fermentedServing: true))

    let mondaySummary = try store.plantDiversity(on: monday, calendar: calendar, savedDishPlants: ["toor dal", "rice"])
    #expect(mondaySummary.count == 2)
    #expect(!mondaySummary.fermentedServingToday)
    #expect(mondaySummary.suggestions.map(\.name) == ["Pigeon pea"])
    #expect(try store.plantDiversity(on: tuesday, calendar: calendar).fermentedServingToday)
}
