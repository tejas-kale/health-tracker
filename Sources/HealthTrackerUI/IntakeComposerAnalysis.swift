import Foundation
import HealthTrackerCore
import HealthTrackerInference

extension IntakeComposer {
    static func analyze(_ capture: IntakeCapture, store: HealthStore) async throws -> IntakeComposerReview {
        #if os(iOS)
        let timeout: Duration = .seconds(20)
        #else
        let timeout: Duration = .seconds(90)
        #endif

        let extraction = try await IntakeAnalysis(store: store, engine: HealthModelManager.shared).extract(
            text: capture.text,
            photo: capture.photo?.jpegData,
            timeout: timeout
        )
        var intake = try extraction.applying(to: capture.draft())
        intake.enrichmentStatus = .confirmed
        return IntakeComposerReview(
            intake: intake,
            shortRationale: extraction.shortRationale,
            confidence: extraction.confidence
        )
    }
}
