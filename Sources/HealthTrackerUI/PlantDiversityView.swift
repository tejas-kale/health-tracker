import Foundation
import HealthTrackerCore
import SwiftUI

struct PlantDiversityView: View {
    @Environment(\.colorScheme) private var colorScheme
    let store: HealthStore
    let program: Program?
    @State private var savedDishPlants: [String] = []

    @State private var diversity: PlantDiversity?
    @State private var failed = false
    @State private var managing = false

    var body: some View {
        Group {
            if let program, program.phase >= 4 {
                TimelineView(.everyMinute) { context in
                    JournalCard {
                        if let diversity {
                            meter(diversity)
                        } else if failed {
                            Text("Plant Species couldn’t be loaded.")
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView("Loading Plant Species")
                        }
                    }
                    .task(id: ObservationKey(day: Calendar.current.startOfDay(for: context.date), savedDishPlants: savedDishPlants)) {
                        do {
                            for try await update in store.plantDiversityUpdates(on: context.date, savedDishPlants: savedDishPlants) {
                                diversity = update
                                failed = false
                            }
                        } catch is CancellationError {
                        } catch {
                            failed = true
                        }
                    }
                }
            } else {
                JournalCard {
                    Text("The weekly Plant Species target begins in Phase 4.")
                        .foregroundStyle(.secondary)
                    manageButton
                }
            }
        }
        .task {
            do {
                for try await plants in store.savedDishPlantUpdates() {
                    savedDishPlants = plants
                }
            } catch {
                savedDishPlants = []
            }
        }
        .sheet(isPresented: $managing) {
            PlantSpeciesManagementView(store: store, recent: diversity?.logged ?? [])
        }
    }

    @ViewBuilder private func meter(_ summary: PlantDiversity) -> some View {
        Text("\(summary.count) Plant Species this week")
            .font(.headline)
            .accessibilityIdentifier("plant-diversity-count")
        Text("Monday–Sunday · Target \(PlantDiversity.target.lowerBound)–\(PlantDiversity.target.upperBound)")
            .font(.caption)
            .foregroundStyle(.secondary)
        progress(for: summary.count)
            .padding(.vertical, 4)
        if !summary.logged.isEmpty { chips(summary.logged) }
        Label(
            summary.fermentedServingToday ? "Fermented Serving logged today" : "No Fermented Serving logged today",
            systemImage: summary.fermentedServingToday ? "checkmark.circle" : "circle"
        )
        .font(.subheadline)
        .foregroundStyle(.secondary)
        if !summary.suggestions.isEmpty {
            Text("Not yet this week")
                .font(.subheadline.weight(.semibold))
                .padding(.top, 6)
            chips(summary.suggestions)
        }
        manageButton
    }

    private var manageButton: some View {
        Button("Manage Plant Species") { managing = true }
            .buttonStyle(.borderless)
            .font(.caption)
            .padding(.top, 4)
    }

    private func progress(for count: Int) -> some View {
        let range = PlantDiversity.target
        let scale = Double(range.upperBound + 5)
        let tint = JournalPalette.sage(colorScheme)
        return GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.secondary.opacity(0.13))
                Capsule().fill(tint.opacity(0.25))
                    .frame(width: width * Double(range.upperBound - range.lowerBound) / scale)
                    .offset(x: width * Double(range.lowerBound) / scale)
                Capsule().fill(tint)
                    .frame(width: width * min(Double(count) / scale, 1), height: 4)
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private func chips(_ plants: [PlantSpecies]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(plants) { plant in
                Text(plant.name)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.secondary.opacity(0.10), in: Capsule())
            }
        }
    }

    private struct ObservationKey: Equatable {
        let day: Date
        let savedDishPlants: [String]
    }
}
