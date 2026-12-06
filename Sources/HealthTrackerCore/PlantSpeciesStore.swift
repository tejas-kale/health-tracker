import CryptoKit
import Foundation
import SQLiteData

@Table("plantSpeciesEdits")
struct PlantSpeciesEdit: Sendable {
    let id: UUID
    let speciesID: String
    var name: String?
    var mergedInto: String?
    @Column(as: [String].JSONRepresentation.self)
    var aliases: [String]

    init(speciesID: String, name: String? = nil, mergedInto: String? = nil) {
        // Devices editing the same species use the same CloudKit record.
        var bytes = Array(SHA256.hash(data: Data("health-tracker:plant:\(speciesID)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        id = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
        self.speciesID = speciesID
        self.name = name
        self.mergedInto = mergedInto
        aliases = []
    }
}

struct PlantRegistry {
    private let catalog = PlantCatalog.shared
    private let edits: [String: PlantSpeciesEdit]
    private let names: [String: String]

    init(in db: Database) throws {
        let changes = try PlantSpeciesEdit.order { $0.speciesID }.fetchAll(db)
        edits = Dictionary(changes.map { ($0.speciesID, $0) }, uniquingKeysWith: { first, _ in first })
        let catalog = PlantCatalog.shared
        let pairs = changes.flatMap { change in
            (change.aliases + [change.name].compactMap { $0 }).compactMap { name in
                catalog.sourceID(for: name).map { ($0, change.speciesID) }
            }
        }
        names = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }

    /// The query applies these redirects before grouping logged species by ID.
    var redirects: [String: String] {
        let sources = Set(edits.keys).union(names.keys)
        return Dictionary(uniqueKeysWithValues: sources.map { ($0, root(of: names[$0] ?? $0)) })
    }

    func plant(for value: String) -> PlantSpecies? {
        guard let source = catalog.sourceID(for: value) else { return nil }
        let id = root(of: names[source] ?? source)
        return plant(id: id, fallback: id == source ? value : nil)
    }

    func plant(id: String, fallback: String? = nil) -> PlantSpecies {
        let original = catalog.plant(id: id)
        let name = edits[id]?.name
            ?? original?.name
            ?? fallback.flatMap { $0.hasPrefix("custom:") ? nil : $0 }
            ?? String(id.dropFirst("custom:".count))
        return PlantSpecies(
            id: id,
            name: name,
            scientificName: original?.scientificName,
            aliases: (original?.aliases ?? []) + (edits[id]?.aliases ?? [])
        )
    }

    func search(_ query: String, limit: Int) -> [PlantSpecies] {
        let term = PlantCatalog.normalize(query)
        let candidates = catalog.species + edits.keys.map { plant(id: $0) }
        var results: [String: (plant: PlantSpecies, rank: Int)] = [:]
        for candidate in candidates {
            let labels = [candidate.name, candidate.scientificName].compactMap { $0 } + candidate.aliases
            let matches = labels.map(PlantCatalog.normalize)
            let rank: Int
            if matches.contains(term) { rank = 0 }
            else if term.isEmpty || matches.contains(where: { $0.hasPrefix(term) }) { rank = 1 }
            else if matches.contains(where: { $0.contains(term) }) { rank = 2 }
            else { continue }
            let plant = plant(id: root(of: candidate.id))
            if results[plant.id] == nil || rank < (results[plant.id]?.rank ?? .max) {
                results[plant.id] = (plant, rank)
            }
        }
        return results.values.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.plant.name.localizedStandardCompare($1.plant.name) == .orderedAscending
        }.prefix(max(0, limit)).map(\.plant)
    }

    private func root(of id: String) -> String {
        var path: [String] = []
        var current = id
        while let next = edits[current]?.mergedInto {
            // Concurrent merges on different devices can form a cycle.
            if let start = path.firstIndex(of: current) {
                return path[start...].min() ?? current
            }
            path.append(current)
            current = next
        }
        return current
    }
}

extension HealthStore {
    static func registerPlantSpeciesMigration(in migrator: inout DatabaseMigrator) {
        migrator.registerMigration("createPlantSpeciesEdits") { db in
            try db.execute(sql: """
                CREATE TABLE "plantSpeciesEdits" (
                    "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                    "speciesID" TEXT NOT NULL DEFAULT '',
                    "name" TEXT,
                    "mergedInto" TEXT,
                    "aliases" TEXT NOT NULL DEFAULT '[]'
                ) STRICT
                """)
        }
    }

    public func canonicalPlantSpecies(for values: [String]) throws -> [PlantSpecies] {
        try database.read { db in
            let registry = try PlantRegistry(in: db)
            var seen = Set<String>()
            return values.compactMap(registry.plant(for:)).filter { seen.insert($0.id).inserted }
        }
    }

    public func searchPlantSpecies(matching query: String, limit: Int = 8) throws -> [PlantSpecies] {
        try database.read { try PlantRegistry(in: $0).search(query, limit: limit) }
    }

    public func addPlantSpecies(named value: String) throws -> PlantSpecies {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return try database.write { db in
            let registry = try PlantRegistry(in: db)
            guard let plant = registry.plant(for: name) else { throw PlantSpeciesError.blankName }
            if plant.scientificName != nil { return plant }
            let edit = PlantSpeciesEdit(speciesID: plant.id, name: plant.name)
            if try PlantSpeciesEdit.find(edit.id).fetchOne(db) == nil {
                try PlantSpeciesEdit.insert { edit }.execute(db)
            }
            return plant
        }
    }

    @discardableResult
    public func renamePlantSpecies(_ id: String, to value: String) throws -> PlantSpecies {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return try database.write { db in
            let registry = try PlantRegistry(in: db)
            guard let original = registry.plant(for: id),
                  let alias = registry.plant(for: name),
                  let source = PlantCatalog.shared.sourceID(for: name) else {
                throw PlantSpeciesError.blankName
            }
            let existingName = try PlantSpeciesEdit.find(PlantSpeciesEdit(speciesID: alias.id).id).fetchOne(db)
            if alias.id != original.id, PlantCatalog.shared.plant(id: source) != nil || existingName != nil {
                throw PlantSpeciesError.nameAlreadyUsed
            }
            var edit = PlantSpeciesEdit(speciesID: original.id)
            edit = try PlantSpeciesEdit.find(edit.id).fetchOne(db) ?? edit
            if let previous = edit.name, previous != name, !edit.aliases.contains(previous) {
                edit.aliases.append(previous)
            }
            edit.name = name
            try PlantSpeciesEdit.upsert { edit }.execute(db)
            return try PlantRegistry(in: db).plant(id: original.id)
        }
    }

    public func mergePlantSpecies(_ id: String, into destination: String) throws {
        try database.write { db in
            let registry = try PlantRegistry(in: db)
            guard let source = registry.plant(for: id), let target = registry.plant(for: destination),
                  source.id != target.id else { return }
            var edit = PlantSpeciesEdit(speciesID: source.id, name: source.name)
            edit = try PlantSpeciesEdit.find(edit.id).fetchOne(db) ?? edit
            edit.mergedInto = target.id
            try PlantSpeciesEdit.upsert { edit }.execute(db)
        }
    }

    private enum PlantSpeciesError: LocalizedError {
        case blankName
        case nameAlreadyUsed

        var errorDescription: String? {
            switch self {
            case .blankName: "Enter a Plant Species name."
            case .nameAlreadyUsed: "That name belongs to an existing Plant Species. Use Merge to combine them."
            }
        }
    }
}
