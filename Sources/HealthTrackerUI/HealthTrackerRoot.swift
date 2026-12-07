import Foundation
import HealthTrackerCore
import SwiftUI

public struct HealthTrackerRoot: View {
    private static let liveStore = Result { try openStore() }
    private let store: Result<HealthStore, any Error>

    public init() {
        store = Self.liveStore
    }

    public init(store: HealthStore) {
        self.store = .success(store)
    }

    public var body: some View {
        switch store {
        case .success(let store):
            JournalNavigation(store: store)
        case .failure:
            ContentUnavailableView(
                "Journal unavailable",
                systemImage: "book.closed",
                description: Text("Health Tracker couldn’t open its local data. Reopen the app to try again.")
            )
        }
    }

    #if os(iOS)
    public static func setUpNudges() {
        let nudges = NudgeCoordinator.shared
        nudges.install()
        if case .success(let store) = liveStore { nudges.configure(store: store) }
    }

    public static func setUpAppleHealthBackgroundDelivery() {
        if case .success(let store) = liveStore {
            AppleHealthAccess.shared.configure(store: store)
        }
    }
    #endif

    private static func openStore() throws -> HealthStore {
        let environment = ProcessInfo.processInfo.environment
        var home = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appending(path: "Health Tracker", directoryHint: .isDirectory)

        #if DEBUG
        if let testStore = environment["HEALTH_TRACKER_TEST_STORE"],
           let id = UUID(uuidString: testStore) {
            home = home.appending(path: "UITests/\(id.uuidString)", directoryHint: .isDirectory)
        }
        #endif

        #if targetEnvironment(simulator)
        let container: String? = nil
        #else
        let container = environment["HEALTH_TRACKER_LOCAL_ONLY"] == "1"
            ? nil
            : Bundle.main.object(forInfoDictionaryKey: "HealthTrackerCloudKitContainer") as? String
        #endif

        return try HealthStore(
            databaseURL: home.appending(path: "health-tracker.sqlite"),
            cloudKitContainer: container
        )
    }
}

private struct JournalNavigation: View {
    let store: HealthStore

    @State private var program: Program?
    @State private var programUnavailable = false
    @State private var isLogging = false
    @State private var syncFailed = false
    @State private var tab: JournalDestination = .today
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    @State private var nudges = NudgeCoordinator.shared
    @State private var openNudge: NudgeOccurrence?
    @State private var plantNudgeID: String?
    #endif
    #if os(macOS)
    @State private var selection: JournalDestination? = .today
    #endif

