#if os(macOS)
import Foundation
import HealthTrackerCore
import HealthTrackerInference
import OSLog
import SwiftUI

struct MacIntakeEnrichmentMonitor: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var draining = false
    @State private var leaseWakeup: Task<Void, Never>?

    let store: HealthStore

    private static let logger = Logger(subsystem: "com.tejaskale.healthtracker", category: "Intake enrichment")

    func body(content: Content) -> some View {
        content
            .task {
                do {
                    for try await _ in store.intakeEnrichmentQueueUpdates() {
                        await drain()
                    }
                } catch is CancellationError {
                } catch {
                    Self.logger.error("Couldn’t observe the Intake enrichment queue.")
                }
            }
            .task(id: scenePhase) {
                if scenePhase == .active { await drain() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthTrackerModelReadinessDidChange)) { _ in
                Task { await drain() }
            }
            .onDisappear { leaseWakeup?.cancel() }
    }

    private func drain() async {
        guard !draining, !Task.isCancelled else { return }
        draining = true
        defer { draining = false }
        let model = await HealthModelManager.shared.status()
        guard model.isDownloaded, model.isInferenceSupported, !model.isGenerating else { return }

        do {
            let analysis = IntakeAnalysis(store: store, engine: HealthModelManager.shared)
            while !Task.isCancelled, let job = try store.claimIntakeEnrichment() {
                do {
                    let result = try await analysis.extract(
                        text: job.intake.captureText ?? job.intake.label,
                        photo: job.photoJPEG,
                        timeout: .seconds(90)
                    )
                    try store.completeIntakeEnrichment(job, applying: result)
                } catch is CancellationError {
                    try store.releaseIntakeEnrichment(job)
                    return
                } catch let error as HealthInferenceFailure where temporarilyUnavailable(error) {
                    try store.releaseIntakeEnrichment(job)
                    return
                } catch {
                    try store.failIntakeEnrichment(job)
                }
            }
            scheduleLeaseRecovery(at: try store.nextIntakeEnrichmentLeaseExpiry())
        } catch {
            Self.logger.error("Couldn’t update the Intake enrichment queue.")
        }
    }

    private func temporarilyUnavailable(_ error: HealthInferenceFailure) -> Bool {
        switch error {
        case .modelNotDownloaded, .temporaryDeferral, .unsupportedHardware, .unavailableInSimulator, .busy:
            true
        case .contextTooLong, .invalidResponse, .invalidPhoto:
            false
        }
    }

    private func scheduleLeaseRecovery(at date: Date?) {
        leaseWakeup?.cancel()
        leaseWakeup = nil
        guard let date, date > Date() else { return }
        leaseWakeup = Task {
            do {
                try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                leaseWakeup = nil
                await drain()
            } catch {
                // A new queue update replaced this wakeup.
            }
        }
    }
}
#endif
