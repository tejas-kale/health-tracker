import Charts
import HealthTrackerCore
import SwiftUI

struct HealthMetricsView: View {
    let store: HealthStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var snapshot: HealthMetricsSnapshot?
    @State private var sheet: Sheet?
    @State private var loadFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let snapshot {
                let settings = snapshot.settings
                weightCard(snapshot)
                waistCard(snapshot)
                movementCard(snapshot)

                Button {
                    sheet = .settings(settings)
                } label: {
                    Label("Measurement and Movement Settings", systemImage: "gearshape")
                }
                .buttonStyle(.borderless)
            } else if loadFailed {
                Text("Body Measurements and Movement are unavailable.")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task {
            do {
                for try await update in store.healthMetricsUpdates() {
                    snapshot = update
                }
            } catch is CancellationError {
            } catch {
                loadFailed = true
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case let .measurement(kind, unit):
                BodyMeasurementForm(store: store, kind: kind, unit: unit)
            case .movement:
                MovementForm(store: store)
            case .settings(let settings):
                MetricSettingsForm(store: store, settings: settings)
            }
        }
    }

    private func weightCard(_ data: HealthMetricsSnapshot) -> some View {
        let unit = data.settings.unit
        return JournalCard {
            heading("Weight Trend", action: "Log Weight") { sheet = .measurement(.weight, unit) }
            if let latest = data.weightTrend.last {
                Text(measurementText(latest.kilograms, kind: .weight, unit: unit))
                    .font(.title2.weight(.semibold))
                Text("7-day rolling average")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                weightChart(data)
            } else {
                Text("Log Weight to see your 7-day rolling trend.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func weightChart(_ data: HealthMetricsSnapshot) -> some View {
        let unit = data.settings.unit
        let accent = JournalPalette.sage(colorScheme)
        let rawReadings = data.measurements.filter { $0.kind == .weight }
        return Chart {
            ForEach(rawReadings) { measurement in
                PointMark(
                    x: .value("Date", measurement.timestamp, unit: .day),
                    y: .value("Weight", unit.displayValue(measurement.value, for: .weight))
                )
                .foregroundStyle(.secondary.opacity(0.35))
                .symbolSize(14)
            }
            ForEach(data.weightTrend) { point in
                LineMark(
                    x: .value("Date", point.timestamp, unit: .day),
                    y: .value("7-day average", unit.displayValue(point.kilograms, for: .weight))
                )
                .symbol(.circle)
                .symbolSize(22)
                .foregroundStyle(accent)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated).day())
            }
        }
        .frame(height: 170)
        .accessibilityLabel("Weight readings and 7-day average in \(unit.symbol(for: .weight))")
    }

    private func waistCard(_ data: HealthMetricsSnapshot) -> some View {
        let settings = data.settings
        return JournalCard {
            heading("Waist Circumference", action: "Log Waist") {
                sheet = .measurement(.waist, settings.unit)
            }
            if let latest = data.measurements.first(where: { $0.kind == .waist }) {
                Text(measurementText(latest.value, kind: .waist, unit: settings.unit))
                    .font(.title2.weight(.semibold))
                Text(latest.timestamp, format: .dateTime.month().day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let ratio = settings.waistToHeightRatio(waistCm: latest.value) {
                    waistRatio(ratio)
                } else {
                    Button("Add height to see your Waist-to-Height Ratio") {
                        sheet = .settings(settings)
                    }
                    .buttonStyle(.borderless)
                }
            } else {
                Text("A weekly measurement can help you follow change over time.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func waistRatio(_ ratio: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            let reference = MetricSettings.waistToHeightReference
            Text("Waist-to-Height Ratio · \(ratio.formatted(.number.precision(.fractionLength(2))))")
                .font(.subheadline)
            Chart {
                BarMark(
                    x: .value("Waist-to-Height Ratio", ratio),
                    y: .value("Measurement", "Ratio"),
                    height: 6
                )
                .foregroundStyle(JournalPalette.sage(colorScheme))
                .cornerRadius(3)

                RuleMark(x: .value("Reference", reference))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 2]))
            }
            .chartXScale(domain: 0...max(0.75, ratio * 1.1))
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 14)
            .accessibilityHidden(true)
            Text("0.50 reference")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 6)
    }

    private func movementCard(_ data: HealthMetricsSnapshot) -> some View {
        TimelineView(.everyMinute) { context in
            let summary = data.movementSummary(on: context.date)
            JournalCard {
                heading("Movement", action: "Log Movement") { sheet = .movement }
                targetProgress(
                    "Steps today",
                    identifier: "daily-step-target",
                    current: summary.todaySteps,
                    target: data.settings.dailyStepTarget
                )
                targetProgress(
                    "Workouts this week",
                    identifier: "weekly-workout-target",
                    current: summary.weeklyWorkoutCount,
                    target: data.settings.weeklyWorkoutTarget
                )
                ForEach(Array(data.movements.lazy.filter { $0.kind == .workout }.prefix(3))) { activity in
                    Divider()
                    activityRow(activity)
                }
            }
        }
    }

    private func activityRow(_ movement: Movement) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(movement.activity)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(movement.timestamp, format: .dateTime.month(.abbreviated).day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let seconds = movement.durationSeconds {
                Text("\((seconds / 60).formatted(.number.precision(.fractionLength(0)))) min")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let note = movement.note, !note.isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func targetProgress(_ title: String, identifier: String, current: Int?, target: Int) -> some View {
        let value = current.map { "\($0.formatted()) / \(target.formatted())" } ?? "Target \(target.formatted())"
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: value)
                .font(.subheadline)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(title)
                .accessibilityValue(value)
                .accessibilityIdentifier(identifier)
            if let current {
                ProgressView(value: Double(min(current, target)), total: Double(target))
                    .tint(JournalPalette.sage(colorScheme))
                    .accessibilityHidden(true)
            } else {
                Text("No step total today.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func heading(_ title: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action, systemImage: "plus", action: perform)
                .font(.subheadline)
                .buttonStyle(.borderless)
        }
    }

    private func measurementText(_ metricValue: Double, kind: BodyMeasurementKind, unit: MeasurementUnit) -> String {
        let number = unit.displayValue(metricValue, for: kind).formatted(.number.precision(.fractionLength(1)))
        return "\(number) \(unit.symbol(for: kind))"
    }

    private enum Sheet: Identifiable {
        case measurement(BodyMeasurementKind, MeasurementUnit)
        case movement
        case settings(MetricSettings)

        var id: String {
            switch self {
            case .measurement(let kind, _): kind.rawValue
            case .movement: "movement"
            case .settings: "settings"
            }
        }
    }
}
