import Foundation
import SQLiteData

@Table("stateOfMind")
public struct StateOfMind: Sendable, Identifiable {
    public let id: UUID
    public var timestamp: Date
    public var kind: Int
    public var valence: Double
    public var classification: Int
    public var labelValues: String
    public var associationValues: String
    public var sourceValue: String
    public var hkUUID: UUID

    public init(
        hkUUID: UUID,
        timestamp: Date,
        kind: Int,
        valence: Double,
        classification: Int,
        labels: [Int] = [],
        associations: [Int] = []
    ) {
        self.id = hkUUID
        self.hkUUID = hkUUID
        self.timestamp = timestamp
        self.kind = kind
        self.valence = valence
        self.classification = classification
        self.labelValues = labels.map(String.init).joined(separator: ",")
        self.associationValues = associations.map(String.init).joined(separator: ",")
        self.sourceValue = HealthRecordSource.healthkit.rawValue
    }

    public var feeling: String {
        Self.name(for: classification, in: Self.classifications) ?? "State of Mind"
    }

    public var labels: [String] {
        Self.names(for: labelValues, in: Self.labelNames)
    }

    public var associations: [String] {
        Self.names(for: associationValues, in: Self.associationNames)
    }

    private static func names(for values: String, in names: [String]) -> [String] {
        values.split(separator: ",").compactMap { value in
            Int(value).flatMap { name(for: $0, in: names) }
        }
    }

    private static func name(for value: Int, in names: [String]) -> String? {
        guard value > 0, value <= names.count else { return nil }
        return names[value - 1]
    }

    private static let classifications = [
        "Very unpleasant", "Unpleasant", "Slightly unpleasant", "Neutral",
        "Slightly pleasant", "Pleasant", "Very pleasant",
    ]

    private static let labelNames = [
        "Amazed", "Amused", "Angry", "Anxious", "Ashamed", "Brave", "Calm",
        "Content", "Disappointed", "Discouraged", "Disgusted", "Embarrassed",
        "Excited", "Frustrated", "Grateful", "Guilty", "Happy", "Hopeless",
        "Irritated", "Jealous", "Joyful", "Lonely", "Passionate", "Peaceful",
        "Proud", "Relieved", "Sad", "Scared", "Stressed", "Surprised", "Worried",
        "Annoyed", "Confident", "Drained", "Hopeful", "Indifferent", "Overwhelmed", "Satisfied",
    ]

    private static let associationNames = [
        "Community", "Current events", "Dating", "Education", "Family", "Fitness",
        "Friends", "Health", "Hobbies", "Identity", "Money", "Partner", "Self-care",
        "Spirituality", "Tasks", "Travel", "Work", "Weather",
    ]
}
