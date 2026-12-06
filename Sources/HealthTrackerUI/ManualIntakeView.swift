import Foundation
import HealthTrackerCore
import SwiftUI

struct ManualIntakeView: View {
    @Environment(\.dismiss) private var dismiss
    let store: HealthStore
    let isEditing: Bool

    @State private var draft: Intake
    @State private var plants: String
    @State private var activePhase = 0
    @State private var showError = false
    @State private var confirmDelete = false

    init(store: HealthStore, intake: Intake? = nil, occurredAt: Date = Date()) {
        self.store = store
        isEditing = intake != nil
        _draft = State(initialValue: intake ?? Intake(occurredAt: occurredAt))
        _plants = State(initialValue: intake?.plantSpecies.joined(separator: ", ") ?? "")
    }

    var body: some View {
        Form {
            Section {
                Picker("Intake kind", selection: $draft.kind) {
                    ForEach(IntakeKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                TextField("Label (optional)", text: $draft.label)
                    .accessibilityIdentifier("intake-label")
                DatePicker("Date and time", selection: $draft.occurredAt)
            }
            Section("Habits") {
                Toggle("Liquid Sugar or sweetener", isOn: $draft.liquidSugar)
                if draft.kind == .beverage, !draft.liquidSugar {
                    Toggle("Breaks a fast", isOn: $draft.breaksFast)
                    Text("Water, black coffee, and plain tea can leave the fast running.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if activePhase >= 3, draft.kind != .beverage { wholeFood }
                if activePhase >= 4 {
                    Toggle("Fermented Serving", isOn: $draft.fermentedServing)
                    plantSpecies
                }
                if activePhase < 4 {
                    DisclosureGroup("More signals") {
                        if activePhase < 3, draft.kind != .beverage { wholeFood }
                        Toggle("Fermented Serving", isOn: $draft.fermentedServing)
                        plantSpecies
                    }
                }
            }
            if !draft.slipHabits(activePhase: activePhase).isEmpty {
                Section("Slip context") {
                    TextField("Context (optional)", text: $draft.slipContext.orEmpty)
                }
            }
            if isEditing {
                Section {
                    Button("Delete Intake", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("delete-intake")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(isEditing ? "Edit Intake" : "Log Intake")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .frame(minWidth: 450, minHeight: 420)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
                    .accessibilityIdentifier("close-log")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save Intake", action: save)
                    .accessibilityIdentifier("save-intake")
            }
        }
        .task(id: draft.occurredAt) {
            do {
                activePhase = try store.phase(on: draft.occurredAt) ?? 0
            } catch {
                showError = true
            }
        }
        .alert("Intake couldn’t be updated", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
        .confirmationDialog("Delete this Intake?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        }
    }

    private var wholeFood: some View {
        Picker("Whole Food", selection: $draft.wholeFood) {
            Text("Unspecified").tag(nil as Bool?)
            Text("Whole Food").tag(Optional(true))
            Text("Refined or ultra-processed").tag(Optional(false))
        }
    }

    private var plantSpecies: some View {
        TextField("Plant Species, separated by commas", text: $plants)
    }

    private func save() {
        var intake = draft
        intake.label = intake.label.trimmingCharacters(in: .whitespacesAndNewlines)
        intake.slipContext = intake.slipContext.flatMap { context in
            let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if intake.kind != .beverage || intake.liquidSugar {
            intake.breaksFast = true
        }
        intake.plantSpecies = plants.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        do {
            try store.saveIntake(intake)
            dismiss()
        } catch {
            showError = true
        }
    }

    private func delete() {
        do {
            try store.deleteIntake(id: draft.id)
            dismiss()
        } catch {
            showError = true
        }
    }
}

private extension Optional where Wrapped == String {
    var orEmpty: String {
        get { self ?? "" }
        set { self = newValue.isEmpty ? nil : newValue }
    }
}
