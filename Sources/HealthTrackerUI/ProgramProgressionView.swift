import HealthTrackerCore
import SwiftUI

struct ProgramProgressionView: View {
    let store: HealthStore
    let program: Program
    let date: Date

    @State private var showError = false

    var body: some View {
        Group {
            if program.isReadyToAdvance(on: date) {
                JournalCard {
                    Text("Ready for the next Phase?")
                        .font(.headline)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { readinessActions }
                        VStack(alignment: .leading, spacing: 8) { readinessActions }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if let focus = program.focusHabit(on: date) {
                        Label("Focus this week: \(focus.title)", systemImage: "leaf")
                            .font(.subheadline)
                    }
                    Menu("Program options", systemImage: "ellipsis.circle") {
                        if program.isInMaintenance {
                            Menu("Focus for one week") {
                                ForEach(Habit.allCases, id: \.self) { habit in
                                    Button(habit.title) { update { try store.startFocusWeek(habit) } }
                                }
                            }
                            Button("Start a new Program") { update { try store.resetProgram() } }
                        } else {
                            Button(program.advanceTitle, action: advance)
                        }
                    }
                    .font(.subheadline)
                }
            }
        }
        .alert("Program couldn’t be updated", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
    }

    @ViewBuilder private var readinessActions: some View {
        Button(program.advanceTitle, action: advance)
            .buttonStyle(.borderedProminent)
        Button("Hold another week") { update { try store.holdPhase() } }
            .buttonStyle(.bordered)
    }

    private func advance() {
        update { try store.advancePhase(from: program.phase) }
    }

    private func update(_ action: () throws -> Void) {
        do {
            try action()
        } catch {
            showError = true
        }
    }
}
