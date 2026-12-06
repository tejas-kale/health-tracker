import HealthTrackerCore
import SwiftUI

struct TodayHealthFooter: View {
    let store: HealthStore
    let day: DateInterval

    @State private var health: TodayHealthSnapshot?
    @State private var loadFailed = false
    #if os(iOS)
    @State private var appleHealth = AppleHealthAccess.shared
    @State private var authorizationError = false
    #endif

    var body: some View {
        JournalCard {
            Text("State of Mind · Apple Health")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let states = health?.statesOfMind, !states.isEmpty {
                ForEach(states) { state in
                    stateRow(state)
                }
            } else if loadFailed {
                Text("State of Mind is unavailable.")
                    .foregroundStyle(.secondary)
            } else {
                Text("No State of Mind entries today.")
                    .foregroundStyle(.secondary)
            }

            #if os(iOS)
            if appleHealth.isAvailable && !appleHealth.hasRequestedAccess {
                Button("Connect Apple Health") {
                    Task {
                        do {
                            try await appleHealth.requestAccess()
                            authorizationError = false
                        } catch {
                            authorizationError = true
                        }
                    }
                }
                .buttonStyle(.borderless)
            }
            if authorizationError {
                Text("Apple Health permissions couldn’t open. Try again.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let message = appleHealth.refreshMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            #endif

            Divider()
                .padding(.vertical, 4)
            Text("Movement")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            movement
        }
        .task(id: day.start) {
            do {
                for try await update in store.todayHealthUpdates(for: day) {
                    health = update
                    loadFailed = false
                }
            } catch is CancellationError {
            } catch {
                loadFailed = true
            }
        }
    }

    private func stateRow(_ state: StateOfMind) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            LabeledContent {
                Text(state.timestamp, format: .dateTime.hour().minute())
                    .foregroundStyle(.secondary)
            } label: {
                Text(state.feeling)
            }
            let descriptors = state.labels + state.associations
            if !descriptors.isEmpty {
                Text(descriptors.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
    }

    @ViewBuilder private var movement: some View {
        if let health {
            let recent = health.movements.filter { $0.timestamp >= day.start && $0.timestamp < day.end }
            if let steps = recent.first(where: { $0.kind == .steps })?.steps {
                Text("\(steps.formatted()) steps")
                    .font(.subheadline)
            }
            let workouts = recent.filter { $0.kind == .workout }
            ForEach(workouts) { workout in
                LabeledContent {
                    if let duration = workout.durationSeconds {
                        Text("\((duration / 60).formatted(.number.precision(.fractionLength(0)))) min")
                            .foregroundStyle(.secondary)
                    }
                } label: {
                    Text(workout.activity)
                }
                .font(.subheadline)
            }
            if recent.isEmpty {
                Text("No Movement logged today.")
                    .foregroundStyle(.secondary)
            }
        } else if loadFailed {
            Text("Movement is unavailable.")
                .foregroundStyle(.secondary)
        }
    }
}
