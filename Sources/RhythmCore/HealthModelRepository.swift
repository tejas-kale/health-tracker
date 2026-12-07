import Foundation

/// A Hugging Face owner and model name, safe to use as local path components.
public struct HealthModelRepository: RawRepresentable, Hashable, Sendable {
    public static let iPhone = HealthModelRepository(owner: "nativ-community", name: "medgemma-2-E4B-it-4bit")
    public static let mac = HealthModelRepository(owner: "nativ-community", name: "medgemma-2-26B-A4B-it-4bit")

    public static var platformDefault: Self {
        #if os(iOS)
        .iPhone
        #else
        .mac
        #endif
    }

    public let owner: String
    public let name: String
    public var rawValue: String { "\(owner)/\(name)" }

    public init?(rawValue: String) {
        let components = rawValue.split(separator: "/", omittingEmptySubsequences: false)
        guard components.count == 2, components.allSatisfy(Self.isValidComponent) else { return nil }
        self.init(owner: String(components[0]), name: String(components[1]))
    }

    private init(owner: String, name: String) {
        self.owner = owner
        self.name = name
    }

    private static func isValidComponent(_ value: Substring) -> Bool {
        guard (1...96).contains(value.utf8.count),
              value.first != ".", value.last != ".", value.first != "-", value.last != "-",
              !value.contains(".."), !value.contains("--") else { return false }
        return value.utf8.allSatisfy { byte in
            switch byte {
            case 45, 46, 48...57, 65...90, 95, 97...122: true
            default: false
            }
        }
    }
}
