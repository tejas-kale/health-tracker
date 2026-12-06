import Foundation
import HealthTrackerCore
import SwiftUI

struct DailyProgressView: View {
    enum Destination: Identifiable {
        case checkIn(Date)
        case dinner(Date)

        var id: String {
            switch self {
            case .checkIn(let date): "check-in-\(date.timeIntervalSinceReferenceDate)"
            case .dinner(let date): "dinner-\(date.timeIntervalSinceReferenceDate)"
            }
        }
    }

    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var colorScheme
    let store: HealthStore
    let date: Date
    let phase: Int

    @State private var days: [DailyAdherence] = []
    @State private var destination: Destination?
    @State private var unavailable = false

    private var today: Date { calendar.startOfDay(for: date) }

    var body: some View {
        JournalCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .firstTextBaseline) {
                    Text("14-day consistency").font(.headline)
                    Spacer()
                    if let consistency = AdherenceSummary(days: days).consistency {
                        Text(consistency, format: .percent.precision(.fractionLength(0)))
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(JournalPalette.sage(colorScheme))
                            .accessibilityIdentifier("rolling-consistency")
                    }
                }
                if unavailable {
                    Text("Progress couldn’t be loaded.").foregroundStyle(.secondary)
                } else {
                    if !days.isEmpty { dotStrip }
                    if phase >= Habit.overnightFast.rawValue {
                        FastingWindowBar(window: days.last?.fastingWindow, date: date) {
                            if let yesterday = calendar.date(byAdding: .day, value: -1, to: today),
                               let dinner = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: yesterday) {
                                destination = .dinner(dinner)
                            }
                        }
                    }
                }
                Button {
                    destination = .checkIn(today)
                } label: {
                    Label("Daily Check-In", systemImage: "checkmark.circle")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("daily-check-in")
            }
        }
        .task(id: today) {
            guard let start = calendar.date(byAdding: .day, value: -13, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: today) else { return }
            do {
                for try await update in store.dailyAdherenceUpdates(in: DateInterval(start: start, end: end), calendar: calendar) {
                    days = update
                    unavailable = false
                }
            } catch is CancellationError {
            } catch {
                unavailable = true
            }
        }
        .sheet(item: $destination) { destination in
            NavigationStack {
                switch destination {
                case .checkIn(let day): DailyCheckInView(store: store, date: day)
                case .dinner(let dinner): ManualIntakeView(store: store, occurredAt: dinner)
                }
            }
        }
    }

    private var dotStrip: some View {
        HStack(spacing: 2) {
            ForEach(days.suffix(7)) { day in
                Button {
                    destination = .checkIn(day.day)
                } label: {
                    VStack(spacing: 5) {
                        Circle()
                            .fill(dotColor(day.state))
                            .overlay { Circle().strokeBorder(.secondary.opacity(0.35), lineWidth: 1) }
                            .frame(width: 8, height: 8)
                        Text(day.day, format: .dateTime.weekday(.narrow))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(day.day, format: .dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityValue(day.state.title)
            }
        }
    }

    private func dotColor(_ state: AdherenceState) -> Color {
        switch state {
        case .onTarget: JournalPalette.sage(colorScheme)
        case .slip: .orange.opacity(colorScheme == .dark ? 0.60 : 0.46)
        case .unlogged: .clear
        }
    }
}

private struct FastingWindowBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let window: FastingWindow?
    let date: Date
    let backfillDinner: () -> Void

    private var accent: Color { JournalPalette.sage(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let window {
                    Text(window.isLive ? "Fasting · \(displayDuration(window))" : "Fasting Window · \(displayDuration(window))")
                        .accessibilityIdentifier("fasting-duration")
                } else {
                    Text("Fasting Window")
                }
                Spacer()
                Text("12–14h target")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            GeometryReader { track in
                let hour = track.size.width / FastingWindow.displayLimitHours
                ZStack(alignment: .leading) {
                    Capsule().fill(.secondary.opacity(0.14))
                    UnevenRoundedRectangle()
                        .fill(accent.opacity(0.28))
                        .frame(width: hour * (FastingWindow.stretchHours - FastingWindow.minimumHours))
                        .offset(x: hour * FastingWindow.minimumHours)
                    if let window {
                        Capsule().fill(accent)
                            .frame(width: hour * window.duration(asOf: date) / 3_600, height: 3)
                    }
                }
            }
            .frame(height: 7)
            .accessibilityHidden(true)
            if window == nil || window?.isManual == false && window?.isCapped(asOf: date) == true {
                Button("Missing dinner?", action: backfillDinner)
                    .font(.caption)
                    .accessibilityIdentifier("fasting-backfill")
            }
        }
    }

    private func displayDuration(_ window: FastingWindow) -> String {
        let minutes = Int(window.duration(asOf: date) / 60)
        let hours = minutes / 60
        let remainder = minutes % 60
        return remainder == 0 ? "\(hours)h" : "\(hours)h \(remainder)m"
    }
}
