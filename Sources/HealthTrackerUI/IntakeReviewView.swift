import Foundation
import HealthTrackerCore
import SwiftUI

struct IntakeReviewView: View {
    let store: HealthStore
    let review: IntakeComposerReview
    let photoJPEG: Data?
    let selectedDish: Bool
    let onSaved: () -> Void

    @State private var draft: Intake
    @State private var slipContext = ""
    @State private var phase = 0
    @State private var showError = false

    init(
        store: HealthStore,
        review: IntakeComposerReview,
        photoJPEG: Data?,
        selectedDish: Bool,
        onSaved: @escaping () -> Void
    ) {
        self.store = store
        self.review = review
        self.photoJPEG = photoJPEG
        self.selectedDish = selectedDish
        self.onSaved = onSaved
        _draft = State(initialValue: review.intake)
        _slipContext = State(initialValue: review.intake.slipContext ?? "")
    }

    var body: some View {
        Form {
            Section {
                if let photoJPEG {
                    IntakePhotoImage(jpegData: photoJPEG, width: 120, height: 92)
                }
                TextField("Dish name", text: $draft.label)
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("review-dish-name")
                DatePicker("Date and time", selection: $draft.occurredAt)
                Picker("Intake kind", selection: $draft.kind) {
                    ForEach(IntakeKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
            Section("Habits") {
                Toggle("Liquid Sugar or sweetener", isOn: $draft.liquidSugar)
                    .toggleStyle(.button)
                    .buttonBorderShape(.capsule)
                if draft.kind == .beverage, phase >= 2, !draft.liquidSugar {
                    Toggle("Breaks a fast", isOn: $draft.breaksFast)
                        .toggleStyle(.button)
                        .buttonBorderShape(.capsule)
                }
                if phase >= 3, draft.kind != .beverage { wholeFood }
                if phase >= 4 { diversitySignals }
                if phase < 4 {
                    DisclosureGroup("More signals") {
                        if phase < 3, draft.kind != .beverage { wholeFood }
                        diversitySignals
                    }
                }
            }
            if slip || (review.confidence ?? 1) < 0.65 {
                if let rationale = review.shortRationale, !rationale.isEmpty {
                    Text(rationale)
                        .lineLimit(1)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(rationale)
                }
            }
            if slip {
                TextField("Slip context (optional)", text: $slipContext)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Review Intake")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save Intake", action: save)
                    .accessibilityIdentifier("save-intake")
            }
        }
        .task(id: draft.occurredAt) {
            do {
                phase = try store.phase(at: draft.occurredAt) ?? 0
            } catch {
                showError = true
            }
        }
        .alert("Intake couldn’t be updated", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
    }

    private var slip: Bool {
        !draft.slipHabits(activePhase: phase).isEmpty
    }

    private var wholeFood: some View {
        Picker("Whole Food", selection: $draft.wholeFood) {
            Text("Unspecified").tag(nil as Bool?)
            Text("Whole Food").tag(Optional(true))
            Text("Refined or ultra-processed").tag(Optional(false))
        }
    }

    @ViewBuilder private var diversitySignals: some View {
        FermentedServingToggle(isOn: $draft.fermentedServing)
        PlantSpeciesEditor(store: store, plantSpecies: $draft.plantSpecies)
    }

    private func save() {
        var intake = draft
        let context = slipContext.trimmingCharacters(in: .whitespacesAndNewlines)
        intake.label = intake.label.trimmingCharacters(in: .whitespacesAndNewlines)
        intake.slipContext = context.isEmpty ? nil : context
        if intake.kind != .beverage || intake.liquidSugar { intake.breaksFast = true }
        do {
            try store.saveIntake(
                intake,
                photoJPEG: intake.photoID == nil ? photoJPEG : nil,
                rememberDish: selectedDish || !intake.hasSameSignals(as: review.intake)
            )
            onSaved()
        } catch {
            showError = true
        }
    }
}
