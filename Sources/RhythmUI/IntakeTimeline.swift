import Foundation
import RhythmCore
import SwiftUI

struct IntakeTimeline: View {
    let store: HealthStore
    let day: DateInterval

    @State private var transitions: [PhaseTransition] = []
    @State private var intakes: [Intake] = []
    @State private var selection: Intake?
    @State private var loadFailed = false
    @State private var showQueueError = false

    var body: some View {
        JournalCard {
            Text("Intake Timeline")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if loadFailed {
                Text("Intake couldn’t be loaded.")
                    .foregroundStyle(.secondary)
            } else if intakes.isEmpty {
                Text("No Intake logged today.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(intakes) { intake in
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Button {
                            selection = intake
                        } label: {
                            intakeRow(intake)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(intake.enrichmentStatus == .needsReview ? "Reviews extracted Intake" : "Edits this Intake")
                        .accessibilityIdentifier("intake-row")
                        .contextMenu {
                            if intake.enrichmentStatus != .pending && intake.enrichmentStatus != .running {
                                Button("Re-analyze on Mac") { reanalyze(intake) }
                            }
                        }
                        if intake.enrichmentStatus == .failed {
                            HStack(spacing: 12) {
                                Button("Retry on Mac") { reanalyze(intake) }
                                Button("Edit manually") { selection = intake }
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }
            }
        }
        .task(id: day) {
            do {
                for try await update in store.intakeUpdates(in: day) {
                    intakes = update
                    loadFailed = false
                }
            } catch is CancellationError {
            } catch {
                loadFailed = true
            }
        }
        .task {
            do {
                for try await update in store.phaseTransitionUpdates() { transitions = update }
            } catch is CancellationError {
            } catch {
                transitions = []
            }
        }
        .sheet(item: $selection) { intake in
            NavigationStack {
                IntakeEditSheet(store: store, intake: intake) {
                    selection = nil
                }
            }
        }
        .alert("Intake couldn’t be queued", isPresented: $showQueueError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func reanalyze(_ intake: Intake) {
        do {
            try store.requestIntakeEnrichment(id: intake.id)
        } catch {
            showQueueError = true
        }
    }

    private func intakeRow(_ intake: Intake) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let photoID = intake.photoID {
                TimelineIntakePhoto(store: store, photoID: photoID, fallbackIcon: intake.kind.icon)
            } else {
                Image(systemName: intake.kind.icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(intake.title)
                    .font(.subheadline.weight(.semibold))
                if let status = enrichmentLabel(intake.enrichmentStatus) {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                let phase = PhaseTransition.phase(at: intake.occurredAt, in: transitions)
                if !intake.slipHabits(activePhase: phase).isEmpty {
                    Text("Slip")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.secondary.opacity(0.13), in: Capsule())
                        .foregroundStyle(.secondary)
                    if let context = intake.slipContext {
                        Text(context)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Text(intake.occurredAt, format: .dateTime.hour().minute())
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(minHeight: 44, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func enrichmentLabel(_ status: EnrichmentStatus) -> String? {
        switch status {
        case .pending, .running: "Pending extraction"
        case .needsReview: "Review · Confirm"
        case .failed: "Extraction unavailable"
        case .none, .confirmed: nil
        }
    }
}

private struct TimelineIntakePhoto: View {
    let store: HealthStore
    let photoID: UUID
    let fallbackIcon: String

    @State private var jpeg: Data?

    var body: some View {
        Group {
            if let jpeg {
                IntakePhotoImage(jpegData: jpeg, width: 50, height: 44)
            } else {
                Image(systemName: fallbackIcon)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
            }
        }
        .task(id: photoID) {
            do {
                for try await data in store.intakePhotoUpdates(id: photoID) {
                    jpeg = data?.jpegData
                }
            } catch {
                jpeg = nil
            }
        }
    }
}

/// Reviewing an extracted Intake and editing a confirmed one share the Review screen.
private struct IntakeEditSheet: View {
    let store: HealthStore
    let intake: Intake
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var photo: Data?
    @State private var confirmDelete = false
    @State private var deleteFailed = false

    var body: some View {
        IntakeReviewView(
            store: store,
            review: IntakeComposerReview(
                intake: intake,
                shortRationale: intake.enrichmentRationale,
                confidence: intake.enrichmentConfidence
            ),
            photoJPEG: photo,
            selectedDish: false,
            title: intake.enrichmentStatus == .needsReview ? "Review Intake" : "Edit Intake",
            onRequestDelete: { confirmDelete = true },
            onSaved: onSaved
        )
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                #if os(iOS)
                Button {
                    dismiss()
                } label: {
                    Label("Cancel", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                }
                .accessibilityIdentifier("close-edit")
                #else
                Button("Cancel") { dismiss() }
                    .accessibilityIdentifier("close-edit")
                #endif
            }
            #if os(macOS)
            ToolbarItem(placement: .destructiveAction) {
                Button("Delete", role: .destructive) { confirmDelete = true }
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("delete-intake")
            }
            #endif
        }
        .confirmationDialog("Delete this Intake?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                do {
                    try store.deleteIntake(id: intake.id)
                    onSaved()
                } catch {
                    deleteFailed = true
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Intake couldn’t be deleted", isPresented: $deleteFailed) {
            Button("OK", role: .cancel) {}
        }
        .task(id: intake.photoID) {
            if let id = intake.photoID {
                photo = try? store.intakePhoto(id: id)?.jpegData
            }
        }
    }
}
