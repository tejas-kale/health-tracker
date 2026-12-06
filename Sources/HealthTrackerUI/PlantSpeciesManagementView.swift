import Foundation
import HealthTrackerCore
import SwiftUI

struct PlantSpeciesManagementView: View {
    @Environment(\.dismiss) private var dismiss
    let store: HealthStore
    let recent: [PlantSpecies]

    @State private var query = ""
    @State private var matches: [PlantSpecies] = []
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                TextField("Find a Plant Species", text: $query)
                if query.isEmpty, !recent.isEmpty {
                    Section("Recently logged") {
                        ForEach(recent) { plant in
                            NavigationLink(plant.name, value: plant)
                        }
                    }
                }
                Section("Catalog") {
                    ForEach(matches) { plant in
                        NavigationLink(plant.name, value: plant)
                    }
                }
            }
            .navigationTitle("Manage Plant Species")
            .navigationDestination(for: PlantSpecies.self) { plant in
                PlantSpeciesEditView(store: store, plant: plant)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: query) { refresh() }
            .onAppear(perform: refresh)
            .alert("Plant Species unavailable", isPresented: errorPresented) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 450, minHeight: 420)
        #endif
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private func refresh() {
        do {
            matches = try store.searchPlantSpecies(matching: query, limit: 30)
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct PlantSpeciesEditView: View {
    @Environment(\.dismiss) private var dismiss
    let store: HealthStore
    let plant: PlantSpecies

    @State private var name: String
    @State private var query = ""
    @State private var matches: [PlantSpecies] = []
    @State private var target: PlantSpecies?
    @State private var confirmingMerge = false
    @State private var error: String?

    init(store: HealthStore, plant: PlantSpecies) {
        self.store = store
        self.plant = plant
        _name = State(initialValue: plant.name)
    }

    var body: some View {
        Form {
            Section("Rename") {
                TextField("Name", text: $name)
                Button("Save name") {
                    update { try store.renamePlantSpecies(plant.id, to: name) }
                }
                .disabled(name == plant.name || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Section("Merge into another Plant Species") {
                TextField("Find the species to keep", text: $query)
                ForEach(matches) { match in
                    Button(match.name) {
                        target = match
                        confirmingMerge = true
                    }
                }
            }
        }
        .navigationTitle(plant.name)
        .task(id: query) {
            guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                matches = []
                return
            }
            do {
                matches = try store.searchPlantSpecies(matching: query).filter { $0.id != plant.id }
            } catch {
                self.error = error.localizedDescription
            }
        }
        .confirmationDialog("Merge Plant Species?", isPresented: $confirmingMerge, titleVisibility: .visible, presenting: target) { match in
            Button("Merge into \(match.name)") {
                update { try store.mergePlantSpecies(plant.id, into: match.id) }
            }
        } message: { match in
            Text("Past Intake will count \(plant.name) and \(match.name) as one species.")
        }
        .alert("Plant Species couldn’t be updated", isPresented: errorPresented) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private var errorPresented: Binding<Bool> {
        Binding(get: { error != nil }, set: { if !$0 { error = nil } })
    }

    private func update(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
