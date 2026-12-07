import Foundation

package enum RhythmStorage {
    package static func supportDirectory() throws -> URL {
        let files = FileManager.default
        let applicationSupport = try files.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return supportDirectory(in: applicationSupport)
    }

    package static func supportDirectory(in applicationSupport: URL) -> URL {
        // Keep existing databases, SQLite sidecars and downloaded models together in place.
        let legacy = applicationSupport.appending(path: "Health Tracker", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: legacy.path) {
            return legacy
        }
        return applicationSupport.appending(path: "Rhythm", directoryHint: .isDirectory)
    }

    package static func databaseURL(in supportDirectory: URL) -> URL {
        let name = supportDirectory.lastPathComponent == "Health Tracker" ? "health-tracker.sqlite" : "rhythm.sqlite"
        return supportDirectory.appending(path: name)
    }
}