    var body: some View {
        navigation
            .sheet(isPresented: $isLogging) {
                IntakeComposer(store: store) { capture in
                    try await IntakeComposer.analyze(capture, store: store)
                }
            }
            .task {
                do {
                    for try await update in store.programUpdates() {
                        program = update
                    }
                } catch is CancellationError {
                } catch {
                    programUnavailable = true
                }
            }
            .task {
                do {
                    try await store.syncEngine?.start()
                } catch {
                    syncFailed = true
                }
            }
            #if os(macOS)
            .modifier(WeeklyReviewRegenerationMonitor(store: store))
            .modifier(MacIntakeEnrichmentMonitor(store: store))
            .modifier(MacHealthDataLifecycle(store: store))
            #endif
            #if os(iOS)
            .task { await nudges.observeJournal(store) }
            .onChange(of: nudges.route, initial: true) { _, reminder in
                guard let reminder else { return }
                routeNudge(reminder)
                nudges.route = nil
            }
            .sheet(item: $openNudge) { reminder in
                NavigationStack {
                    nudgeSheet(reminder)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                nudges.refresh()
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                guard phase == .active else { return }
                nudges.refresh()
                AppleHealthAccess.shared.configure(store: store)
                Task { await AppleHealthAccess.shared.refresh() }
            }
            #endif
    }

    private var navigation: some View {
        #if os(iOS)
        TabView(selection: $tab) {
            Tab("Today", systemImage: "book.closed", value: .today) {
                today
                    .safeAreaInset(edge: .bottom, alignment: .trailing) {
                        Button {
                            isLogging = true
                        } label: {
                            Label("Log", systemImage: "plus")
                                .font(.headline)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("log-intake")
                        .padding(.trailing, 22)
                        .padding(.bottom, 6)
                    }
            }
            Tab("Trends", systemImage: "chart.xyaxis.line", value: .trends) {
                ScrollViewReader { reader in
                    page(.trends)
                        .task(id: [plantNudgeID, program?.phase.description]) {
                            guard plantNudgeID != nil, (program?.phase ?? 0) >= Habit.plantDiversity.rawValue else { return }
                            withAnimation { reader.scrollTo("plant-species-nudge", anchor: .top) }
                            plantNudgeID = nil
                        }
                }
            }
            Tab("Review", systemImage: "text.book.closed", value: .reviews) {
                page(.reviews)
            }
        }
        #else
        NavigationSplitView {
            List(selection: $selection) {
                Section("Program") {
                    ForEach(JournalDestination.allCases) { destination in
                        Label(destination.title, systemImage: destination.icon)
                            .tag(destination)
                    }
                }
            }
            .navigationTitle("Health Tracker")
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Mac 26B MoE")
                        .font(.callout.weight(.semibold))
                    Text("Model not downloaded")
                    Text(syncStatus)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
            }
            .navigationSplitViewColumnWidth(min: 168, ideal: 196, max: 250)
        } detail: {
            let destination = selection ?? .today
            Group {
                if destination == .today {
                    today
                } else {
                    page(destination)
                }
            }
            .toolbar {
                if destination == .today {
                    Button {
                        isLogging = true
                    } label: {
                        Label("Log Intake", systemImage: "plus")
                    }
                    .accessibilityIdentifier("log-intake")
                }
            }
        }
        #endif
    }

    private var today: some View {
        JournalPage {
            ProgramHeader(program: program)
            if programUnavailable {
                Text("Program unavailable")
                    .foregroundStyle(.secondary)
            }
            TimelineView(.everyMinute) { context in
                VStack(alignment: .leading, spacing: 22) {
                    DailyProgressView(store: store, date: context.date, phase: program?.phase ?? 0)
                    if let program {
                        ProgramProgressionView(store: store, program: program, date: context.date)
                    }
                    if let day = Calendar.current.dateInterval(of: .day, for: context.date) {
                        IntakeTimeline(store: store, day: day, phase: program?.phase ?? 0)
                        TodayHealthFooter(store: store, day: day)
                    }
                }
            }
        }
        #if os(iOS)
        .refreshable {
            await AppleHealthAccess.shared.refresh()
        }
        #endif
    }

    private func page(_ destination: JournalDestination) -> some View {
        JournalPage {
            JournalHeading(title: destination.heading)
                .accessibilityIdentifier(destination.rawValue + "-heading")
            if destination == .plants {
                PlantDiversityView(store: store, program: program)
            } else if destination == .trends {
                HealthMetricsView(store: store)
            } else if destination == .reviews {
                TimelineView(.everyMinute) { context in
                    WeeklyReviewsView(store: store, program: program, date: context.date)
                }
            } else {
                JournalCard {
                    Text(destination.emptyMessage)
                        .foregroundStyle(.secondary)
                }
            }
            #if os(iOS)
            if destination == .trends, let program, program.phase >= 4 {
                PlantDiversityView(store: store, program: program)
                    .id("plant-species-nudge")
            }
            #endif
        }
    }

    #if os(iOS)
    private func routeNudge(_ reminder: NudgeOccurrence) {
        switch reminder.kind {
        case .dailyCheckIn, .dinner, .waist:
            tab = .today
            openNudge = reminder
        case .plantSpecies:
            tab = .trends
            plantNudgeID = reminder.id
        case .weeklyReview:
            tab = .reviews
        }
    }

    @ViewBuilder
    private func nudgeSheet(_ reminder: NudgeOccurrence) -> some View {
        switch reminder.kind {
        case .dailyCheckIn:
            DailyCheckInView(store: store, date: reminder.day)
        case .dinner:
            let calendar = Calendar.current
            let timestamp = calendar.isDateInToday(reminder.day) ? Date()
                : calendar.date(bySettingHour: 18, minute: 45, second: 0, of: reminder.day) ?? reminder.day
            ManualIntakeView(store: store, occurredAt: timestamp)
        case .waist:
            let unit = (try? store.metricSettings().unit) ?? .metric
            BodyMeasurementForm(store: store, kind: .waist, unit: unit)
        case .plantSpecies, .weeklyReview:
            EmptyView()
        }
    }
    #endif

    private var syncStatus: String {
        if store.cloudKitSetupFailed || syncFailed { return "iCloud unavailable" }
        guard let engine = store.syncEngine else { return "Local journal" }
        if engine.isSynchronizing { return "Syncing with iCloud…" }
        return engine.isRunning ? "iCloud sync enabled" : "Starting iCloud sync…"
    }
}

private struct ProgramHeader: View {
    @Environment(\.colorScheme) private var colorScheme
    let program: Program?

    var body: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 6) {
                if let program {
                    Text(program.phaseTitle + " · Day \(program.phaseDay(on: context.date))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(JournalPalette.sage(colorScheme))
                        .accessibilityIdentifier("program-phase")
                }
                #if os(macOS)
                Text(context.date, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                #else
                JournalHeading(title: "Today")
                #endif
                if let program {
                    Text(program.currentHabit)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private enum JournalDestination: String, CaseIterable, Identifiable {
    case today, trends, plants, reviews

    var id: Self { self }

    var title: String {
        switch self {
        case .today: "Today"
        case .trends: "Body & Trends"
        case .plants: "Plant Species"
        case .reviews: "Weekly Reviews"
        }
    }

    var heading: String {
        #if os(iOS)
        switch self {
        case .trends: "Trends"
        case .reviews: "Weekly Review"
        default: title
        }
        #else
        title
        #endif
    }

    var icon: String {
        switch self {
        case .today: "book.closed"
        case .trends: "chart.xyaxis.line"
        case .plants: "leaf"
        case .reviews: "text.book.closed"
        }
    }

    var emptyMessage: String {
        switch self {
        case .today: "No Intake logged today."
        case .trends: "No Body Measurements or Movement logged."
        case .plants: "No Plant Species logged this week."
        case .reviews: "No Weekly Reviews yet."
        }
    }
}
