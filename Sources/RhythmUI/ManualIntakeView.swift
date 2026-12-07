import Foundation
import RhythmCore
import SwiftUI

struct ManualIntakeView: View {
    @Environment(\.dismiss) private var dismiss
    let store: HealthStore
    let photoJPEG: Data?
    let onSaved: (() -> Void)?

    @State private var draft: Intake
    @State private var activePhase = 0
    @State private var showError = false

    init(
        store: HealthStore,
        occurredAt: Date = Date(),
        prefill: Intake? = nil,
        photoJPEG: Data? = nil,
        onSaved: (() -> Void)? = nil
    ) {
        self.store = store
        self.photoJPEG = photoJPEG
        self.onSaved = onSaved
        _draft = State(initialValue: prefill ?? Intake(occurredAt: occurredAt))
    }

    var body: some View {
        Form {
            Section {
                TextField("Dish name (optional)", text: $draft.label)
                    .accessibilityIdentifier("intake-label")
                DatePicker("Date and time", selection: $draft.occurredAt)
                Picker("Intake kind", selection: $draft.kind) {
                    ForEach(IntakeKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
            IntakeSignalsSections(store: store, draft: $draft, phase: activePhase)
            if !draft.slipHabits(activePhase: activePhase).isEmpty {
                Section("Slip context") {
                    TextField("Context (optional)", text: $draft.slipContext.orEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Log Intake")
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
                activePhase = try store.phase(at: draft.occurredAt) ?? 0
            } catch {
                showError = true
            }
        }
        .alert("Intake couldn’t be updated", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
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
        do {
            try store.saveIntake(intake, photoJPEG: photoJPEG)
            if let onSaved { onSaved() } else { dismiss() }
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
