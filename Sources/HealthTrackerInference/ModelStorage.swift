import Foundation
import HealthTrackerCore
import HuggingFace
import Security

struct ModelStorage: Sendable {
    private static let readyMarker = ".ready"
    let supportDirectory: URL?

    func directory(for repository: HealthModelRepository) throws -> URL {
        try root()
            .appending(path: repository.owner, directoryHint: .isDirectory)
            .appending(path: repository.name, directoryHint: .isDirectory)
    }

    func isDownloaded(at directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: Self.readyMarker).path)
    }

    func byteCount(at directory: URL) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var size: Int64 = 0
        for case let file as URL in files {
            if let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true {
                size += Int64(values.fileSize ?? 0)
            }
        }
        return size
    }

    func download(
        repository: HealthModelRepository,
        bearerToken: String?,
        progress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws {
        let fileManager = FileManager.default
        let destination = try directory(for: repository)
        guard !isDownloaded(at: destination) else {
            await progress(1)
            return
        }
        guard let repoID = Repo.ID(rawValue: repository.rawValue) else { throw ModelSetupFailure.invalidRepository }

        let parent = destination.deletingLastPathComponent()
        let staging = parent.appending(path: ".download-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: staging) }

        let client = HubClient(host: HubClient.defaultHost, bearerToken: bearerToken, cache: nil)
        _ = try await client.downloadSnapshot(
            of: repoID,
            to: staging,
            matching: ["*.safetensors", "*.json", "*.jinja", "*.model"],
            maxConcurrentDownloads: 2,
            progressHandler: { update in progress(update.fractionCompleted) }
        )
        try Task.checkCancellation()
        try validateWeights(in: staging)
        try Data().write(to: staging.appending(path: Self.readyMarker), options: .atomic)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: destination)
        }
        await progress(1)
    }

    private func root() throws -> URL {
        var directory = try (supportDirectory ?? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ).appending(path: "Health Tracker", directoryHint: .isDirectory))
            .appending(path: "Models", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }

    private func validateWeights(in directory: URL) throws {
        let fileManager = FileManager.default
        let required = ["config.json", "tokenizer.json", "tokenizer_config.json"]
        guard required.allSatisfy({ fileManager.fileExists(atPath: directory.appending(path: $0).path) }) else {
            throw ModelSetupFailure.incompleteDownload
        }
        let contents = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
        guard contents.contains(where: { $0.pathExtension == "safetensors" }) else {
            throw ModelSetupFailure.incompleteDownload
        }
    }
}

public enum ModelSetupFailure: LocalizedError, Equatable, Sendable {
    case invalidRepository
    case incompleteDownload
    case keychain(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository: "Enter a Hugging Face model ID in owner/model format."
        case .incompleteDownload: "The repository is missing model weights or tokenizer files."
        case .keychain(let status): "The Hugging Face token couldn’t be accessed in Keychain (\(status))."
        }
    }
}

enum ModelToken {
    private static var identity: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.tejaskale.healthtracker.huggingface",
            kSecAttrAccount as String: "HF_TOKEN",
            kSecAttrSynchronizable as String: false,
        ]
    }

    static func read() throws -> String? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw ModelSetupFailure.keychain(status) }
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func write(_ value: String?) throws {
        guard let value else {
            let status = SecItemDelete(identity as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw ModelSetupFailure.keychain(status)
            }
            return
        }

        let bytes = Data(value.utf8)
        let update = [kSecValueData as String: bytes] as CFDictionary
        let status = SecItemUpdate(identity as CFDictionary, update)
        guard status == errSecItemNotFound else {
            guard status == errSecSuccess else { throw ModelSetupFailure.keychain(status) }
            return
        }

        var item = identity
        item[kSecValueData as String] = bytes
        #if os(iOS)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw ModelSetupFailure.keychain(added) }
    }
}
