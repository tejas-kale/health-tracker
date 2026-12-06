import Foundation

/// Records only reminders the system explicitly reported as delivered or dismissed.
public struct NudgeHistory: Codable, Sendable {
    private enum Outcome: String, Codable, Sendable { case awaitingAction, acted, ignored }

    private struct Delivery: Codable, Sendable {
        let kind: NudgeKind
        let deliveredAt: Date
        var outcome: Outcome
    }

    private var deliveries: [String: Delivery] = [:]
    private var consecutiveIgnores: [NudgeKind: Int] = [:]
    private var muted: Set<NudgeKind> = []

    public init() {}

    public func isMuted(_ kind: NudgeKind) -> Bool { muted.contains(kind) }

    public func ignoreCount(_ kind: NudgeKind) -> Int { consecutiveIgnores[kind, default: 0] }

    public func remainingWithoutActivity(_ kind: NudgeKind) -> Int {
        let awaiting = deliveries.values.filter { $0.kind == kind && $0.outcome == .awaitingAction }.count
        return max(0, 3 - ignoreCount(kind) - awaiting)
    }

    public mutating func recordDelivery(id: String, kind: NudgeKind, at date: Date) {
        guard deliveries[id] == nil else { return }
        deliveries[id] = Delivery(kind: kind, deliveredAt: date, outcome: .awaitingAction)
    }

    public mutating func recordDismissal(id: String, kind: NudgeKind, deliveredAt: Date) {
        recordDelivery(id: id, kind: kind, at: deliveredAt)
        ignore(id)
    }

    public mutating func recordAction(id: String, kind: NudgeKind, deliveredAt: Date) {
        recordDelivery(id: id, kind: kind, at: deliveredAt)
        guard deliveries[id]?.outcome != .acted else { return }
        // Earlier unacted reminders can't restart the streak after a newer action.
        for (previousID, previous) in deliveries where previous.kind == kind && previous.deliveredAt <= deliveredAt {
            if previous.outcome == .awaitingAction { deliveries[previousID]?.outcome = .acted }
        }
        deliveries[id]?.outcome = .acted
        if !isMuted(kind) { consecutiveIgnores[kind] = 0 }
    }

    public mutating func settleUnactedDeliveries(asOf date: Date) {
        let deadline = date.addingTimeInterval(-24 * 3_600)
        let confirmed = deliveries.filter { $0.value.outcome == .awaitingAction && $0.value.deliveredAt <= deadline }
        for (id, _) in confirmed.sorted(by: { $0.value.deliveredAt < $1.value.deliveredAt }) {
            ignore(id)
        }
        let retention = date.addingTimeInterval(-45 * 24 * 3_600)
        deliveries = deliveries.filter { $0.value.deliveredAt >= retention }
    }

    public mutating func reenable(_ kind: NudgeKind) {
        muted.remove(kind)
        consecutiveIgnores[kind] = 0
        for (id, delivery) in deliveries where delivery.kind == kind && delivery.outcome == .awaitingAction {
            deliveries[id]?.outcome = .acted
        }
    }

    private mutating func ignore(_ id: String) {
        guard let delivery = deliveries[id], delivery.outcome == .awaitingAction else { return }
        deliveries[id]?.outcome = .ignored
        let count = min(3, consecutiveIgnores[delivery.kind, default: 0] + 1)
        consecutiveIgnores[delivery.kind] = count
        if count == 3 { muted.insert(delivery.kind) }
    }
}
