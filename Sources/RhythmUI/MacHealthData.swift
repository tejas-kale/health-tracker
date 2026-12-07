#if os(macOS)
import AppKit
import Foundation
import RhythmCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
final class MacHealthDataExportController: Equatable {
    private let store: HealthStore
    private(set) var isExporting = false
    var message: String?

    init(store: HealthStore) {
        self.store = store
    }

    nonisolated static func == (lhs: MacHealthDataExportController, rhs: MacHealthDataExportController) -> Bool {
        lhs === rhs
    }

    func startExport() {
        guard !isExporting else { return }
        isExporting = true
        Task {
            defer { isExporting = false }
            do {
                message = try await MacHealthDataExport.save(
                    store: store,
                    includePhotos: UserDefaults.standard.bool(forKey: HealthDataExportPreferences.includePhotos)
                )
            } catch is CancellationError {
            } catch {
                message = "Couldn’t export your data. \(error.localizedDescription)"
            }
        }
    }
}

extension FocusedValues {
    @Entry var exportHealthData: MacHealthDataExportController?
}

public struct HealthDataCommands: Commands {
    @FocusedValue(\.exportHealthData) private var exportHealthData

    public init() {}

    public var body: some Commands {
        CommandGroup(after: .saveItem) {
            Button("Export…") { exportHealthData?.startExport() }
                .disabled(exportHealthData == nil)
        }
    }
}

struct MacHealthDataLifecycle: ViewModifier {
    let store: HealthStore
    @Environment(\.scenePhase) private var phase
    @State private var exportController: MacHealthDataExportController

    init(store: HealthStore) {
        self.store = store
        self._exportController = State(initialValue: MacHealthDataExportController(store: store))
    }

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.exportHealthData, exportController)
            .task(id: phase) {
                guard phase == .active else { return }
                await MacBackupSettings.shared.backUp(store: store, force: false)
            }
            .alert("Data Export", isPresented: Binding(
                get: { exportController.message != nil },
                set: { if !$0 { exportController.message = nil } }
            )) {
                Button("OK") { exportController.message = nil }
            } message: {
                Text(exportController.message ?? "")
            }
    }
}

@MainActor
enum MacHealthDataExport {
    static func save(store: HealthStore, includePhotos: Bool) async throws -> String? {
        let exporter = HealthDataExporter(store: store)
        let artifact = try await exporter.prepare(includePhotos: includePhotos)
        defer { Task.detached(priority: .utility) { try? artifact.discard() } }

        let panel = NSSavePanel()
        panel.nameFieldStringValue = artifact.url.lastPathComponent
        panel.allowedContentTypes = [includePhotos ? .zip : UTType(filenameExtension: "sqlite") ?? .data]
        panel.canCreateDirectories = true
        guard await panel.begin() == .OK, let destination = panel.url else { return nil }

        let accessed = destination.startAccessingSecurityScopedResource()
        defer { if accessed { destination.stopAccessingSecurityScopedResource() } }
        try await exporter.save(artifact, to: destination)
        return HealthDataExportPreferences.photoNotice(for: artifact.manifest)
    }
}

struct MacBackupSettingsSection: View {
    let store: HealthStore
    @State private var settings = MacBackupSettings.shared

