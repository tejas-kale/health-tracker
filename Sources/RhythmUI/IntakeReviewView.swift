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
    let onRequestDelete: (() -> Void)?

    @State private var draft: Intake
    @FocusState private var nameFocused: Bool
    @State private var slipContext = ""
    @State private var phase = 0
    @State private var showError = false
    #if os(iOS)
    @State private var showDateEditor = false
    #endif

    init(
        store: HealthStore,
        review: IntakeComposerReview,
        photoJPEG: Data?,
        selectedDish: Bool,
        title: String = "Review Intake",
        onRequestDelete: (() -> Void)? = nil,
        onSaved: @escaping () -> Void
    ) {
        self.title = title
        self.store = store
        self.review = review
        self.photoJPEG = photoJPEG
        self.selectedDish = selectedDish
        self.onRequestDelete = onRequestDelete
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
                intakeFields
            }
            IntakeSignalsSections(store: store, draft: $draft, phase: phase, compact: usesCompactEditor) {
                if inferred { inferenceNote }
            }
            if slip {
                Section("Slip context") {
                    TextField("Context (optional)", text: $slipContext)
                }
            }
            #if os(iOS)
            if let onRequestDelete {
                Section {
                    Button("Delete", role: .destructive, action: onRequestDelete)
                        .accessibilityIdentifier("delete-intake")
                        .listRowBackground(Color.clear)
                }
            }
            #endif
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
        .sheet(isPresented: $showDateEditor) {
            dateEditor
        }
        #else
        .frame(minWidth: 470, minHeight: 520)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if usesCompactEditor {
                    Button(action: save) {
                        Label("Save", systemImage: "checkmark")
                            .labelStyle(.iconOnly)
                    }
                    .accessibilityIdentifier("save-intake")
                } else {
                    Button("Save Intake", action: save)
                        .accessibilityIdentifier("save-intake")
                }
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

    @ViewBuilder
    private var intakeFields: some View {
        #if os(iOS)
        if usesCompactEditor {
            VStack(alignment: .leading, spacing: 3) {
                Text("Name")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                nameField
                    .font(.headline)
            }
            LabeledContent("When") {
                Button {
                    showDateEditor = true
                } label: {
                    Text(draft.occurredAt.formatted(date: .abbreviated, time: .shortened))
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("Date and time")
                .accessibilityValue(draft.occurredAt.formatted(date: .abbreviated, time: .shortened))
                .accessibilityIdentifier("edit-intake-date-time")
            }
            Picker("Type", selection: $draft.kind) {
                intakeKinds
            }
            .pickerStyle(.menu)
            .accessibilityValue(draft.kind.title)
            .accessibilityIdentifier("edit-intake-kind")
        } else {
            standardFields
        }
        #else
        standardFields
        #endif
    }

    private var standardFields: some View {
        Group {
            nameField
            DatePicker("Date and time", selection: $draft.occurredAt)
            Picker("Intake kind", selection: $draft.kind) {
                intakeKinds
            }
            .pickerStyle(.segmented)
        }
    }

    private var nameField: some View {
        TextField("Dish name", text: $draft.label)
            .focused($nameFocused)
            .accessibilityIdentifier("review-dish-name")
    }

    private var intakeKinds: some View {
        ForEach(IntakeKind.allCases, id: \.self) { kind in
            Text(kind.title).tag(kind)
        }
    }

    private var usesCompactEditor: Bool {
        #if os(iOS)
        onRequestDelete != nil
        #else
        false
        #endif
    }

    #if os(iOS)
    private var dateEditor: some View {
        NavigationStack {
            Form {
                DatePicker("Date and time", selection: $draft.occurredAt)
                    .datePickerStyle(.graphical)
                    .accessibilityIdentifier("edit-intake-date-picker")
            }
            .formStyle(.grouped)
            .navigationTitle("Date and time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showDateEditor = false }
                }
            }
        }
    }
    #endif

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
