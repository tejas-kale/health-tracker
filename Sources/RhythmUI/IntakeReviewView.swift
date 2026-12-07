import Foundation
import RhythmCore
import SwiftUI

struct IntakeReviewView: View {
    let store: HealthStore
    let review: IntakeComposerReview
    let photoJPEG: Data?
    let selectedDish: Bool
    let onSaved: () -> Void
    let title: String

    @State private var draft: Intake
    @FocusState private var nameFocused: Bool
    @State private var slipContext = ""
    @State private var phase = 0
    @State private var showError = false

    init(
        store: HealthStore,
        review: IntakeComposerReview,
        photoJPEG: Data?,
        selectedDish: Bool,
        title: String = "Review Intake",
        onSaved: @escaping () -> Void
    ) {
        self.title = title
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
                    .focused($nameFocused)
                    .accessibilityIdentifier("review-dish-name")
                DatePicker("Date and time", selection: $draft.occurredAt)
                Picker("Intake kind", selection: $draft.kind) {
                    ForEach(IntakeKind.allCases, id: \.self) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }
            IntakeSignalsSections(store: store, draft: $draft, phase: phase) {
                if inferred { inferenceNote }
            }
            if slip {
                Section("Slip context") {
                    TextField("Context (optional)", text: $slipContext)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(title)
        #if os(macOS)
        // macOS focuses the first field with its text selected, so one keystroke
        // would replace the dish name. Start with nothing focused instead.
        .task {
            await Task.yield()
            nameFocused = false
        }
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .frame(minWidth: 470, minHeight: 520)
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

    /// Extraction and enrichment set a confidence; Saved Dishes and plain drafts don't.
    private var inferred: Bool { review.confidence != nil }

    private var inferenceNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Inferred from your description · change anything that’s wrong", systemImage: "sparkles")
            if let rationale = review.shortRationale?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rationale.isEmpty {
                Text(rationale)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inference-note")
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
