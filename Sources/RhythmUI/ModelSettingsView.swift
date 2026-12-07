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
    @State private var isEditingToken = false
    @State private var isDownloading = false
    @State private var downloadProgress: ModelDownloadProgress?
    @State private var isDiagnosing = false
    @State private var diagnostic: HealthModelDiagnostic?
    @State private var errorMessage = ""
    @State private var showingError = false
    @State private var confirmingDeleteModel = false

    public init() {}

    public var body: some View {
        Form {
            Section {
                modelRow
                if let status {
                    tokenRow
                    advancedSettings(status)
                }
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle("On-Device Model")
        #else
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .contentMargins(.vertical, 8, for: .scrollContent)
        #endif
        .alert("Model settings", isPresented: $showingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
        .confirmationDialog(
            "Delete this download?",
            isPresented: $confirmingDeleteModel,
            titleVisibility: .visible
        ) {
            Button("Delete Download", role: .destructive, action: deleteModel)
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

    @ViewBuilder
    private var modelRow: some View {
        if let status {
            VStack(alignment: .leading, spacing: 10) {
                settingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName(for: status.repository))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        if !status.isInferenceSupported {
                            Text(unsupportedMessage)
                                .foregroundStyle(.secondary)
                        } else if status.isDownloaded {
                            Text("Downloaded · \(formatBytes(status.storageBytes))")
                                .foregroundStyle(.secondary)
                        } else if !transferInProgress, !status.hasPartialDownload {
                            Text("Not downloaded")
                                .foregroundStyle(.secondary)
                        }
                    }
                } actions: {
                    if transferInProgress {
                        primaryButton("Pause", action: pauseDownload)
                            .accessibilityLabel("Pause Download")
                    } else if status.isInferenceSupported {
                        if status.isDownloaded {
                            primaryButton("Test Model", action: runDiagnostic)
                                .accessibilityIdentifier("model-diagnostic")
                                .disabled(isDiagnosing)
                        } else if status.hasPartialDownload {
                            primaryButton("Resume", action: download)
                                .accessibilityLabel("Resume Download")
                        } else {
                            primaryButton("Download", action: download)
                                .accessibilityLabel("Download Model")
                        }
                    }
                }

                if transferInProgress {
                    downloadProgressRow
                } else if status.isDownloaded {
                    if status.isInferenceSupported {
                        diagnosticDetails
                    }
                } else if status.hasPartialDownload {
                    VStack(alignment: .leading, spacing: 4) {
                        if let fraction = status.partialFraction {
                            ProgressView(value: fraction) { Text("Download paused") }
                        } else {
                            Text("Download paused")
                        }
                        Text(partialDownloadMeta(for: status))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            ProgressView("Checking local model…")
        }
    }

    private func advancedSettings(_ status: HealthModelStatus) -> some View {
        DisclosureGroup("Advanced") {
            VStack(alignment: .leading, spacing: 10) {
                repositoryRow(status)

                Group {
                    if status.isDownloaded {
                        Button("Delete Download…", role: .destructive) {
                            confirmingDeleteModel = true
                        }
                        .disabled(transferInProgress || isDiagnosing)
                    } else if status.hasPartialDownload {
                        Button("Discard Partial Download", role: .destructive, action: discardPartial)
                            .disabled(transferInProgress)
                    }
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.top, 6)
        }
    }

    private func repositoryRow(_ status: HealthModelStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditingRepository {
                TextField("Model repository", text: $repository, prompt: Text("owner/model"))
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityIdentifier("model-repository")

                settingsRow {
                    if repository != HealthModelRepository.platformDefault.rawValue {
                        Button("Use Default") {
                            repository = HealthModelRepository.platformDefault.rawValue
                        }
                        .accessibilityLabel("Use Default Repository")
                    }
                } actions: {
                    Button("Cancel") {
                        repository = status.repository.rawValue
                        isEditingRepository = false
                    }
                    Button("Save", action: saveRepository)
                        .accessibilityLabel("Save Repository")
                        .disabled(trimmedRepository == status.repository.rawValue || trimmedRepository.isEmpty || transferInProgress || isDiagnosing)
                }
                .buttonStyle(.bordered)
            } else {
                settingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Model repository")
                        Text(status.repository.rawValue)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                } actions: {
                    Button("Change…") {
                        repository = status.repository.rawValue
                        isEditingRepository = true
                    }
                    .accessibilityLabel("Change Repository")
                    .disabled(transferInProgress || isDiagnosing)
                }
            }
        }
    }

    private var tokenRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditingToken {
                SecureField(hasToken ? "New Hugging Face token" : "Hugging Face token", text: $token)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("model-token")

                if !hasToken {
                    Text("Private or gated repositories require an access token.")
                        .foregroundStyle(.secondary)
                }

                settingsRow {
                    if hasToken {
                        Button("Remove Token", role: .destructive) { setToken(nil) }
                            .disabled(transferInProgress)
                    }
                } actions: {
                    Button("Cancel") {
                        token = ""
                        isEditingToken = false
                    }
                    Button("Save") { setToken(token) }
                        .accessibilityLabel("Save Token")
                        .disabled(transferInProgress || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .buttonStyle(.bordered)
            } else {
                settingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Hugging Face access")
                        Text(hasToken ? "Token saved" : "No token saved")
                            .foregroundStyle(.secondary)
                    }
                } actions: {
                    primaryButton(hasToken ? "Edit Token…" : "Add Token…") {
                        isEditingToken = true
                    }
                    .disabled(transferInProgress)
                }
            }
        }
    }

    private func primaryButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                #if os(macOS)
                .frame(minWidth: 100)
                #endif
        }
    }

    private func settingsRow<Content: View, Actions: View>(
        @ViewBuilder content: () -> Content,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        let details = content()
        let controls = HStack(spacing: 8, content: actions)
            .buttonStyle(.bordered)
            .fixedSize(horizontal: true, vertical: false)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                details
                Spacer(minLength: 12)
                controls
            }
            VStack(alignment: .leading, spacing: 8) {
                details
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var downloadProgressRow: some View {
        if let progress = downloadProgress, progress.totalBytes > 0 {
            ProgressView(value: progress.fractionCompleted) {
                Text("Downloading model…")
            } currentValueLabel: {
                Text("\(formatBytes(progress.downloadedBytes)) of \(formatBytes(progress.totalBytes))")
            }
        } else {
            ProgressView("Downloading model…")
        }
    }

    @ViewBuilder
    private var diagnosticDetails: some View {
        if isDiagnosing {
            ProgressView("Testing model…")
        } else if let diagnostic {
            Text("Model test passed")
            LabeledContent("Time to first token") {
                Text("\(diagnostic.firstTokenSeconds, format: .number.precision(.fractionLength(2))) s")
            }
            LabeledContent("Generation speed") {
                Text("\(diagnostic.tokensPerSecond, format: .number.precision(.fractionLength(1))) tokens/s")
            }
        }
    }

    private func displayName(for repo: HealthModelRepository) -> String {
        switch repo {
        case .mac: "MedGemma 2 26B-A4B"
        case .iPhone: "MedGemma 2 E4B"
        default: repo.name
        }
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
                isEditingToken = false
                hasToken = try await manager.hasToken()
            } catch { showError(error) }
        }
    }

    private func download() {
        isDownloading = true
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
                await refreshStatus()
            } catch { showError(error) }
        }
    }

    private func deleteModel() {
        Task {
            do {
                try await manager.deleteDownloadedModel()
                diagnostic = nil
                await refreshStatus()
            } catch { showError(error) }
        }
    }

    private func runDiagnostic() {
        isDiagnosing = true
        diagnostic = nil
        Task {
            defer { isDiagnosing = false }
            do { diagnostic = try await manager.runDiagnostic() }
            catch { showError(error, fallback: "The model test couldn’t finish.") }
        }
    }

    private func showError(_ error: any Error, fallback: String = "Rhythm couldn’t complete this action.") {
        if let modelError = error as? HealthInferenceFailure {
            errorMessage = modelError.errorDescription ?? fallback
        } else if let setupError = error as? ModelSetupFailure {
            errorMessage = setupError.errorDescription ?? fallback
        } else {
            errorMessage = fallback
        }
        showingError = true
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
