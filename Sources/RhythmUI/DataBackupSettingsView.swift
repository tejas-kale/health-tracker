import Foundation
import RhythmCore
import SwiftUI

#if os(iOS)
import UIKit
#endif

public struct DataBackupSettingsView: View {
    private let store: HealthStore

    @AppStorage(HealthDataExportPreferences.includePhotos) private var includePhotos = false
    @State private var isExporting = false
    @State private var notice: String?
    @State private var failure: String?
    #if os(iOS)
    @State private var shareArtifact: HealthDataExportArtifact?
    @State private var isSharing = false
    #endif

    public init(store: HealthStore) {
        self.store = store
    }

    public var body: some View {
        Form {
            Section {
                Toggle("Include meal photos", isOn: $includePhotos)
                    .accessibilityIdentifier("export-include-photos")
                Button {
                    Task { await export() }
                } label: {
                    if isExporting {
                        ProgressView("Preparing export…")
                    } else {
                        Label("Export Data…", systemImage: "square.and.arrow.up")
                    }
                }
                .disabled(isExporting)
                .accessibilityIdentifier("export-health-data")
                if let notice {
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Export")
            } footer: {
                Text(includePhotos ? "Exports a ZIP with SQLite and available Meal photos." : "Exports a stand-alone SQLite database.")
            }
            #if os(macOS)
            MacBackupSettingsSection(store: store)
            #endif
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle("Data & Backup")
        #endif
        #if os(iOS)
        .sheet(isPresented: $isSharing, onDismiss: cleanShareArtifact) {
            if let shareArtifact {
                HealthDataShareSheet(url: shareArtifact.url)
            }
        }
        #endif
    }

    private func export() async {
        guard !isExporting else { return }
        isExporting = true
        notice = nil
        failure = nil
        defer { isExporting = false }
        do {
            #if os(macOS)
            notice = try await MacHealthDataExport.save(store: store, includePhotos: includePhotos)
            #else
            let artifact = try await HealthDataExporter(store: store).prepare(includePhotos: includePhotos)
            shareArtifact = artifact
            notice = HealthDataExportPreferences.photoNotice(for: artifact.manifest)
            isSharing = true
            #endif
        } catch is CancellationError {
        } catch {
            failure = "Couldn’t export your data. \(error.localizedDescription)"
        }
    }

    #if os(iOS)
    private func cleanShareArtifact() {
        let artifact = shareArtifact
        shareArtifact = nil
        Task.detached(priority: .utility) { try? artifact?.discard() }
    }
    #endif
}

enum HealthDataExportPreferences {
    static let includePhotos = "healthTracker.export.includePhotos"

    static func photoNotice(for manifest: HealthDataExportManifest?) -> String? {
        guard let missing = manifest?.missingPhotoIds.count, missing > 0 else { return nil }
        return missing == 1
            ? "One Meal photo was unavailable and is listed in the ZIP manifest."
            : "\(missing) Meal photos were unavailable and are listed in the ZIP manifest."
    }
}

#if os(iOS)
private struct HealthDataShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
