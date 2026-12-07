import Foundation
import RhythmCore
import RhythmInference
import SwiftUI

#if os(iOS)
import UIKit
#endif

public struct ModelSettingsView: View {
    private let manager = HealthModelManager.shared
    @State private var status: HealthModelStatus?
    @State private var repository = ""
    @State private var isEditingRepository = false
    @State private var token = ""
    @State private var hasToken = false
    @State private var isReplacingToken = false
    @State private var isDownloading = false
    @State private var downloadProgress: ModelDownloadProgress?
    @State private var isDiagnosing = false
    @State private var diagnostic: HealthModelDiagnostic?
    @State private var message: String?
    @State private var confirmingDeleteModel = false

    public init() {}

    public var body: some View {
        Form {
            modelSection
            tokenSection
            downloadAndTestSection
        }
        .formStyle(.grouped)
        .navigationTitle("MLX Models")
        .confirmationDialog(
            "Delete local model files?",
            isPresented: $confirmingDeleteModel,
            titleVisibility: .visible
        ) {
            Button("Delete local files", role: .destructive, action: deleteModel)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can download the model again later.")
        }
        .task {
            await refreshStatus()
            do {
                hasToken = try await manager.hasToken()
                while status?.isDownloading == true, !isDownloading {
                    downloadProgress = await manager.downloadProgress()
                    try await Task.sleep(for: .milliseconds(500))
                    await refreshStatus()
                }
                if status?.isDownloading != true {
                    downloadProgress = nil
                }
            } catch is CancellationError {
            } catch { showError(error) }
        }
    }

    // MARK: - Model Section

