import Foundation
import HealthTrackerCore
import SwiftUI

internal enum SetupCompletion {
    static var key: String {
        #if DEBUG
        if let testStore = ProcessInfo.processInfo.environment["HEALTH_TRACKER_TEST_STORE"],
           UUID(uuidString: testStore) != nil {
            return "healthTracker.onboardingCompleted.\(testStore)"
        }
        #endif
        return "healthTracker.onboardingCompleted"
    }

    static var skipForTesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["HEALTH_TRACKER_SKIP_SETUP"] == "1"
        #else
        false
        #endif
    }
}

struct FirstRunSetupView: View {
    private enum Step: CaseIterable {
        #if os(iOS)
        case health
        #endif
        case measurements, dietaryProfile, program, model
    }

    @Environment(\.calendar) private var calendar
    let store: HealthStore
    let finish: () -> Void

    @State private var index = 0
    @State private var metricSettings: MetricSettings?
    @State private var unit: MeasurementUnit = .metric
    @State private var height = ""
    @State private var profile = ""
    @State private var profileLoaded = false
    @State private var program: ProgramStartConfiguration?
    @State private var startDate = Date()
    @State private var error: String?
    #if os(iOS)
    @State private var appleHealth = AppleHealthAccess.shared
    @State private var includeHeight = true
    @State private var requestingAccess = false
    #endif

    private var step: Step { Step.allCases[index] }

    var body: some View {
        NavigationStack {
            Form {
                stepContent
            }
            .formStyle(.grouped)
            .navigationTitle("Set Up Health Tracker")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if index > 0 {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Back") { index -= 1 }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    nextButton
                }
            }
            .task(id: step) { loadStep() }
            .alert("Setup couldn’t continue", isPresented: Binding(
                get: { error != nil }, set: { if !$0 { error = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
        #if os(macOS)
        .frame(minWidth: 475, idealWidth: 540, minHeight: 340)
        #endif
        .interactiveDismissDisabled()
    }

    @ViewBuilder private var stepContent: some View {
        switch step {
        #if os(iOS)
        case .health:
            Section("Apple Health") {
                Text("Read activity, weight and State of Mind from Apple Health.")
                if appleHealth.isAvailable {
                    Toggle("Pre-fill height when available", isOn: $includeHeight)
                    Button("Continue with Apple Health", action: requestHealthAccess)
                        .disabled(requestingAccess)
                    if requestingAccess { ProgressView("Requesting access…") }
                } else {
                    Text("Apple Health isn’t available on this device.")
                        .foregroundStyle(.secondary)
                }
            }
        #endif
        case .measurements:
            Section("Measurements") {
                if metricSettings != nil {
                    HeightAndUnitsFields(unit: $unit, heightText: $height)
                    Text("Height is optional. It’s used to show your Waist-to-Height Ratio.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Load measurement settings again", action: loadStep)
                }
            }
        case .dietaryProfile:
            Section("Dietary Profile") {
                if profileLoaded {
                    TextField("Dietary Profile", text: $profile, axis: .vertical)
                        .lineLimit(4...8)
                        .accessibilityIdentifier("setup-dietary-profile")
                    Text("This helps the local model recognize familiar dishes and ingredients.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Load Dietary Profile again", action: loadStep)
                }
            }
        case .program:
            Section("Program") {
                if let program {
                    if program.canEditStartDate {
                        DatePicker("Phase 1 start date", selection: $startDate, displayedComponents: .date)
                            .accessibilityIdentifier("setup-program-start")
                    } else {
                        LabeledContent("Current Phase", value: program.program.phaseTitle)
                        LabeledContent("Start date", value: program.program.startedAt.formatted(date: .abbreviated, time: .omitted))
                    }
                } else {
                    Button("Load Program again", action: loadStep)
                }
            }
        case .model:
            Section("Local model") {
                Text("Download a model for on-device Intake extraction and Weekly Reviews, or set it up later.")
                NavigationLink("MLX Models") { ModelSettingsView() }
                    .accessibilityIdentifier("setup-model-settings")
            }
        }
    }

    @ViewBuilder private var nextButton: some View {
        switch step {
        #if os(iOS)
        case .health:
            Button("Skip", action: advance)
                .disabled(requestingAccess)
                .accessibilityIdentifier("setup-skip-health")
        #endif
        case .model:
            Button("Finish setup", action: finish)
                .accessibilityIdentifier("setup-finish")
        default:
            Button("Continue", action: saveAndAdvance)
                .disabled(!canContinue)
                .accessibilityIdentifier("setup-next")
        }
    }

    private var canContinue: Bool {
        switch step {
        case .measurements: metricSettings != nil && HeightAndUnitsFields.isValid(height)
        case .dietaryProfile: profileLoaded
        case .program: program != nil
        default: true
        }
    }

    private func loadStep() {
        do {
            switch step {
            case .measurements:
                let settings = try store.metricSettings()
                metricSettings = settings
                unit = settings.unit
                height = HeightAndUnitsFields.displayHeight(settings)
            case .dietaryProfile:
                profile = try store.dietaryProfile().text
                profileLoaded = true
            case .program:
                let stored = try store.programStartConfiguration()
                program = stored
                startDate = stored.program.startedAt
            default:
                break
            }
        } catch {
            self.error = "The setup information couldn’t be loaded."
        }
    }

    private func saveAndAdvance() {
        do {
            switch step {
            case .measurements:
                var settings = try store.metricSettings()
                settings.unit = unit
                settings.heightCm = HeightAndUnitsFields.metricHeight(height, unit: unit)
                try store.saveMetricSettings(settings)
            case .dietaryProfile:
                try store.saveDietaryProfile(text: profile)
            case .program:
                if program?.canEditStartDate == true {
                    do { try store.setInitialProgramStart(startDate, calendar: calendar) }
                    catch ProgramSetupError.programHasProgressed { loadStep() }
                }
            default:
                break
            }
            advance()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func advance() { index += 1 }

    #if os(iOS)
    private func requestHealthAccess() {
        requestingAccess = true
        Task {
            defer { requestingAccess = false }
            do {
                try await appleHealth.requestAccess(includeHeight: includeHeight)
                advance()
            } catch {
                self.error = "Apple Health access couldn’t be requested. You can continue without it."
            }
        }
    }
    #endif
}
