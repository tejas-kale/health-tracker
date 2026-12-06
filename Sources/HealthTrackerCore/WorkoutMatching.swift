import Foundation

extension Movement {
    static func resolvingAppleHealthWorkouts(in movements: [Movement]) -> [Movement] {
        let manualWorkouts = movements.filter { $0.source == .manual && $0.kind == .workout }
        let importedWorkouts = movements.filter { $0.source == .healthkit && $0.kind == .workout }
        guard !manualWorkouts.isEmpty, !importedWorkouts.isEmpty else { return movements }

        var candidates: [WorkoutMatch] = []
        let chronological = manualWorkouts.sorted { $0.timestamp < $1.timestamp }
        var startIndex = chronological.startIndex
        for imported in importedWorkouts.reversed() {
            let start = imported.timestamp.addingTimeInterval(-30 * 60)
            let end = imported.timestamp.addingTimeInterval(30 * 60)
            while startIndex < chronological.endIndex, chronological[startIndex].timestamp < start {
                startIndex += 1
            }
            for manual in chronological[startIndex...].prefix(while: { $0.timestamp <= end }) {
                candidates.append(WorkoutMatch(imported: imported, manual: manual))
            }
        }
        candidates.sort()

        var consumedManual: Set<UUID> = []
        var manualByImported: [UUID: Movement] = [:]
        for pair in candidates where manualByImported[pair.imported.id] == nil {
            if consumedManual.insert(pair.manual.id).inserted {
                manualByImported[pair.imported.id] = pair.manual
            }
        }

        return movements.compactMap { movement in
            guard !consumedManual.contains(movement.id) else { return nil }
            guard let manual = manualByImported[movement.id] else { return movement }
            var merged = movement
            merged.note = manual.note ?? movement.note
            return merged
        }
    }

    private struct WorkoutMatch: Comparable {
        let imported: Movement
        let manual: Movement

        private var duration: TimeInterval {
            Swift.abs(imported.timestamp.timeIntervalSince(manual.timestamp))
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.imported.id == rhs.imported.id && lhs.manual.id == rhs.manual.id
        }

        static func < (lhs: Self, rhs: Self) -> Bool {
            if lhs.duration != rhs.duration { return lhs.duration < rhs.duration }
            if lhs.imported.id != rhs.imported.id {
                return lhs.imported.id.uuidString < rhs.imported.id.uuidString
            }
            return lhs.manual.id.uuidString < rhs.manual.id.uuidString
        }
    }
}
