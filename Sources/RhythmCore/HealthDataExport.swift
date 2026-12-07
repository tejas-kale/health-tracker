import CryptoKit
import Darwin
import Foundation
import GRDB
import SQLiteData
import ZIPFoundation

public struct HealthDataExportManifest: Codable, Equatable, Sendable {
    public let exportTimestamp: Date
    public let schemaVersion: Int
    public let exportedPhotoCount: Int
    public let missingPhotoIds: [String]
}

public struct HealthDataExportArtifact: Sendable {
    public let url: URL
    public let manifest: HealthDataExportManifest?
    fileprivate let workspace: URL
    fileprivate let fingerprint: String

    public func discard() throws {
        try FileManager.default.removeItem(at: workspace)
    }
}

public actor HealthDataExporter {
    private let store: HealthStore

    public init(store: HealthStore) {
        self.store = store
    }

    /// Builds a self-contained snapshot against one SQLite transactionally consistent view.
    public func prepare(
        includePhotos: Bool = false,
        at date: Date = .now,
        calendar: Calendar = .current
    ) throws -> HealthDataExportArtifact {
        let files = FileManager.default
        let workspace = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let stem = "rhythm-" + DailyCheckIn.key(for: date, calendar: calendar)
        let sqlite = workspace.appending(path: includePhotos ? "rhythm.sqlite" : stem + ".sqlite")
        try files.createDirectory(at: workspace, withIntermediateDirectories: false)
        do {
            try Task.checkCancellation()
            try store.database.writeWithoutTransaction { db in
                try db.execute(sql: "VACUUM INTO ?", arguments: [sqlite.path])
            }

            var configuration = Configuration()
            configuration.foreignKeysEnabled = false
            let snapshot = try DatabaseQueue(path: sqlite.path, configuration: configuration)
            let manifest = try snapshot.write { db in
                try Self.cleanSnapshot(db, exportPhotosTo: includePhotos ? workspace : nil, at: date)
            }
            try snapshot.writeWithoutTransaction { try $0.execute(sql: "VACUUM") }
            try snapshot.close()
            try Task.checkCancellation()
            let fingerprint = try Self.fingerprint(of: sqlite)
            let resultURL: URL
            if let manifest {
                resultURL = workspace.appending(path: stem + ".zip")
                try Self.compressSnapshot(sqlite, in: workspace, into: resultURL, manifest: manifest)
            } else {
                resultURL = sqlite
            }
            return HealthDataExportArtifact(
                url: resultURL, manifest: manifest, workspace: workspace, fingerprint: fingerprint
            )
        } catch {
            try? files.removeItem(at: workspace)
            throw error
        }
    }

    public func save(_ artifact: HealthDataExportArtifact, to destination: URL) throws {
        let files = FileManager.default
        let staging = try files.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: destination, create: true
        )
        defer { try? files.removeItem(at: staging) }
        try Self.replaceAtomically(destination, with: artifact.url, stagingIn: staging)
    }

    /// Backup dates and settings stay device-local. The fingerprint tracks cleaned domain data.
    public func backUp(
        to folder: URL,
        previousFingerprint: String?,
        force: Bool = false,
        at date: Date = .now,
        calendar: Calendar = .current
    ) throws -> BackupResult? {
        let artifact = try prepare(at: date, calendar: calendar)
        defer { try? artifact.discard() }
        guard force || previousFingerprint != artifact.fingerprint else { return nil }

        let destination = folder.appending(path: artifact.url.lastPathComponent)
        try Self.replaceAtomically(destination, with: artifact.url, stagingIn: folder)
        let pruningFailed: Bool
        do {
            try Self.pruneBackups(in: folder)
            pruningFailed = false
        } catch {
            pruningFailed = true
        }
        return BackupResult(url: destination, fingerprint: artifact.fingerprint, pruningFailed: pruningFailed)
    }

    public struct BackupResult: Sendable {
        public let url: URL
        public let fingerprint: String
        public let pruningFailed: Bool
    }

    private static func cleanSnapshot(
        _ db: Database,
        exportPhotosTo directory: URL?,
        at date: Date
    ) throws -> HealthDataExportManifest? {
        let schemaVersion = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations") ?? 0
        let tables = try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_schema WHERE type = 'table'
            AND (name GLOB 'sqlitedata_icloud_*' OR name IN ('appleHealthImportProgress', 'grdb_migrations'))
            ORDER BY name
            """)
        for table in tables {
            try db.drop(table: table)
        }
        try db.execute(sql: "PRAGMA user_version = \(schemaVersion)")

        let manifest = try directory.map {
            try writePhotos(from: db, to: $0, schemaVersion: schemaVersion, date: date)
        }
        try db.execute(sql: "UPDATE intakePhotos SET jpegData = NULL WHERE jpegData IS NOT NULL")
        return manifest
    }

    private static func writePhotos(
        from db: Database,
        to workspace: URL,
        schemaVersion: Int,
        date: Date
    ) throws -> HealthDataExportManifest {
        let photoDirectory = workspace.appending(path: "photos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: photoDirectory, withIntermediateDirectories: false)

        let ids = try Intake.select(\.photoID).distinct().fetchAll(db).compactMap { $0 }
            .sorted { $0.uuidString < $1.uuidString }
        var exported = 0
        var missing: [String] = []
        for id in ids {
            try Task.checkCancellation()
            let name = id.uuidString.lowercased()
            let bytes = try IntakePhoto.find(id).select(\.jpegData).fetchOne(db) ?? nil
            if let bytes, !bytes.isEmpty {
                try bytes.write(to: photoDirectory.appending(path: name + ".jpg"), options: .atomic)
                exported += 1
            } else {
                missing.append(name)
            }
        }
        return HealthDataExportManifest(
            exportTimestamp: date, schemaVersion: schemaVersion,
            exportedPhotoCount: exported, missingPhotoIds: missing
        )
    }

    private static func compressSnapshot(
        _ sqlite: URL,
        in workspace: URL,
        into destination: URL,
        manifest: HealthDataExportManifest
    ) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let manifestURL = workspace.appending(path: "manifest.json")
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)
        let archive = try Archive(url: destination, accessMode: .create)
        try archive.addEntry(with: "rhythm.sqlite", fileURL: sqlite, compressionMethod: .deflate)
        try archive.addEntry(with: "manifest.json", fileURL: manifestURL, compressionMethod: .deflate)
        let photos = try FileManager.default.contentsOfDirectory(
            at: workspace.appending(path: "photos"), includingPropertiesForKeys: nil
        ).sorted { $0.lastPathComponent < $1.lastPathComponent }
        for photo in photos {
            try Task.checkCancellation()
            try archive.addEntry(with: "photos/" + photo.lastPathComponent, fileURL: photo)
        }
    }

    private static func replaceAtomically(_ destination: URL, with source: URL, stagingIn folder: URL) throws {
        let staged = folder.appending(path: ".rhythm-" + UUID().uuidString)
        let files = FileManager.default
        defer { try? files.removeItem(at: staged) }
        try files.copyItem(at: source, to: staged)
        try Task.checkCancellation()
        // The staging file and destination are on the same volume.
        guard Darwin.rename(staged.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private static func pruneBackups(in folder: URL) throws {
        let files = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
        let candidates = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
        let backups = try candidates.compactMap { file -> (url: URL, date: Substring)? in
            guard let match = file.lastPathComponent.wholeMatch(of: /(?:rhythm|health-tracker)-(\d{4}-\d{2}-\d{2})\.sqlite/) else {
                return nil
            }
            let values = try file.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return (file, match.output.1)
        }.sorted {
            if $0.date == $1.date {
                return $0.url.lastPathComponent > $1.url.lastPathComponent
            }
            return $0.date > $1.date
        }
        for file in backups.dropFirst(14) {
            try files.removeItem(at: file.url)
        }
    }

    private static func fingerprint(of url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
