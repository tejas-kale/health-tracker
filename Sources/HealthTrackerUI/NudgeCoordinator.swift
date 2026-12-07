#if os(iOS)
import Foundation
import HealthTrackerCore
import Observation
import OSLog
import SwiftUI
import UserNotifications

@MainActor
@Observable
public final class NudgeCoordinator: NSObject, UNUserNotificationCenterDelegate {
    public static let shared = NudgeCoordinator()

    private static let preferenceKey = "healthTracker.nudges.preferences"
    private static let historyKey = "healthTracker.nudges.history"
    private static let snoozesKey = "healthTracker.nudges.snoozes"
    private static let categoryID = "HEALTH_TRACKER_NUDGE"
    private static let snoozeID = "HEALTH_TRACKER_SNOOZE"
    private static let logID = "HEALTH_TRACKER_LOG"
    private static let logger = Logger(subsystem: "com.tejaskale.healthtracker", category: "Nudges")

    private(set) var preferences: NudgePreferences
    private(set) var history: NudgeHistory
    private(set) var authorization = UNAuthorizationStatus.notDetermined
    var route: NudgeOccurrence?

    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private var store: HealthStore?
    @ObservationIgnored private var snoozes: [String: NudgeOccurrence]
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var needsRefresh = false

    private struct Delivered: Sendable {
        let occurrence: NudgeOccurrence
        let actualDelivery: Date
    }

    private override init() {
        preferences = Self.load(NudgePreferences.self, for: Self.preferenceKey) ?? NudgePreferences()
        history = Self.load(NudgeHistory.self, for: Self.historyKey) ?? NudgeHistory()
        snoozes = Self.load([String: NudgeOccurrence].self, for: Self.snoozesKey) ?? [:]
        super.init()
    }

