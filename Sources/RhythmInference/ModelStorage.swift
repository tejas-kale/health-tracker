import Foundation
import RhythmCore
import Security

public struct ModelDownloadProgress: Equatable, Sendable {
    public let downloadedBytes: Int64
    public let totalBytes: Int64
    public let completedFiles: Int
    public let totalFiles: Int

    public init(downloadedBytes: Int64, totalBytes: Int64, completedFiles: Int, totalFiles: Int) {
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.completedFiles = completedFiles
        self.totalFiles = totalFiles
    }

    public var fractionCompleted: Double {
        if totalBytes > 0 {
            return min(1, max(0, Double(downloadedBytes) / Double(totalBytes)))
        }
        if totalFiles > 0 {
            return min(1, max(0, Double(completedFiles) / Double(totalFiles)))
        }
        return 0
    }
}

struct ModelPartialDownloadInfo: Equatable, Sendable {
    let downloadedBytes: Int64
    let totalBytes: Int64
}

struct ModelStorage: Sendable {
    private static let readyMarker = ".ready"
    private static let manifestFileName = ".manifest.json"
    private static let allowedExtensions: Set<String> = ["safetensors", "json", "jinja", "model"]
    private static let hubHost = "https://huggingface.co"

    let supportDirectory: URL?

    func directory(for repository: HealthModelRepository) throws -> URL {
        try root()
            .appending(path: repository.owner, directoryHint: .isDirectory)
            .appending(path: repository.name, directoryHint: .isDirectory)
    }

    func stagingDirectory(for repository: HealthModelRepository) throws -> URL {
        try root()
            .appending(path: repository.owner, directoryHint: .isDirectory)
            .appending(path: ".\(repository.name).staging", directoryHint: .isDirectory)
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

    func partialDownloadInfo(for repository: HealthModelRepository) -> ModelPartialDownloadInfo? {
        guard let staging = try? stagingDirectory(for: repository),
              FileManager.default.fileExists(atPath: staging.path) else { return nil }
        let downloaded = byteCount(at: staging)
        let manifest = readManifest(in: staging)
        let total = manifest?.totalBytes ?? 0
        guard downloaded > 0 || manifest != nil else { return nil }
        return ModelPartialDownloadInfo(downloadedBytes: downloaded, totalBytes: total)
    }

    func discardPartialDownload(for repository: HealthModelRepository) throws {
        let staging = try stagingDirectory(for: repository)
        if FileManager.default.fileExists(atPath: staging.path) {
            try FileManager.default.removeItem(at: staging)
        }
    }

    func deleteDownloadedModel(for repository: HealthModelRepository) throws {
        let destination = try directory(for: repository)
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try discardPartialDownload(for: repository)
    }

    func download(
        repository: HealthModelRepository,
        bearerToken: String?,
        progress: @escaping @MainActor @Sendable (ModelDownloadProgress) -> Void
    ) async throws {
        let fileManager = FileManager.default
        let destination = try directory(for: repository)
        if isDownloaded(at: destination) {
            let bytes = byteCount(at: destination)
            await progress(ModelDownloadProgress(downloadedBytes: bytes, totalBytes: bytes, completedFiles: 1, totalFiles: 1))
            return
        }

        let staging = try stagingDirectory(for: repository)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)

        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }

        let files = try await fetchRepositoryFiles(repository: repository, bearerToken: bearerToken, session: session)
        guard !files.isEmpty else { throw ModelSetupFailure.incompleteDownload }

        let totalBytes = files.reduce(Int64(0)) { $0 + $1.size }
        let manifest = DownloadManifest(repository: repository.rawValue, totalBytes: totalBytes, files: files)
        try writeManifest(manifest, in: staging)

        // Compute bytes and files already completed or partially downloaded on disk.
        var completedFiles = 0
        var downloadedBytes: Int64 = 0
        for file in files {
            let finalURL = try safeFileURL(in: staging, relativePath: file.path)
            if let existingSize = regularFileSize(at: finalURL),
               file.size == 0 || existingSize == file.size {
                completedFiles += 1
                downloadedBytes += existingSize
            } else {
                let partURL = partFileURL(for: finalURL)
                if let partialSize = regularFileSize(at: partURL) {
                    if file.size > 0 && partialSize > file.size {
                        try? fileManager.removeItem(at: partURL)
                    } else {
                        downloadedBytes += partialSize
                    }
                }
            }
        }

