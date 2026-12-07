import RhythmCore
import SwiftUI

/// The habit rows for an Intake, split into signals the active Phase scores and
/// signals that are recorded now but only scored in a later Phase.
struct IntakeSignalsSections<Footer: View>: View {
    let store: HealthStore
    @Binding var draft: Intake
    let phase: Int
    var compact = false
    @ViewBuilder var footer: Footer

    var body: some View {
        let active = signals.filter { $0.phase <= phase }
        let later = signals.filter { $0.phase > phase }

        if compact, active.isEmpty {
            Section {
                laterHabits(later, title: "Habits", subtitle: "Saved now, scored in later phases")
                    .listRowBackground(Color.clear)
            } footer: {
                footer
            }
        } else {
            Section {
                if active.isEmpty {
                    Text("No habits are scored yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(active) { row($0) }
                if compact, !later.isEmpty {
                    laterHabits(later, title: "Later phases", subtitle: "Recorded now, not scored yet")
                }
            } header: {
                Text("Habits")
            } footer: {
                footer
            }

            if !compact, !later.isEmpty {
                Section {
                    laterHabits(later, title: "Later phases", subtitle: "Recorded now, not scored yet")
                }
            }
        }
    }

    private func laterHabits(_ later: [Signal], title: LocalizedStringKey, subtitle: LocalizedStringKey) -> some View {
        DisclosureGroup {
            ForEach(later) { row($0) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private enum Signal: Int, Identifiable {
        case liquidSugar, breaksFast, wholeFood, fermented, plants

        var id: Int { rawValue }

        var phase: Int {
            switch self {
            case .liquidSugar: 1
            case .breaksFast: 2
            case .wholeFood: 3
            case .fermented, .plants: 4
            }
        }
    }

    private var signals: [Signal] {
        var result: [Signal] = [.liquidSugar]
        if draft.kind == .beverage, !draft.liquidSugar { result.append(.breaksFast) }
        if draft.kind != .beverage { result.append(.wholeFood) }
        result += [.fermented, .plants]
        return result
    }

    @ViewBuilder private func row(_ signal: Signal) -> some View {
        switch signal {
        case .liquidSugar:
            Toggle("Liquid Sugar or sweetener", isOn: $draft.liquidSugar)
        case .breaksFast:
            Toggle(isOn: $draft.breaksFast) {
                Text("Breaks a fast")
                Text("Water, black coffee and plain tea leave the fast running.")
            }
        case .wholeFood:
            Picker("Whole Food", selection: $draft.wholeFood) {
                Text("Not sure").tag(nil as Bool?)
                Text("Whole Food").tag(Optional(true))
                Text("Refined or ultra-processed").tag(Optional(false))
            }
        case .fermented:
            FermentedServingToggle(isOn: $draft.fermentedServing)
        case .plants:
            PlantSpeciesEditor(store: store, plantSpecies: $draft.plantSpecies)
        }
    }
}

extension IntakeSignalsSections where Footer == EmptyView {
    init(store: HealthStore, draft: Binding<Intake>, phase: Int) {
        self.init(store: store, draft: draft, phase: phase) { EmptyView() }
    }
}
