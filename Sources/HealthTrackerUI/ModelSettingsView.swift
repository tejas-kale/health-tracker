import Foundation
import HealthTrackerCore
import HealthTrackerInference
import SwiftUI

#if os(iOS)
import UIKit
#endif

public struct ModelSettingsView: View {
    private let manager = HealthModelManager.shared
    @State private var status: HealthModelStatus?
    @State private var repository = ""
    @State private var token = ""
    @State private var hasToken = false
    @State private var isDownloading = false
    @State private var downloadFraction = 0.0
    @State private var isDiagnosing = false
    @State private var diagnostic: HealthModelDiagnostic?
    @State private var message: String?

    public init() {}

    public var body: some View {
        Form {
            Section("Model on this device") {
                TextField("Hugging Face model ID", text: $repository)
                    #if os(iOS)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    #endif
                    .accessibilityIdentifier("model-repository")
                Button("Save model ID", action: saveRepository)
                    .disabled(repository == status?.repository.rawValue || transferInProgress || isDiagnosing)
                if let status {
                    LabeledContent("Local storage", value: status.storageBytes.formatted(.byteCount(style: .file)))
                    if !status.isInferenceSupported {
                        Text(unsupportedMessage)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Hugging Face access") {
                SecureField(hasToken ? "Replace token" : "Hugging Face token", text: $token)
                    .accessibilityIdentifier("model-token")
                Button("Save token") { setToken(token) }
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if hasToken {
                    Button("Remove token", role: .destructive) { setToken(nil) }
                }
            }
            Section("Download and test") {
                if transferInProgress {
                    if isDownloading {
                        ProgressView("Downloading model…", value: downloadFraction)
                    } else {
                        ProgressView("Downloading model…")
                    }
                } else {
                    Button(status?.isDownloaded == true ? "Model downloaded" : "Download model", action: download)
                        .disabled(status?.isInferenceSupported != true || status?.isDownloaded == true || isDiagnosing)
                }
                if isDiagnosing {
                    ProgressView("Testing local generation…")
                } else {
                    Button("Run model diagnostic", action: runDiagnostic)
                        .disabled(status?.isDownloaded != true || status?.isInferenceSupported != true || transferInProgress)
                        .accessibilityIdentifier("model-diagnostic")
                }
                if let diagnostic {
                    LabeledContent("Structured output", value: "Passed")
                    LabeledContent(
                        "Time to first token",
                        value: diagnostic.firstTokenSeconds.formatted(.number.precision(.fractionLength(2))) + " s"
                    )
                    LabeledContent("Tokens per second", value: diagnostic.tokensPerSecond.formatted(.number.precision(.fractionLength(1))))
                }
                if let message {
                    Text(message)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("model-message")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("MLX Models")
        .task {
            await refreshStatus()
            do {
                hasToken = try await manager.hasToken()
                while status?.isDownloading == true, !isDownloading {
                    try await Task.sleep(for: .seconds(1))
                    await refreshStatus()
                }
            } catch is CancellationError {
            } catch { showError(error) }
        }
    }

    private var transferInProgress: Bool { isDownloading || status?.isDownloading == true }

    private var unsupportedMessage: String {
        #if targetEnvironment(simulator)
        "Local inference requires a physical device."
        #else
        "This device does not support the selected model."
        #endif
    }

    private func refreshStatus() async {
        let updated = await manager.status()
        status = updated
        repository = updated.repository.rawValue
    }

    private func saveRepository() {
        Task {
            do {
                try await manager.setRepository(repository)
                diagnostic = nil
                message = nil
                await refreshStatus()
            } catch { showError(error) }
        }
    }

    private func setToken(_ value: String?) {
        Task {
            do {
                try await manager.setToken(value)
                token = ""
                hasToken = try await manager.hasToken()
                message = nil
            } catch { showError(error) }
        }
    }

    private func download() {
        isDownloading = true
        message = nil
        downloadFraction = 0
        Task {
            do {
                try await manager.downloadModel { fraction in downloadFraction = fraction }
            } catch {
                showError(error, fallback: "The model couldn’t be downloaded. Check your connection, model ID and repository access.")
            }
            await refreshStatus()
            isDownloading = false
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
        .onReceive(NotificationCenter.default.publisher(for: .healthTrackerModelReadinessDidChange)) { _ in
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
        return modelStatus.isDownloaded ? "Model ready" : "Model not downloaded"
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