        await progress(ModelDownloadProgress(
            downloadedBytes: downloadedBytes,
            totalBytes: totalBytes,
            completedFiles: completedFiles,
            totalFiles: files.count
        ))

        // Download smaller config/tokenizer files first, then weight shards.
        let orderedFiles = files.sorted { lhs, rhs in
            let lhsWeight = lhs.path.lowercased().hasSuffix(".safetensors")
            let rhsWeight = rhs.path.lowercased().hasSuffix(".safetensors")
            if lhsWeight != rhsWeight { return !lhsWeight }
            return lhs.path < rhs.path
        }

        for file in orderedFiles {
            try Task.checkCancellation()
            let finalURL = try safeFileURL(in: staging, relativePath: file.path)
            if let existingSize = regularFileSize(at: finalURL),
               file.size == 0 || existingSize == file.size {
                continue
            }

            let partURL = partFileURL(for: finalURL)
            try fileManager.createDirectory(at: finalURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            let existingPartBytes = regularFileSize(at: partURL) ?? 0
            let baselineBytes = downloadedBytes - existingPartBytes
            let completedFilesSnapshot = completedFiles
            let totalFilesCount = files.count

            let finalFileBytes = try await downloadFileResumable(
                file: file,
                repository: repository,
                to: partURL,
                existingBytes: existingPartBytes,
                bearerToken: bearerToken
            ) { currentFileBytes in
                let currentTotal = baselineBytes + currentFileBytes
                Task { @MainActor in
                    progress(ModelDownloadProgress(
                        downloadedBytes: currentTotal,
                        totalBytes: totalBytes,
                        completedFiles: completedFilesSnapshot,
                        totalFiles: totalFilesCount
                    ))
                }
            }

            try Task.checkCancellation()
            if fileManager.fileExists(atPath: finalURL.path) {
                try fileManager.removeItem(at: finalURL)
            }
            try fileManager.moveItem(at: partURL, to: finalURL)

            completedFiles += 1
            downloadedBytes = baselineBytes + finalFileBytes
            await progress(ModelDownloadProgress(
                downloadedBytes: downloadedBytes,
                totalBytes: totalBytes,
                completedFiles: completedFiles,
                totalFiles: files.count
            ))
        }

        try Task.checkCancellation()
        try validateWeights(in: staging)
        try? fileManager.removeItem(at: staging.appending(path: Self.manifestFileName))
        try Data().write(to: staging.appending(path: Self.readyMarker), options: .atomic)
        if fileManager.fileExists(atPath: destination.path) {
            _ = try fileManager.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fileManager.moveItem(at: staging, to: destination)
        }
        await progress(ModelDownloadProgress(
            downloadedBytes: totalBytes > 0 ? totalBytes : downloadedBytes,
            totalBytes: totalBytes > 0 ? totalBytes : downloadedBytes,
            completedFiles: files.count,
            totalFiles: files.count
        ))
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        return URLSession(configuration: config)
    }

    private func fetchRepositoryFiles(
        repository: HealthModelRepository,
        bearerToken: String?,
        session: URLSession
    ) async throws -> [RemoteRepoFile] {
        guard let url = URL(string: "\(Self.hubHost)/api/models/\(repository.rawValue)/tree/main?recursive=true") else {
            throw ModelSetupFailure.invalidRepository
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ModelSetupFailure.networkError("Unexpected response from Hugging Face.")
        }
        try validateHTTPStatus(http.statusCode)

        let entries = try JSONDecoder().decode([HubTreeEntry].self, from: data)
        return entries.compactMap { entry -> RemoteRepoFile? in
            guard entry.type == "file" else { return nil }
            let ext = (entry.path as NSString).pathExtension.lowercased()
            guard Self.allowedExtensions.contains(ext) else { return nil }
            let size = entry.lfs?.size ?? entry.size ?? 0
            return RemoteRepoFile(path: entry.path, size: size)
        }
    }

