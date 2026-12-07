import Foundation
import GRDB
import RhythmCore
import Testing

@Test func cleanSQLiteExportRetainsDomainRowsAndStripsInternalTablesAndPhotoPayloads() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "source.sqlite"))
    try await store.database.write { db in
        try db.execute(sql: "CREATE TABLE sqlitedata_icloud_test (id INTEGER PRIMARY KEY)")
    }
    let logged = Intake(label: "Dal and greens", photoID: UUID())
    try store.saveIntake(logged, photoJPEG: Data([1, 2, 3]))

    let export = try await HealthDataExporter(store: store).prepare()
    defer { try? export.discard() }
    let queue = try DatabaseQueue(path: export.url.path)
    defer { try? queue.close() }
    let snapshot = try await queue.read { db in
        try (
            label: String.fetchOne(db, sql: "SELECT label FROM intakes"),
            photoID: String.fetchOne(db, sql: "SELECT photoID FROM intakes"),
            blobs: Int.fetchOne(db, sql: "SELECT count(jpegData) FROM intakePhotos"),
            syncTable: db.tableExists("sqlitedata_icloud_test"),
            anchors: db.tableExists("appleHealthImportProgress"),
            integrity: String.fetchOne(db, sql: "PRAGMA integrity_check")
        )
    }
    #expect(snapshot.label == "Dal and greens")
    #expect(snapshot.photoID != nil)
    #expect(snapshot.blobs == 0)
    #expect(!snapshot.syncTable)
    #expect(!snapshot.anchors)
    #expect(snapshot.integrity == "ok")
    #expect(try store.intakePhoto(id: try #require(logged.photoID))?.jpegData == Data([1, 2, 3]))
}

@Test func macBackupReplacesTheDailySnapshotAndRetainsOnlyTheLatestFourteen() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "source.sqlite"))
    let folder = directory.appending(path: "Snapshots")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    for day in 1...17 {
        let prefix = day.isMultiple(of: 2) ? "rhythm" : "health-tracker"
        let path = folder.appending(path: prefix + String(format: "-2026-04-%02d.sqlite", day))
        try Data().write(to: path)
    }
    try Data().write(to: folder.appending(path: "receipts.sqlite"))
    let date = try Date.ISO8601FormatStyle().parse("2026-04-18T12:00:00Z")
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let exporter = HealthDataExporter(store: store)

    let first = try await exporter.backUp(to: folder, previousFingerprint: nil, at: date, calendar: utc)
    let result = try #require(first)
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(files.count == 15)
    #expect(files.contains("health-tracker-2026-04-05.sqlite"))
    #expect(files.contains("rhythm-2026-04-06.sqlite"))
    #expect(!files.contains("health-tracker-2026-04-03.sqlite"))
    #expect(!files.contains("rhythm-2026-04-04.sqlite"))
    #expect(files.contains("receipts.sqlite"))
    #expect(result.url.lastPathComponent == "rhythm-2026-04-18.sqlite")
    #expect(!result.pruningFailed)

    try store.applyAppleHealthBatch(
        .weights([]), deleting: [],
        checkpoint: AppleHealthCheckpoint(startDate: date, anchorData: Data([2]))
    )
    let unchanged = try await exporter.backUp(to: folder, previousFingerprint: result.fingerprint, at: date, calendar: utc)
    #expect(unchanged == nil)

    try store.saveIntake(Intake(label: "Fresh entry"))
    let changed = try await exporter.backUp(to: folder, previousFingerprint: result.fingerprint, at: date, calendar: utc)
    #expect(changed?.url == result.url)
    #expect(changed?.fingerprint != result.fingerprint)
    let saved = try DatabaseQueue(path: result.url.path)
    defer { try? saved.close() }
    let label = try await saved.read { try String.fetchOne($0, sql: "SELECT label FROM intakes") }
    #expect(label == "Fresh entry")
}

#if os(macOS)
@Test func photoZIPIncludesTheDatabaseAndManifestsPhotosThatHaveNotSynced() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try HealthStore(databaseURL: directory.appending(path: "source.sqlite"))
    let present = UUID()
    let missing = UUID()
    let bytes = Data([0xff, 0xd8, 0xff, 0xd9])
    try store.saveIntake(Intake(label: "Dal", photoID: present), photoJPEG: bytes)
    try store.saveIntake(Intake(label: "Rice", photoID: missing))

    let date = try Date.ISO8601FormatStyle().parse("2026-04-18T12:00:00Z")
    let exporter = HealthDataExporter(store: store)
    let export = try await exporter.prepare(includePhotos: true, at: date)
    defer { try? export.discard() }

    let destination = directory.appending(path: "standalone.zip")
    try Data("previous file".utf8).write(to: destination)
    try await exporter.save(export, to: destination)

    let filenames = String(decoding: try unzip(["-Z1", destination.path]), as: UTF8.self)
    #expect(Set(filenames.split(separator: "\n").map(String.init)) == [
        "rhythm.sqlite", "manifest.json", "photos/" + present.uuidString.lowercased() + ".jpg",
    ])
    #expect(try unzip(["-p", destination.path, "photos/" + present.uuidString.lowercased() + ".jpg"]) == bytes)

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let manifest = try decoder.decode(
        HealthDataExportManifest.self, from: unzip(["-p", destination.path, "manifest.json"])
    )
    #expect(manifest == export.manifest)
    #expect(manifest.exportedPhotoCount == 1)
    #expect(manifest.missingPhotoIds == [missing.uuidString.lowercased()])
    #expect(manifest.exportTimestamp == date)
    #expect(manifest.schemaVersion > 0)
}

private func unzip(_ arguments: [String]) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    return data
}
#endif