    var body: some View {
        Section {
            Toggle("Back up daily on this Mac", isOn: Binding(
                get: { settings.isEnabled },
                set: { enabled in
                    settings.setEnabled(enabled)
                    if enabled { Task { await settings.backUp(store: store, force: false) } }
                }
            ))
            .disabled(settings.folderPath == nil || settings.isBackingUp)

            if let path = settings.folderPath {
                LabeledContent("Folder", value: path)
            }
            if let date = settings.lastBackupAt {
                LabeledContent("Last backup") {
                    Text(date, format: .dateTime.month(.abbreviated).day().hour().minute())
                }
            }
            Button("Choose Backup Folder…") { Task { await settings.chooseFolder() } }
                .disabled(settings.isBackingUp)
            Button {
                Task { await settings.backUp(store: store, force: true) }
            } label: {
                if settings.isBackingUp {
                    ProgressView("Backing up…")
                } else {
                    Text("Back Up Now")
                }
            }
            .disabled(settings.isBackingUp || settings.folderPath == nil)

            if let warning = settings.warning {
                Label(warning, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Automatic Mac backups")
        } footer: {
            Text("Keeps the latest 14 SQLite backups in your chosen folder.")
        }
    }
}

@MainActor
@Observable
private final class MacBackupSettings {
    static let shared = MacBackupSettings()

    private(set) var isEnabled: Bool
    private(set) var folderPath: String?
    private(set) var lastBackupAt: Date?
    private(set) var isBackingUp = false
    private(set) var warning: String?
    @ObservationIgnored private var bookmark: Data?
    @ObservationIgnored private var fingerprint: String?
    @ObservationIgnored private let defaults = UserDefaults.standard

    private enum Key {
        static let enabled = "healthTracker.backup.enabled"
        static let path = "healthTracker.backup.path"
        static let bookmark = "healthTracker.backup.bookmark"
        static let fingerprint = "healthTracker.backup.fingerprint"
        static let lastBackup = "healthTracker.backup.lastBackup"
    }

    private init() {
        let defaults = UserDefaults.standard
        self.isEnabled = defaults.bool(forKey: Key.enabled)
        self.folderPath = defaults.string(forKey: Key.path)
        self.lastBackupAt = defaults.object(forKey: Key.lastBackup) as? Date
        self.bookmark = defaults.data(forKey: Key.bookmark)
        self.fingerprint = defaults.string(forKey: Key.fingerprint)
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: Key.enabled)
    }

    func chooseFolder() async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard await panel.begin() == .OK, let folder = panel.url else { return }

        do {
            let newBookmark = try folder.bookmarkData(options: .withSecurityScope)
            if folderPath != folder.path {
                fingerprint = nil
                lastBackupAt = nil
                defaults.removeObject(forKey: Key.fingerprint)
                defaults.removeObject(forKey: Key.lastBackup)
            }
            bookmark = newBookmark
            folderPath = folder.path
            defaults.set(newBookmark, forKey: Key.bookmark)
            defaults.set(folder.path, forKey: Key.path)
            warning = nil
        } catch {
            warning = "Couldn’t keep access to that folder. Choose a backup folder again."
        }
    }

    func backUp(store: HealthStore, force: Bool) async {
        guard (isEnabled || force), !isBackingUp, let bookmark else { return }
        let now = Date()
        if !force, let lastBackupAt, Calendar.current.isDate(lastBackupAt, inSameDayAs: now) { return }
        isBackingUp = true
        defer { isBackingUp = false }
        do {
            var stale = false
            let folder = try URL(
                resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                relativeTo: nil, bookmarkDataIsStale: &stale
            )
            guard !stale else {
                warning = "Backup folder access expired. Choose the folder again."
                return
            }
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            guard FileManager.default.isWritableFile(atPath: folder.path) else {
                warning = "The backup folder isn’t writable. Choose the folder again."
                return
            }

            let exporter = HealthDataExporter(store: store)
            if let result = try await exporter.backUp(
                to: folder, previousFingerprint: fingerprint, force: force, at: now
            ) {
                lastBackupAt = now
                fingerprint = result.fingerprint
                defaults.set(now, forKey: Key.lastBackup)
                defaults.set(result.fingerprint, forKey: Key.fingerprint)
                warning = result.pruningFailed ? "Backup saved. Older backups couldn’t be removed." : nil
            } else {
                warning = nil
            }
        } catch is CancellationError {
        } catch {
            warning = "Couldn’t write a backup. Check that the selected folder is available."
        }
    }
}
#endif
