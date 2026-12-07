import HealthTrackerCore
import SwiftUI

struct BodyMeasurementForm: View {
    let store: HealthStore
    let kind: BodyMeasurementKind
    let unit: MeasurementUnit

    @State private var valueText = ""
    private var value: Double? { decimal(valueText) }
    @State private var timestamp: Date = .now

    var body: some View {
        MetricEntrySheet(title: "Log \(kind.title)", canSave: value.map { $0.isFinite && $0 > 0 } ?? false) {
            TextField("\(kind.title) (\(unit.symbol(for: kind)))", text: $valueText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            DatePicker("Date and time", selection: $timestamp, in: ...Date.now)
        } save: {
            guard let value else { return }
            try store.saveBodyMeasurement(
                BodyMeasurement(timestamp: timestamp, kind: kind, value: unit.metricValue(value, for: kind))
            )
        }
    }
}

struct MovementForm: View {
    let store: HealthStore

    @State private var activity = Activity.walking
    @State private var customTitle = ""
    @State private var timestamp: Date = .now
    @State private var durationText = ""
    private var durationMinutes: Double? { decimal(durationText) }
    @State private var note = ""

    var body: some View {
        MetricEntrySheet(title: "Log Movement", canSave: canSave) {
            Picker("Activity", selection: $activity) {
                ForEach(Activity.allCases) { activity in
                    Text(activity.rawValue).tag(activity)
                }
            }
            if activity == .custom {
                TextField("Activity name", text: $customTitle)
            }
            DatePicker("Date and time", selection: $timestamp, in: ...Date.now)
            TextField("Duration in minutes (optional)", text: $durationText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            TextField("Note (optional)", text: $note, axis: .vertical)
        } save: {
            let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
            try store.saveMovement(Movement(
                timestamp: timestamp,
                activity: activity == .custom ? cleanCustomTitle : activity.rawValue,
                durationSeconds: durationMinutes.map { $0 * 60 },
                note: text.isEmpty ? nil : text
            ))
        }
    }

    private var cleanCustomTitle: String {
        customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        (activity != .custom || !cleanCustomTitle.isEmpty)
            && (durationText.isEmpty || durationMinutes.map { $0 > 0 } == true)
    }

    private enum Activity: String, CaseIterable, Identifiable {
        case walking = "Walking"
        case resistanceTraining = "Resistance training"
        case cycling = "Cycling"
        case custom = "Custom"

        var id: Self { self }
    }
}

struct MetricSettingsForm: View {
    let store: HealthStore
    @State private var settings: MetricSettings
    @State private var heightText: String

    init(store: HealthStore, settings: MetricSettings) {
        self.store = store
        _settings = State(initialValue: settings)
        _heightText = State(initialValue: HeightAndUnitsFields.displayHeight(settings))
    }

    var body: some View {
        MetricEntrySheet(title: "Measurement and Movement Settings", canSave: canSave) {
            Section("Body Measurements") {
                HeightAndUnitsFields(unit: $settings.unit, heightText: $heightText)
            }
            Section("Movement targets") {
                Stepper(value: $settings.dailyStepTarget, in: 100...100_000, step: 100) {
                    LabeledContent("Daily steps", value: settings.dailyStepTarget.formatted())
                }
                Stepper(value: $settings.weeklyWorkoutTarget, in: 1...99) {
                    LabeledContent("Weekly workouts", value: settings.weeklyWorkoutTarget.formatted())
                }
            }
        } save: {
            settings.heightCm = HeightAndUnitsFields.metricHeight(heightText, unit: settings.unit)
            try store.saveMetricSettings(settings)
        }
    }

    private var canSave: Bool {
        HeightAndUnitsFields.isValid(heightText)
    }
}

struct HeightAndUnitsFields: View {
    @Binding var unit: MeasurementUnit
    @Binding var heightText: String

    var body: some View {
        Picker("Units", selection: $unit) {
            ForEach(MeasurementUnit.allCases) { unit in
                Text(unit.title).tag(unit)
            }
        }
        .accessibilityIdentifier("measurement-units")
        .onChange(of: unit) { oldUnit, newUnit in
            guard let metric = Self.metricHeight(heightText, unit: oldUnit) else { return }
            heightText = Self.format(metric, unit: newUnit)
        }
        TextField("Height (\(unit.symbol(for: .waist)))", text: $heightText)
            .accessibilityIdentifier("measurement-height")
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
    }

    static func displayHeight(_ settings: MetricSettings) -> String {
        settings.heightCm.map { format($0, unit: settings.unit) } ?? ""
    }

    static func metricHeight(_ text: String, unit: MeasurementUnit) -> Double? {
        decimal(text).map { unit.metricValue($0, for: .waist) }
    }

    static func isValid(_ text: String) -> Bool {
        text.isEmpty || decimal(text).map { $0.isFinite && $0 > 0 } == true
    }

    private static func format(_ metric: Double, unit: MeasurementUnit) -> String {
        unit.displayValue(metric, for: .waist).formatted(.number.precision(.fractionLength(0...2)))
    }
}

private struct MetricEntrySheet<Content: View>: View {
    let title: String
    let canSave: Bool
    @ViewBuilder let content: () -> Content
    let save: () throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                content()
                if let failure {
                    Text(failure)
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try save()
                            dismiss()
                        } catch {
                            failure = "Couldn’t save. \(error.localizedDescription)"
                        }
                    }
                    .disabled(!canSave)
                }
            }
            #if os(macOS)
            .frame(minWidth: 440, minHeight: 330)
            #endif
        }
    }
}

private func decimal(_ text: String) -> Double? {
    guard let value = try? FloatingPointFormatStyle<Double>.number.parseStrategy.parse(text),
          value.isFinite else { return nil }
    return value
}