    private var modelSection: some View {
        Section("Model on this device") {
            if let status {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(displayName(for: status.repository))
                                    .font(.headline)
                                Text(repositoryOriginLabel(for: status.repository))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 5))
                            }
                            Text(status.repository.rawValue)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        statusBadge(for: status)
                    }

                    HStack(spacing: 10) {
                        metadataTile(title: "Local storage", value: storageSummary(for: status))
                        metadataTile(title: "Format", value: formatSummary(for: status.repository))
                    }

                    if !status.isInferenceSupported {
                        Label(unsupportedMessage, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            } else {
                ProgressView("Checking local model…")
            }

            if isEditingRepository {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Hugging Face model ID (owner/repository)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("owner/model", text: $repository)
                        .font(.callout.monospaced())
                        .textFieldStyle(.roundedBorder)
                        #if os(iOS)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        #endif
                        .accessibilityIdentifier("model-repository")

                    HStack(spacing: 8) {
                        Button("Save", action: saveRepository)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(trimmedRepository == status?.repository.rawValue || trimmedRepository.isEmpty || transferInProgress || isDiagnosing)

                        Button("Cancel") {
                            repository = status?.repository.rawValue ?? ""
                            isEditingRepository = false
                            message = nil
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Spacer()

                        if let status, status.repository != .platformDefault {
                            Button("Reset to default") {
                                repository = HealthModelRepository.platformDefault.rawValue
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            } else {
                HStack {
                    Button("Change model repository…") {
                        repository = status?.repository.rawValue ?? ""
                        isEditingRepository = true
                    }
                    .buttonStyle(.borderless)
                    .disabled(transferInProgress || isDiagnosing)

                    Spacer()

                    if status?.isDownloaded == true {
                        Button("Delete local files", role: .destructive) {
                            confirmingDeleteModel = true
                        }
                        .buttonStyle(.borderless)
                        .disabled(transferInProgress || isDiagnosing)
                    }
                }
            }
        }
    }

    // MARK: - Token Section

    private var tokenSection: some View {
        Section("Hugging Face access") {
            HStack(alignment: .center, spacing: 10) {
                Circle()
                    .fill(hasToken ? Color.green : Color.secondary.opacity(0.35))
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hasToken ? "Token saved" : "No token saved")
                        .font(.subheadline.weight(.medium))
                    Text(tokenSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if hasToken && !isReplacingToken {
                    HStack(spacing: 8) {
                        Button("Replace") {
                            token = ""
                            isReplacingToken = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(transferInProgress)

                        Button("Remove", role: .destructive) {
                            setToken(nil)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(transferInProgress)
                    }
                }
            }
            .padding(.vertical, 2)

            if !hasToken || isReplacingToken {
                VStack(alignment: .leading, spacing: 10) {
                    SecureField(
                        isReplacingToken ? "New Hugging Face token (hf_…)" : "Paste Hugging Face token (hf_…)",
                        text: $token
                    )
                    .font(.callout.monospaced())
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("model-token")

                    HStack(spacing: 8) {
                        Button(isReplacingToken ? "Save new token" : "Save token") {
                            setToken(token)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        if isReplacingToken {
                            Button("Cancel") {
                                token = ""
                                isReplacingToken = false
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Download and Test Section

    private var downloadAndTestSection: some View {
        Section("Download and test") {
            downloadRow
            if let message {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("model-message")
                }
                .padding(.vertical, 2)
            }
            diagnosticRow
        }
    }

    @ViewBuilder
    private var downloadRow: some View {
        if transferInProgress {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Downloading model…")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    if let progress = downloadProgress, progress.totalBytes > 0 {
                        Text(progress.fractionCompleted.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if let progress = downloadProgress, progress.totalBytes > 0 {
                    ProgressView(value: progress.fractionCompleted)
                } else {
                    ProgressView()
                }

                HStack {
                    Text(activeDownloadMeta)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Pause", action: pauseDownload)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 4)
        } else if let status, status.isDownloaded {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model ready on this device")
                        .font(.subheadline.weight(.medium))
                    Text("Verified weights and tokenizer files present.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        } else if let status, status.hasPartialDownload {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 8, height: 8)
                        Text("Download paused")
                            .font(.subheadline.weight(.medium))
                    }
                    Spacer()
                    if let fraction = status.partialFraction {
                        Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if let fraction = status.partialFraction {
                    ProgressView(value: fraction)
                        .tint(.orange)
                }

                Text(partialDownloadMeta(for: status))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button("Resume download", action: download)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(status.isInferenceSupported != true || isDiagnosing)

                    Button("Discard partial", role: .destructive, action: discardPartial)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .padding(.vertical, 4)
        } else {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model weights not downloaded")
                        .font(.subheadline.weight(.medium))
                    Text("Stored in Application Support (excluded from iCloud Backup).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Download", action: download)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(status?.isInferenceSupported != true || isDiagnosing)
            }
            .padding(.vertical, 2)
        }
    }

    private var diagnosticRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Local generation check")
                        .font(.subheadline.weight(.medium))
                    Text(status?.isDownloaded == true
                         ? "Verifies structured JSON output on this device."
                         : "Download the model first to test generation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isDiagnosing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button("Run diagnostic", action: runDiagnostic)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(status?.isDownloaded != true || status?.isInferenceSupported != true || transferInProgress)
                        .accessibilityIdentifier("model-diagnostic")
                }
            }

            if let diagnostic {
                HStack(spacing: 8) {
                    metricTile(title: "Structured", value: "Passed", valueColor: .green)
                    metricTile(
                        title: "First token",
                        value: diagnostic.firstTokenSeconds.formatted(.number.precision(.fractionLength(2))) + " s"
                    )
                    metricTile(
                        title: "Speed",
                        value: diagnostic.tokensPerSecond.formatted(.number.precision(.fractionLength(1))) + " tok/s"
                    )
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Subviews & Formatting

    private func statusBadge(for status: HealthModelStatus) -> some View {
        let (label, color): (String, Color) = if !status.isInferenceSupported {
            ("Unsupported", .secondary)
        } else if transferInProgress {
            ("Downloading", .accentColor)
        } else if status.isDownloaded {
            ("Ready", .green)
        } else if status.hasPartialDownload {
            ("Paused", .orange)
        } else {
            ("Not downloaded", .secondary)
        }

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
    }

    private func metadataTile(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.medium).monospacedDigit())
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
    }

    private func metricTile(title: String, value: String, valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 8))
    }

    private func displayName(for repo: HealthModelRepository) -> String {
        switch repo {
        case .mac: "MedGemma 2 26B-A4B"
        case .iPhone: "MedGemma 2 E4B"
        default: repo.name
        }
    }

    private func repositoryOriginLabel(for repo: HealthModelRepository) -> String {
        guard repo == .platformDefault else { return "Custom" }
        #if os(iOS)
        return "iPhone default"
        #else
        return "Mac default"
        #endif
    }

    private func formatSummary(for repo: HealthModelRepository) -> String {
        repo.name.localizedCaseInsensitiveContains("4bit") ? "4-bit MLX · On-device" : "MLX · On-device"
    }

    private func storageSummary(for status: HealthModelStatus) -> String {
        if status.isDownloaded {
            return formatBytes(status.storageBytes)
        }
        if transferInProgress, let progress = downloadProgress {
            if progress.totalBytes > 0 {
                return "\(formatBytes(progress.downloadedBytes)) of \(formatBytes(progress.totalBytes))"
            }
            return progress.downloadedBytes > 0 ? formatBytes(progress.downloadedBytes) : "Starting…"
        }
        if status.hasPartialDownload {
            return "\(formatBytes(status.partialBytes)) partial"
        }
        return "Not downloaded"
    }

    private var activeDownloadMeta: String {
        guard let progress = downloadProgress else { return "Connecting to Hugging Face…" }
        var parts: [String] = []
        if progress.totalBytes > 0 {
            parts.append("\(formatBytes(progress.downloadedBytes)) of \(formatBytes(progress.totalBytes))")
        } else if progress.downloadedBytes > 0 {
            parts.append(formatBytes(progress.downloadedBytes))
        }
        if progress.totalFiles > 0 {
            let currentFile = min(progress.totalFiles, progress.completedFiles + 1)
            parts.append("File \(currentFile) of \(progress.totalFiles)")
        }
        return parts.isEmpty ? "Connecting to Hugging Face…" : parts.joined(separator: " · ")
    }

    private func partialDownloadMeta(for status: HealthModelStatus) -> String {
        if status.expectedTotalBytes > 0 {
            return "\(formatBytes(status.partialBytes)) of \(formatBytes(status.expectedTotalBytes)) saved"
        }
        return "\(formatBytes(status.partialBytes)) saved"
    }

    private func formatBytes(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }

    private var tokenSubtitle: String {
        if !hasToken { return "Required for gated or private repositories." }
        return isReplacingToken ? "Enter a new token to replace the one in Keychain." : "Stored securely in Keychain."
    }

    private var trimmedRepository: String {
        repository.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var transferInProgress: Bool { isDownloading || status?.isDownloading == true }

    private var unsupportedMessage: String {
        #if targetEnvironment(simulator)
        "Local inference requires a physical device."
        #else
        "This device does not support the selected model."
        #endif
    }

    // MARK: - Actions

    private func refreshStatus() async {
        let updated = await manager.status()
        status = updated
        if !isEditingRepository {
            repository = updated.repository.rawValue
        }
    }

    private func saveRepository() {
        Task {
            do {
                try await manager.setRepository(trimmedRepository)
                diagnostic = nil
                message = nil
                isEditingRepository = false
                await refreshStatus()
            } catch { showError(error) }
        }
    }

    private func setToken(_ value: String?) {
        Task {
            do {
                try await manager.setToken(value)
                token = ""
                isReplacingToken = false
                hasToken = try await manager.hasToken()
                message = nil
            } catch { showError(error) }
        }
    }

    private func download() {
        isDownloading = true
        message = nil
        Task {
            do {
                try await manager.downloadModel { progress in
                    downloadProgress = progress
                }
            } catch is CancellationError {
                // Paused cleanly by the user; partial files remain on disk.
            } catch {
                showError(error, fallback: "The model couldn’t be downloaded. Check your connection, model ID and repository access.")
            }
            await refreshStatus()
            downloadProgress = nil
            isDownloading = false
        }
    }

    private func pauseDownload() {
        Task {
            await manager.pauseDownload()
        }
    }

    private func discardPartial() {
        Task {
            do {
                try await manager.discardPartialDownload()
                message = nil
                await refreshStatus()
            } catch { showError(error) }
        }
    }

    private func deleteModel() {
        Task {
            do {
                try await manager.deleteDownloadedModel()
                diagnostic = nil
                message = nil
                await refreshStatus()
            } catch { showError(error) }
        }
    }

    private func runDiagnostic() {
        isDiagnosing = true
        diagnostic = nil
        message = nil
        Task {
            defer { isDiagnosing = false }
            do { diagnostic = try await manager.runDiagnostic() }
            catch { showError(error, fallback: "The model couldn’t complete the local generation check.") }
        }
    }

    private func showError(_ error: any Error, fallback: String = "Model Settings couldn’t complete this action.") {
        if let modelError = error as? HealthInferenceFailure {
            message = modelError.errorDescription
        } else if let setupError = error as? ModelSetupFailure {
            message = setupError.errorDescription
        } else {
            message = fallback
        }
    }
}

#if os(iOS)
private struct HealthModelLifecycle: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase) {
                switch scenePhase {
                case .active: await HealthModelManager.shared.setApplicationInBackground(false)
                case .background: await HealthModelManager.shared.setApplicationInBackground(true)
                default: break
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                Task { await HealthModelManager.shared.unload() }
            }
    }
}

public extension View {
    func healthModelLifecycle() -> some View {
        modifier(HealthModelLifecycle())
    }
}
#endif

#if os(macOS)
struct MacJournalSidebarStatus: View {
    let store: HealthStore
    let syncFailed: Bool
    @State private var modelStatus: HealthModelStatus?
    @State private var enrichmentCount: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(modelTitle)
                .font(.callout.weight(.semibold))
            Text(modelReadiness)
                .accessibilityIdentifier("sidebar-model-status")
            Text(enrichmentStatus)
                .accessibilityIdentifier("sidebar-enrichment-status")
            Text(syncStatus)
                .accessibilityIdentifier("sidebar-sync-status")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .task { modelStatus = await HealthModelManager.shared.status() }
        .onReceive(NotificationCenter.default.publisher(for: .rhythmModelReadinessDidChange)) { _ in
            Task { modelStatus = await HealthModelManager.shared.status() }
        }
        .task {
            do {
                for try await count in store.pendingEnrichmentCountUpdates() { enrichmentCount = count }
            } catch is CancellationError {
            } catch {
                enrichmentCount = nil
            }
        }
    }

    private var modelTitle: String {
        guard let modelStatus, modelStatus.repository != .mac else { return "Mac 26B-A4B" }
        return modelStatus.repository.name
    }

    private var modelReadiness: String {
        guard let modelStatus else { return "Checking local model…" }
        if !modelStatus.isInferenceSupported { return "Local inference unavailable" }
        if modelStatus.isDownloading { return "Downloading model…" }
        if modelStatus.isDownloaded { return "Model ready" }
        if modelStatus.hasPartialDownload { return "Download paused" }
        return "Model not downloaded"
    }

    private var enrichmentStatus: String {
        guard let enrichmentCount else { return "Enrichment status unavailable" }
        switch enrichmentCount {
        case 0: return "No Intake awaiting enrichment"
        case 1: return "1 Intake awaiting enrichment"
        default: return "\(enrichmentCount.formatted()) Intakes awaiting enrichment"
        }
    }

    private var syncStatus: String {
        if store.cloudKitSetupFailed || syncFailed { return "iCloud unavailable" }
        guard let engine = store.syncEngine else { return "Local journal" }
        if engine.isSynchronizing { return "Syncing with iCloud…" }
        return engine.isRunning ? "iCloud sync enabled" : "Starting iCloud sync…"
    }
}
#endif
