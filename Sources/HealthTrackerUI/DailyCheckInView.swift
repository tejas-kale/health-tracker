import Foundation
import HealthTrackerCore
import SwiftUI

struct DailyCheckInView: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.dismiss) private var dismiss
    let store: HealthStore

    @State private var selectedDate: Date
    @State private var phase = 0
    @State private var states: [Habit: AdherenceState] = [:]
    @State private var cravings: Cravings?
    @State private var reflection = ""
    @State private var editFastingWindow = false
    @State private var fastingStart = Date()
    @State private var fastingEnd = Date()
    @State private var loadedDay: Date?
    @State private var error: String?

    init(store: HealthStore, date: Date = Date()) {
        self.store = store
        _selectedDate = State(initialValue: date)
    }

    private var selectedDay: Date { calendar.startOfDay(for: selectedDate) }

    var body: some View {
        Form {
            DatePicker("Date", selection: $selectedDate, displayedComponents: .date)
            let habits = Habit.active(in: phase)
            if !habits.isEmpty {
                Section("Habits") {
                    ForEach(habits, id: \.self) { habit in
                        Picker(habit.title, selection: state(for: habit)) {
                            Text("Automatic").tag(nil as AdherenceState?)
                            ForEach(AdherenceState.allCases, id: \.self) { state in
                                Text(state.title).tag(Optional(state))
                            }
                        }
                        .accessibilityIdentifier("check-in-habit-\(habit.rawValue)")
                    }
                }
            }
            if phase >= Habit.overnightFast.rawValue {
                Section("Fasting Window") {
                    Toggle("Adjust fasting times", isOn: $editFastingWindow)
                    if editFastingWindow {
                        DatePicker("Started", selection: $fastingStart, displayedComponents: [.date, .hourAndMinute])
                        DatePicker("Ended", selection: $fastingEnd, displayedComponents: .hourAndMinute)
                    }
                }
            }
            Section("Reflection") {
                Picker("Cravings", selection: $cravings) {
                    Text("Unspecified").tag(nil as Cravings?)
                    ForEach(Cravings.allCases, id: \.self) { cravings in
                        Text(cravings.title).tag(Optional(cravings))
                    }
                }
                TextField("Reflection (optional)", text: $reflection, axis: .vertical)
                    .lineLimit(2...5)
                    .accessibilityIdentifier("check-in-reflection")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Daily Check-In")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        .frame(minWidth: 455, minHeight: 390)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save Check-In", action: save)
                    .disabled(loadedDay != selectedDay)
                    .accessibilityIdentifier("save-daily-check-in")
            }
        }
        .task(id: selectedDay) { load() }
        .alert("Daily Check-In couldn’t be updated", isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func state(for habit: Habit) -> Binding<AdherenceState?> {
        Binding(get: { states[habit] }, set: { states[habit] = $0 })
    }

    private func load() {
        guard let day = calendar.dateInterval(of: .day, for: selectedDate) else { return }
        do {
            let entry = try store.dailyAdherence(in: day, calendar: calendar).first
            phase = entry?.phase ?? 0
            states = entry?.checkIn?.states ?? [:]
            cravings = entry?.checkIn?.cravings
            reflection = entry?.checkIn?.reflection ?? ""
            editFastingWindow = entry?.checkIn?.fastingStartedAt != nil
            let yesterday = calendar.date(byAdding: .day, value: -1, to: day.start) ?? day.start
            fastingStart = entry?.checkIn?.fastingStartedAt ?? entry?.fastingWindow?.startedAt
                ?? calendar.date(bySettingHour: 19, minute: 0, second: 0, of: yesterday) ?? yesterday
            fastingEnd = entry?.checkIn?.fastingEndedAt ?? entry?.fastingWindow?.endedAt
                ?? calendar.date(bySettingHour: 8, minute: 0, second: 0, of: day.start) ?? day.start
            loadedDay = day.start
        } catch {
            self.error = "The check-in couldn’t be loaded."
        }
    }

    private func save() {
        let note = reflection.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry = DailyCheckIn(
            day: selectedDay, states: states, cravings: cravings, reflection: note.isEmpty ? nil : note,
            fastingStartedAt: editFastingWindow ? fastingStart : nil,
            fastingEndedAt: editFastingWindow ? fastingEnd : nil, calendar: calendar
        )
        do {
            try store.saveDailyCheckIn(entry, calendar: calendar)
            dismiss()
        } catch let validation as DailyCheckInError {
            self.error = validation.errorDescription
        } catch {
            self.error = "The check-in couldn’t be saved."
        }
    }
}
