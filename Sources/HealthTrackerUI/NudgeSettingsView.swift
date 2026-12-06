#if os(iOS)
import HealthTrackerCore
import SwiftUI
import UIKit

public struct NudgeSettingsView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var nudges = NudgeCoordinator.shared
    @State private var authorizationError = false

    public init() {}

    public var body: some View {
        Form {
            switch nudges.authorization {
            case .notDetermined:
                Section {
                    Button("Allow Notifications") {
                        Task {
                            do { try await nudges.requestAuthorization() }
                            catch { authorizationError = true }
                        }
                    }
                    .accessibilityIdentifier("allow-nudges")
                }
            case .denied:
                Section {
                    Text("Notifications are turned off in iPhone Settings.")
                        .foregroundStyle(.secondary)
                    Button("Open iPhone Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            default: EmptyView()
            }
            Section("Quiet hours") {
                DatePicker("Start", selection: clock(
                    get: { nudges.preferences.quietHours.startsAt },
                    set: { time in
                        var hours = nudges.preferences.quietHours
                        hours.startsAt = time
                        nudges.setQuietHours(hours)
                    }
                ), displayedComponents: .hourAndMinute)
                DatePicker("End", selection: clock(
                    get: { nudges.preferences.quietHours.endsAt },
                    set: { time in
                        var hours = nudges.preferences.quietHours
                        hours.endsAt = time
                        nudges.setQuietHours(hours)
                    }
                ), displayedComponents: .hourAndMinute)
                Text("Reminders wait until quiet hours end. Set the same start and end time to turn quiet hours off.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Scheduled reminders") {
                ForEach(NudgeKind.allCases) { kind in
                    Toggle(kind.title, isOn: Binding(
                        get: { nudges.preferences.isEnabled(kind) && !nudges.history.isMuted(kind) },
                        set: { nudges.setEnabled($0, for: kind) }
                    ))
                    .accessibilityIdentifier("nudge-\(kind.rawValue)")
                    if nudges.history.isMuted(kind) {
                        Text("Muted after three ignored reminders.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if nudges.preferences.isEnabled(kind) {
                        DatePicker(dayLabel(kind), selection: clock(
                            get: { nudges.preferences.time(for: kind) },
                            set: { nudges.setTime($0, for: kind) }
                        ), displayedComponents: .hourAndMinute)
                        .accessibilityIdentifier("nudge-time-\(kind.rawValue)")
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Nudges")
        .task(id: scenePhase) {
            if scenePhase == .active { await nudges.refreshAuthorization() }
        }
        .alert("Notifications couldn’t be enabled", isPresented: $authorizationError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func dayLabel(_ kind: NudgeKind) -> String {
        switch kind {
        case .plantSpecies: "Thursday"
        case .waist, .weeklyReview: "Sunday"
        case .dailyCheckIn, .dinner: "Every day"
        }
    }

    private func clock(get: @escaping () -> NudgeClockTime, set: @escaping (NudgeClockTime) -> Void) -> Binding<Date> {
        Binding(
            get: { get().date(on: Date(), calendar: calendar) ?? Date() },
            set: { set(NudgeClockTime($0, calendar: calendar)) }
        )
    }
}
#endif
