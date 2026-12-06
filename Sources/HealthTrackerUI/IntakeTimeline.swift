import Foundation
import HealthTrackerCore
import SwiftUI

struct IntakeTimeline: View {
    let store: HealthStore
    let day: DateInterval
    let phase: Int

    @State private var intakes: [Intake] = []
    @State private var selection: Intake?
    @State private var loadFailed = false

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
                    Button {
                        selection = intake
                    } label: {
                        intakeRow(intake)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Edits this Intake")
                    .accessibilityIdentifier("intake-row")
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
        .sheet(item: $selection) { intake in
            NavigationStack {
                ManualIntakeView(store: store, intake: intake)
            }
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
                if intake.enrichmentStatus == .pending {
                    Text("Pending extraction")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
