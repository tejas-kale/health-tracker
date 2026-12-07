import Foundation
import RhythmCore
import SwiftUI

struct PlantSpeciesEditor: View {
    let store: HealthStore
    @Binding var plantSpecies: [String]

    @State private var query = ""
    @State private var selection: [PlantSpecies] = []
    @State private var matches: [PlantSpecies] = []
    @State private var managing = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("Plant Species") {
                Text(selection.count, format: .number)
                    .foregroundStyle(.secondary)
            }
            if !selection.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), spacing: 8)], alignment: .leading) {
                    ForEach(selection) { plant in
                        Button {
                            plantSpecies = selection.filter { $0.id != plant.id }.map(\.id)
                        } label: {
                            Label(plant.name, systemImage: "xmark.circle")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(plant.name)")
                    }
                }
            }

            TextField("Find or add a Plant Species", text: $query)
                .accessibilityIdentifier("plant-species-search")
                .onSubmit(addQuery)

            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(matches) { plant in
                    Button {
                        add(plant)
                    } label: {
                        Label(plant.name, systemImage: "plus.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(selection.contains { $0.id == plant.id })
                }
                Button("Add “\(query)”", action: addQuery)
                    .buttonStyle(.borderless)
            }

            Button("Manage Plant Species") { managing = true }
                .font(.caption)
                .buttonStyle(.borderless)
        }
        .task(id: plantSpecies) { refreshSelection() }
        .task(id: query) { refreshMatches() }
        .sheet(isPresented: $managing, onDismiss: refreshSelection) {
            PlantSpeciesManagementView(store: store, recent: selection)
        }
        .alert("Plant Species unavailable", isPresented: errorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private func refreshSelection() {
        do {
            selection = try store.canonicalPlantSpecies(for: plantSpecies)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func refreshMatches() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            matches = []
            return
        }
        do {
            matches = try store.searchPlantSpecies(matching: query, limit: 5)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func add(_ plant: PlantSpecies) {
        let ids = selection.map(\.id)
        plantSpecies = ids.contains(plant.id) ? ids : ids + [plant.id]
        query = ""
    }

    private func addQuery() {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            add(try store.addPlantSpecies(named: query))
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct FermentedServingToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text("Fermented Serving")
            Text("Live, raw, unsweetened, such as plain dahi or kefir")
        }
        .accessibilityHint("Cooked ferments and sourdough still count toward Plant Species")
    }
}