    private func downloadFileResumable(
        file: RemoteRepoFile,
        repository: HealthModelRepository,
        to partURL: URL,
        existingBytes: Int64,
        bearerToken: String?,
        onBytes: @escaping @Sendable (Int64) -> Void
    ) async throws -> Int64 {
        let encodedPath = file.path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        guard let url = URL(string: "\(Self.hubHost)/\(repository.rawValue)/resolve/main/\(encodedPath)") else {
            throw ModelSetupFailure.invalidRepository
        }

        var resumeOffset = existingBytes
        for attempt in 1...2 {
            try Task.checkCancellation()
            let downloader = ResumableFileDownloader(
                url: url,
                destinationPartURL: partURL,
                resumeOffset: resumeOffset,
                bearerToken: bearerToken,
                onBytes: onBytes
            )
            switch try await downloader.run() {
            case .completed(let bytes):
                return bytes
            case .retryFromZero where resumeOffset > 0 && attempt == 1:
                try? FileManager.default.removeItem(at: partURL)
                resumeOffset = 0
            case .retryFromZero:
                throw ModelSetupFailure.networkError("Hugging Face rejected the resume range.")
            }
        }
        throw ModelSetupFailure.networkError("The file download could not be completed.")
    }

    private func validateHTTPStatus(_ statusCode: Int) throws {
        switch statusCode {
        case 200, 206:
            return
        case 401, 403:
            throw ModelSetupFailure.unauthorized
        case 404:
            throw ModelSetupFailure.repositoryNotFound
        default:
            throw ModelSetupFailure.networkError("Hugging Face returned HTTP \(statusCode).")
        }
    }

    private func safeFileURL(in root: URL, relativePath: String) throws -> URL {
        let components = relativePath.split(separator: "/")
        guard !components.isEmpty,
              components.allSatisfy({ $0 != "." && $0 != ".." && !$0.isEmpty }) else {
            throw ModelSetupFailure.invalidRepository
        }
        return components.reduce(root) { url, component in
            url.appending(path: String(component), directoryHint: .notDirectory)
        }
    }

    private func partFileURL(for finalURL: URL) -> URL {
        finalURL.appendingPathExtension("part")
    }

