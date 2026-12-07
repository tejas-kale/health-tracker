import Foundation
import HealthTrackerCore
import SwiftUI

struct HealthTrackerSettingsView: View {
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
                    Label("MLX Models", systemImage: "cpu")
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
        .navigationTitle("Program")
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
        .navigationTitle("Dietary Profile")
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
                MetricSettingsForm(store: store, settings: settings)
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
                Text("Health Tracker reads the data you choose to share in Apple Health.")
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
