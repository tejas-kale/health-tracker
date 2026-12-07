import Foundation

public struct PlantSpecies: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public var name: String
    public let scientificName: String?
    public let aliases: [String]
}

public struct PlantCatalog: Sendable {
    public static let shared = PlantCatalog()

    public let species: [PlantSpecies]

    private let byID: [String: PlantSpecies]
    private let byAlias: [String: String]

    private init() {
        let catalog: [PlantSpecies]
        do {
            guard let url = Bundle.module.url(forResource: "PlantSpecies", withExtension: "json") else {
                throw CocoaError(.fileNoSuchFile)
            }
            catalog = try JSONDecoder().decode([PlantSpecies].self, from: Data(contentsOf: url))
        } catch {
            assertionFailure("Could not load the bundled Plant Species catalog: \(error)")
            catalog = []
        }

        species = catalog
        byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
        var aliases: [String: String] = [:]
        for plant in catalog {
            for name in [plant.name, plant.scientificName].compactMap({ $0 }) + plant.aliases {
                aliases[Self.normalize(name)] = plant.id
            }
        }
        byAlias = aliases
    }

    /// Accepts both stable IDs and species names from older Intake records or extraction results.
    public func sourceID(for value: String) -> String? {
        let name = Self.normalize(value)
        guard !name.isEmpty else { return nil }
        if byID[name] != nil || name.hasPrefix("custom:") { return name }
        return byAlias[name] ?? "custom:\(name)"
    }

    func plant(id: String) -> PlantSpecies? {
        byID[id]
    }

    static func normalize(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .split(whereSeparator: \.isWhitespace)
        .joined(separator: " ")
    }
}