    public func install() {
        center.delegate = self
        let snooze = UNNotificationAction(identifier: Self.snoozeID, title: "Snooze 1h")
        let log = UNNotificationAction(identifier: Self.logID, title: "Log now", options: .foreground)
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryID, actions: [log, snooze], intentIdentifiers: [], options: .customDismissAction),
        ])
    }

    func configure(store: HealthStore) {
        self.store = store
        refresh()
    }

    func observeJournal(_ store: HealthStore) async {
        configure(store: store)
        do {
            for try await _ in store.nudgeJournalUpdates() { refresh() }
        } catch is CancellationError {
        } catch {
            Self.logger.error("Couldn’t observe journal changes for reminders.")
        }
    }

    func refresh() {
        needsRefresh = true
        guard refreshTask == nil else { return }
        refreshTask = Task { [weak self] in await self?.reconcileUntilSettled() }
    }

    func refreshAuthorization() async {
        authorization = await center.notificationSettings().authorizationStatus
    }

    func requestAuthorization() async throws {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
        await refreshAuthorization()
        refresh()
    }

    func setEnabled(_ enabled: Bool, for kind: NudgeKind) {
        preferences.setEnabled(enabled, for: kind)
        if enabled { history.reenable(kind) }
        Self.save(history, for: Self.historyKey)
        savePreferences()
    }

    func setTime(_ time: NudgeClockTime, for kind: NudgeKind) {
        preferences.setTime(time, for: kind)
        savePreferences()
    }

    func setQuietHours(_ hours: NudgeQuietHours) {
        preferences.quietHours = hours
        savePreferences()
    }

    private var canNotify: Bool {
        switch authorization {
        case .authorized, .provisional, .ephemeral: true
        default: false
        }
    }

    private func savePreferences() {
        Self.save(preferences, for: Self.preferenceKey)
        refresh()
    }

    private func reconcileUntilSettled() async {
        while needsRefresh {
            needsRefresh = false
            await reconcile()
        }
        refreshTask = nil
    }

    private func reconcile() async {
        await refreshAuthorization()
        let requests = await center.pendingNotificationRequests().filter { $0.identifier.hasPrefix(NudgeOccurrence.identifierPrefix) }
        guard canNotify, let store else {
            if !canNotify { center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier)) }
            return
        }

        let delivered = await center.deliveredNotifications().compactMap { notification -> Delivered? in
            guard let occurrence = Self.occurrence(from: notification.request) else { return nil }
            return Delivered(occurrence: occurrence, actualDelivery: notification.date)
        }
        let now = Date()
        let calendar = Calendar.current
        let recent = delivered.filter { $0.actualDelivery >= now.addingTimeInterval(-45 * 24 * 3_600) }
        let days = Set(recent.map(\.occurrence.day) + snoozes.values.map(\.day))
        let snapshots = await Task.detached(priority: .utility) {
            Dictionary(uniqueKeysWithValues: days.compactMap { day in
                (try? store.nudgeDayState(on: day, calendar: calendar)).map { (day, $0) }
            })
        }.value
        var removeDelivered: [String] = []
        for item in recent {
            let reminder = item.occurrence
            if !preferences.isEnabled(reminder.kind) || snapshots[reminder.day]?.isComplete(reminder.kind) == true {
                history.recordAction(id: reminder.id, kind: reminder.kind, deliveredAt: item.actualDelivery)
                removeDelivered.append(reminder.id)
            } else {
                history.recordDelivery(id: reminder.id, kind: reminder.kind, at: item.actualDelivery)
            }
        }
        history.settleUnactedDeliveries(asOf: now)
        Self.save(history, for: Self.historyKey)

        var activePreferences = preferences
        for kind in NudgeKind.allCases where history.isMuted(kind) { activePreferences.setEnabled(false, for: kind) }
        let mutedOrOff = recent.filter { !activePreferences.isEnabled($0.occurrence.kind) }.map(\.occurrence.id)
        center.removeDeliveredNotifications(withIdentifiers: removeDelivered + mutedOrOff)
        snoozes = snoozes.compactMapValues { reminder in
            guard activePreferences.isEnabled(reminder.kind), snapshots[reminder.day]?.permits(reminder.kind) != false,
                  let adjusted = activePreferences.quietHours.nextAllowedTime(reminder.delivery, calendar: calendar),
                  adjusted > now else { return nil }
            return NudgeOccurrence(
                id: reminder.id, kind: reminder.kind, day: reminder.day,
                delivery: adjusted, scheduledTime: reminder.scheduledTime
            )
        }
        Self.save(snoozes, for: Self.snoozesKey)

        let configuration = activePreferences
        do {
            let regular = try await Task.detached(priority: .utility) {
                try NudgeScheduler.occurrences(after: now, preferences: configuration, calendar: calendar) { day in
                    try store.nudgeDayState(on: day, calendar: calendar)
                }
            }.value
            guard !needsRefresh else { return }
            try await updatePending(regular + snoozes.values, existing: requests, calendar: calendar)
        } catch {
            Self.logger.error("Couldn’t update the local reminder schedule.")
        }
    }

    private func updatePending(
        _ reminders: [NudgeOccurrence], existing requests: [UNNotificationRequest], calendar: Calendar
    ) async throws {
        var remaining = Dictionary(uniqueKeysWithValues: NudgeKind.allCases.map { ($0, history.remainingWithoutActivity($0)) })
        var usedTimes: [NudgeKind: Set<Int64>] = [:]
        // iOS may deliver reminders while the app is suspended. Queue only as many as
        // the user can still receive before reaching the three-ignore threshold.
        let distinct = reminders.sorted { ($0.delivery, $0.id) < ($1.delivery, $1.id) }.filter { reminder in
            let minute = Int64(reminder.delivery.timeIntervalSince1970 / 60)
            guard remaining[reminder.kind, default: 0] > 0,
                  usedTimes[reminder.kind, default: []].insert(minute).inserted else { return false }
            remaining[reminder.kind, default: 0] -= 1
            return true
        }
        let wanted = Dictionary(uniqueKeysWithValues: distinct.map { ($0.id, $0) })
        let existing = Dictionary(uniqueKeysWithValues: requests.compactMap { request in
            Self.occurrence(from: request).map { (request.identifier, $0) }
        })
        center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter { wanted[$0] == nil })
        for reminder in distinct where existing[reminder.id] != reminder {
            let content = UNMutableNotificationContent()
            content.title = reminder.kind.title
            content.body = Self.message(for: reminder.kind)
            content.categoryIdentifier = Self.categoryID
            content.threadIdentifier = NudgeOccurrence.identifierPrefix + reminder.kind.rawValue
            content.sound = .default
            content.userInfo = [
                "nudgeKind": reminder.kind.rawValue,
                "nudgeDay": reminder.day.timeIntervalSince1970,
                "nudgeTime": reminder.delivery.timeIntervalSince1970,
            ]
            if let scheduledTime = reminder.scheduledTime {
                content.userInfo["nudgeScheduledTime"] = scheduledTime.timeIntervalSince1970
            }
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.delivery)
            components.timeZone = calendar.timeZone
            components.calendar = calendar
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard let occurrence = Self.occurrence(from: notification.request) else { return [] }
        return await present(Delivered(occurrence: occurrence, actualDelivery: notification.date))
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let occurrence = Self.occurrence(from: response.notification.request) else { return }
        await handle(Delivered(occurrence: occurrence, actualDelivery: response.notification.date), action: response.actionIdentifier)
    }

    private func present(_ item: Delivered) -> UNNotificationPresentationOptions {
        let reminder = item.occurrence
        guard preferences.isEnabled(reminder.kind), !history.isMuted(reminder.kind),
              state(for: reminder)?.permits(reminder.kind) != false else { return [] }
        history.recordDelivery(id: reminder.id, kind: reminder.kind, at: item.actualDelivery)
        Self.save(history, for: Self.historyKey)
        refresh()
        return [.banner, .list, .sound]
    }

    private func handle(_ item: Delivered, action: String) async {
        let reminder = item.occurrence
        let currentState = state(for: reminder)
        snoozes.removeValue(forKey: reminder.id)
        switch action {
        case UNNotificationDismissActionIdentifier:
            if currentState?.isComplete(reminder.kind) == true {
                history.recordAction(id: reminder.id, kind: reminder.kind, deliveredAt: item.actualDelivery)
            } else {
                history.recordDismissal(id: reminder.id, kind: reminder.kind, deliveredAt: item.actualDelivery)
            }
        case Self.snoozeID:
            history.recordAction(id: reminder.id, kind: reminder.kind, deliveredAt: item.actualDelivery)
            if currentState?.permits(reminder.kind) != false,
               let next = reminder.snoozed(from: Date(), quietHours: preferences.quietHours, calendar: .current) {
                snoozes = snoozes.filter { $0.value.kind != reminder.kind || $0.value.day != reminder.day }
                snoozes[next.id] = next
            }
        case Self.logID, UNNotificationDefaultActionIdentifier:
            history.recordAction(id: reminder.id, kind: reminder.kind, deliveredAt: item.actualDelivery)
            route = reminder
        default: return
        }
        Self.save(history, for: Self.historyKey)
        Self.save(snoozes, for: Self.snoozesKey)
        center.removeDeliveredNotifications(withIdentifiers: [reminder.id])
        refresh()
        let pendingUpdate = refreshTask
        await pendingUpdate?.value
    }

    private func state(for reminder: NudgeOccurrence) -> NudgeDayState? {
        try? store?.nudgeDayState(on: reminder.day)
    }

    private nonisolated static func occurrence(from request: UNNotificationRequest) -> NudgeOccurrence? {
        let info = request.content.userInfo
        guard request.identifier.hasPrefix(NudgeOccurrence.identifierPrefix),
              let raw = info["nudgeKind"] as? String, let kind = NudgeKind(rawValue: raw),
              let day = info["nudgeDay"] as? Double, let delivery = info["nudgeTime"] as? Double else { return nil }
        let scheduledTime = (info["nudgeScheduledTime"] as? Double).map(Date.init(timeIntervalSince1970:))
        return NudgeOccurrence(
            id: request.identifier, kind: kind, day: Date(timeIntervalSince1970: day),
            delivery: Date(timeIntervalSince1970: delivery), scheduledTime: scheduledTime
        )
    }

    private static func message(for kind: NudgeKind) -> String {
        switch kind {
        case .dailyCheckIn: "Take a moment to note how today went."
        case .dinner: "If dinner is done, you can log it now."
        case .plantSpecies: "There’s time to add a few more plants this week."
        case .waist: "Log your waist measurement when you have a moment."
        case .weeklyReview: "Make a little time to look back on the week."
        }
    }

    private static func load<Value: Decodable>(_ type: Value.Type, for key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private static func save<Value: Encodable>(_ value: Value, for key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct NudgeActionSheet: View {
    let store: HealthStore
    let reminder: NudgeOccurrence
    let dinnerTime: NudgeClockTime

    var body: some View {
        NavigationStack {
            switch reminder.kind {
            case .dailyCheckIn:
                DailyCheckInView(store: store, date: reminder.day)
            case .dinner:
                ManualIntakeView(
                    store: store,
                    occurredAt: reminder.defaultLogTime(asOf: Date(), fallbackTime: dinnerTime)
                )
            case .waist:
                let unit = (try? store.metricSettings().unit) ?? .metric
                BodyMeasurementForm(store: store, kind: .waist, unit: unit)
            case .plantSpecies, .weeklyReview:
                EmptyView()
            }
        }
    }
}
#endif
