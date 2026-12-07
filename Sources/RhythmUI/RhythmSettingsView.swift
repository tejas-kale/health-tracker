import Foundation
import RhythmCore
import SwiftUI

#if os(macOS)
struct MacSettingsView: View {
    let store: HealthStore

    var body: some View {
        TabView {
            Tab("Program", systemImage: "calendar") {
                ProgramSettingsView(store: store)
            }
            Tab("Dietary Profile", systemImage: "leaf") {
                DietaryProfileSettingsView(store: store)
            }
            Tab("Measurements", systemImage: "ruler") {
                MeasurementSettingsDestination(store: store)
            }
            Tab("Model", systemImage: "cpu") {
                ModelSettingsView()
            }
            Tab("Data & Backup", systemImage: "externaldrive") {
                DataBackupSettingsView(store: store)
            }
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 440, idealHeight: 520)
    }
}
#endif

#if os(iOS)
struct RhythmSettingsView: View {
    let store: HealthStore

    var body: some View {
        Form {
            Section("Journal") {
                NavigationLink {
                    ProgramSettingsView(store: store)
                } label: {
                    Label("Program", systemImage: "calendar")
                }
                .accessibilityIdentifier("settings-program")
                NavigationLink {
                    DietaryProfileSettingsView(store: store)
                } label: {
                    Label("Dietary Profile", systemImage: "leaf")
                }
                .accessibilityIdentifier("settings-dietary-profile")
                NavigationLink {
                    MeasurementSettingsDestination(store: store)
                } label: {
                    Label("Measurements & Movement", systemImage: "ruler")
                }
                .accessibilityIdentifier("settings-measurements")
            }
            Section("On this device") {
                #if os(iOS)
                NavigationLink {
                    AppleHealthSettingsView()
                } label: {
                    Label("Apple Health", systemImage: "heart.text.clipboard")
                }
                .accessibilityIdentifier("settings-apple-health")
                NavigationLink {
                    NudgeSettingsView()
                } label: {
                    Label("Nudges", systemImage: "bell")
                }
                .accessibilityIdentifier("settings-nudges")
                #endif
                NavigationLink {
                    ModelSettingsView()
                } label: {
                    Label("On-Device Model", systemImage: "cpu")
                }
                .accessibilityIdentifier("settings-mlx-models")
                NavigationLink {
                    DataBackupSettingsView(store: store)
                } label: {
                    Label("Data & Backup", systemImage: "externaldrive")
                }
                .accessibilityIdentifier("settings-data-backup")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }
}
#endif

private struct ProgramSettingsView: View {
    @Environment(\.calendar) private var calendar
    let store: HealthStore
    @State private var configuration: ProgramStartConfiguration?
    @State private var startDate = Date()
    @State private var failure: String?

    var body: some View {
        Form {
            if let configuration {
                let program = configuration.program
                Section("Program") {
                    LabeledContent("Current Phase", value: program.phaseTitle)
                    if configuration.canEditStartDate {
                        DatePicker("Start date", selection: $startDate, displayedComponents: .date)
                            .accessibilityIdentifier("program-settings-start")
                        Button("Save start date", action: saveStartDate)
                            .disabled(calendar.isDate(startDate, inSameDayAs: program.startedAt))
                    } else {
                        LabeledContent("Start date", value: program.startedAt.formatted(date: .abbreviated, time: .omitted))
                    }
                }
                Section("Progression") {
                    ProgramProgressionView(store: store, program: program, date: Date())
                }
            } else if failure == nil {
                ProgressView("Loading Program…")
            }
            if let failure {
                Text(failure).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle("Program")
        #endif
        .task {
            do {
                for try await _ in store.programUpdates() {
                    let updated = try store.programStartConfiguration()
                    if configuration == nil || updated.program.startedAt != configuration?.program.startedAt {
                        startDate = updated.program.startedAt
                    }
                    configuration = updated
                    failure = nil
                }
            } catch is CancellationError {
            } catch {
                failure = "The Program couldn’t be loaded."
            }
        }
    }

    private func saveStartDate() {
        do {
            try store.setInitialProgramStart(startDate, calendar: calendar)
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}

private struct DietaryProfileSettingsView: View {
    let store: HealthStore
    @State private var draft = ""
    @State private var saved: String?
    @State private var failure: String?

    var body: some View {
        Form {
            Section("Dietary Profile") {
                TextField("Describe your usual foods", text: $draft, axis: .vertical)
                    .lineLimit(4...10)
                    .disabled(saved == nil)
                    .accessibilityIdentifier("dietary-profile-text")
                Button("Save Dietary Profile", action: save)
                    .disabled(saved == nil || saved == draft)
                    .accessibilityIdentifier("save-dietary-profile")
            }
            if let failure {
                Text(failure).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle("Dietary Profile")
        #endif
        .task {
            do {
                for try await profile in store.dietaryProfileUpdates() {
                    if saved == nil || draft == saved { draft = profile.text }
                    saved = profile.text
                }
            } catch is CancellationError {
            } catch {
                failure = "The Dietary Profile couldn’t be loaded."
            }
        }
    }

    private func save() {
        do {
            try store.saveDietaryProfile(text: draft)
            let profile = try store.dietaryProfile()
            saved = profile.text
            draft = profile.text
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}

private struct MeasurementSettingsDestination: View {
    let store: HealthStore
    @State private var settings: MetricSettings?
    @State private var unavailable = false

    var body: some View {
        Group {
            if let settings {
                MeasurementSettingsForm(store: store, settings: settings)
            } else if unavailable {
                ContentUnavailableView("Measurements unavailable", systemImage: "ruler")
            } else {
                ProgressView("Loading measurements…")
            }
        }
        .task {
            do { settings = try store.metricSettings() }
            catch { unavailable = true }
        }
    }
}

private struct MeasurementSettingsForm: View {
    let store: HealthStore
    @State private var saved: MetricSettings
    @State private var draft: MetricSettings
    @State private var heightText: String
    @State private var failure: String?

    init(store: HealthStore, settings: MetricSettings) {
        self.store = store
        _saved = State(initialValue: settings)
        _draft = State(initialValue: settings)
        _heightText = State(initialValue: HeightAndUnitsFields.displayHeight(settings))
    }

    var body: some View {
        Form {
            Section("Body Measurements") {
                HeightAndUnitsFields(unit: $draft.unit, heightText: $heightText)
            }
            Section("Movement targets") {
                Stepper(value: $draft.dailyStepTarget, in: 100...100_000, step: 100) {
                    LabeledContent("Daily steps", value: draft.dailyStepTarget.formatted())
                }
                Stepper(value: $draft.weeklyWorkoutTarget, in: 1...99) {
                    LabeledContent("Weekly workouts", value: draft.weeklyWorkoutTarget.formatted())
                }
            }
            Section {
                Button("Save Measurements", action: save)
                    .disabled(!canSave || !hasChanges)
            }
            if let failure {
                Text(failure).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .navigationTitle("Measurements & Movement")
        #endif
    }

    private var pendingSettings: MetricSettings {
        var updated = draft
        updated.heightCm = HeightAndUnitsFields.metricHeight(heightText, unit: draft.unit)
        return updated
    }

    private var canSave: Bool {
        HeightAndUnitsFields.isValid(heightText)
    }

    private var hasChanges: Bool {
        let updated = pendingSettings
        return updated.unit != saved.unit
            || updated.heightCm != saved.heightCm
            || updated.dailyStepTarget != saved.dailyStepTarget
            || updated.weeklyWorkoutTarget != saved.weeklyWorkoutTarget
    }

    private func save() {
        let updated = pendingSettings
        do {
            try store.saveMetricSettings(updated)
            saved = updated
            draft = updated
            heightText = HeightAndUnitsFields.displayHeight(updated)
            failure = nil
        } catch {
            failure = "Couldn’t save. \(error.localizedDescription)"
        }
    }
}

#if os(iOS)
private struct AppleHealthSettingsView: View {
    @State private var access = AppleHealthAccess.shared
    @State private var includeHeight = true
    @State private var requesting = false
    @State private var failure = false

    var body: some View {
        Form {
            Section {
                if access.isAvailable {
                    Toggle("Pre-fill height when available", isOn: $includeHeight)
                    Button(access.hasRequestedAccess ? "Review Apple Health access" : "Request Apple Health access", action: request)
                        .disabled(requesting)
                    if access.hasRequestedAccess {
                        Button("Refresh Apple Health data") { Task { await access.refresh() } }
                            .disabled(access.isRefreshing || requesting)
                    }
                    if access.isRefreshing || requesting { ProgressView() }
                    if let message = access.refreshMessage {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Apple Health isn’t available on this device.")
                }
            } footer: {
                Text("Rhythm reads the data you choose to share in Apple Health.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Apple Health")
        .alert("Apple Health access couldn’t be requested", isPresented: $failure) {
            Button("OK", role: .cancel) {}
        }
    }

    private func request() {
        requesting = true
        Task {
            defer { requesting = false }
            do { try await access.requestAccess(includeHeight: includeHeight) }
            catch { failure = true }
        }
    }
}
#endif