    private func regularFileSize(at url: URL) -> Int64? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize else { return nil }
        return Int64(size)
    }

    private func readManifest(in staging: URL) -> DownloadManifest? {
        let url = staging.appending(path: Self.manifestFileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DownloadManifest.self, from: data)
    }

    private func writeManifest(_ manifest: DownloadManifest, in staging: URL) throws {
        let url = staging.appending(path: Self.manifestFileName)
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: url, options: .atomic)
    }

    private func root() throws -> URL {
        var directory = try (supportDirectory ?? RhythmStorage.supportDirectory())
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

private struct HubTreeEntry: Decodable {
    struct LFS: Decodable {
        let size: Int64?
    }
    let type: String
    let path: String
    let size: Int64?
    let lfs: LFS?
}

private struct RemoteRepoFile: Codable, Sendable {
    let path: String
    let size: Int64
}

private struct DownloadManifest: Codable, Sendable {
    let repository: String
    let totalBytes: Int64
    let files: [RemoteRepoFile]
}

private enum FileDownloadOutcome: Sendable {
    case completed(Int64)
    case retryFromZero
}

private final class ResumableFileDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let destinationPartURL: URL
    private let resumeOffset: Int64
    private let bearerToken: String?
    private let onBytes: @Sendable (Int64) -> Void

    private let queue = OperationQueue()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<FileDownloadOutcome, any Error>?
    private var fileHandle: FileHandle?
    private var writtenBytes: Int64 = 0
    private var lastReported = ContinuousClock.now
    private var pendingError: (any Error)?
    private var shouldRetryFromZero = false
    private var isCancelled = false

    init(
        url: URL,
        destinationPartURL: URL,
        resumeOffset: Int64,
        bearerToken: String?,
        onBytes: @escaping @Sendable (Int64) -> Void
    ) {
        self.url = url
        self.destinationPartURL = destinationPartURL
        self.resumeOffset = resumeOffset
        self.bearerToken = bearerToken
        self.onBytes = onBytes
        super.init()
        self.queue.maxConcurrentOperationCount = 1
        self.queue.name = "com.tejaskale.rhythm.model-download"
    }

    func run() async throws -> FileDownloadOutcome {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    if self.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    self.continuation = continuation
                    let config = URLSessionConfiguration.ephemeral
                    config.waitsForConnectivity = false
                    config.timeoutIntervalForRequest = 60
                    config.timeoutIntervalForResource = 60 * 60 * 6
                    let session = URLSession(configuration: config, delegate: self, delegateQueue: self.queue)
                    self.session = session

                    var request = URLRequest(url: self.url)
                    if let bearerToken = self.bearerToken, !bearerToken.isEmpty {
                        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
                    }
                    if self.resumeOffset > 0 {
                        request.setValue("bytes=\(self.resumeOffset)-", forHTTPHeaderField: "Range")
                    }
                    let task = session.dataTask(with: request)
                    self.task = task
                    task.resume()
                }
            }
        } onCancel: {
            self.queue.addOperation {
                self.isCancelled = true
                self.task?.cancel()
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if resumeOffset > 0, redirected.value(forHTTPHeaderField: "Range") == nil {
            redirected.setValue("bytes=\(resumeOffset)-", forHTTPHeaderField: "Range")
        }
        if let originalHost = url.host?.lowercased(),
           let targetHost = redirected.url?.host?.lowercased(),
           originalHost != targetHost {
            redirected.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            pendingError = ModelSetupFailure.networkError("Unexpected download response.")
            completionHandler(.cancel)
            return
        }

        if http.statusCode == 416 && resumeOffset > 0 {
            shouldRetryFromZero = true
            completionHandler(.cancel)
            return
        }

        switch http.statusCode {
        case 200, 206:
            break
        case 401, 403:
            pendingError = ModelSetupFailure.unauthorized
            completionHandler(.cancel)
            return
        case 404:
            pendingError = ModelSetupFailure.repositoryNotFound
            completionHandler(.cancel)
            return
        default:
            pendingError = ModelSetupFailure.networkError("Hugging Face returned HTTP \(http.statusCode).")
            completionHandler(.cancel)
            return
        }

        let appending = http.statusCode == 206 && resumeOffset > 0
        do {
            if !appending || !FileManager.default.fileExists(atPath: destinationPartURL.path) {
                FileManager.default.createFile(atPath: destinationPartURL.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: destinationPartURL)
            if appending {
                try handle.seekToEnd()
                writtenBytes = resumeOffset
            } else {
                try handle.truncate(atOffset: 0)
                writtenBytes = 0
            }
            fileHandle = handle
            lastReported = ContinuousClock.now
            completionHandler(.allow)
        } catch {
            pendingError = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let fileHandle else { return }
        do {
            try fileHandle.write(contentsOf: data)
            writtenBytes += Int64(data.count)
            let now = ContinuousClock.now
            if lastReported.duration(to: now) >= .milliseconds(150) {
                lastReported = now
                onBytes(writtenBytes)
            }
        } catch {
            pendingError = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let fileHandle {
            try? fileHandle.synchronize()
            try? fileHandle.close()
            self.fileHandle = nil
        }
        session.finishTasksAndInvalidate()
        self.session = nil
        self.task = nil

        guard let continuation else { return }
        self.continuation = nil

        if shouldRetryFromZero {
            continuation.resume(returning: .retryFromZero)
        } else if isCancelled {
            continuation.resume(throwing: CancellationError())
        } else if let pendingError {
            continuation.resume(throwing: pendingError)
        } else if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                continuation.resume(throwing: CancellationError())
            } else {
                continuation.resume(throwing: error)
            }
        } else {
            onBytes(writtenBytes)
            continuation.resume(returning: .completed(writtenBytes))
        }
    }
}

public enum ModelSetupFailure: LocalizedError, Equatable, Sendable {
    case invalidRepository
    case repositoryNotFound
    case unauthorized
    case incompleteDownload
    case networkError(String)
    case keychain(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .invalidRepository: "Enter a Hugging Face model ID in owner/model format."
        case .repositoryNotFound: "That Hugging Face repository couldn’t be found. Check the model ID."
        case .unauthorized: "Access denied. Check your Hugging Face token and repository license terms."
        case .incompleteDownload: "The repository is missing model weights or tokenizer files."
        case .networkError(let detail): detail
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
