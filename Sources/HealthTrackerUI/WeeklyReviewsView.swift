import Foundation
import HealthTrackerCore
import HealthTrackerInference
import SwiftUI

struct WeeklyReviewsView: View {
    let store: HealthStore
    let program: Program?
    let date: Date

    @State private var reviews: [WeeklyReview] = []
    @State private var selection: String?
    @State private var model: HealthModelStatus?
    @State private var generating = false
    @State private var error: String?
    @State private var showModels = false

    private var latest: WeeklyReviewWeek { .latestCompleted(asOf: date) }

    private var canReviewLatest: Bool {
        fixture != nil || program.map { $0.startedAt < latest.end } == true
    }

    private var visibleReview: WeeklyReview? {
        let key = selection ?? latest.key
        return reviews.first { $0.weekKey == key }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !reviews.isEmpty {
                archiveMenu
            }

            if let review = visibleReview {
                artifact(review)
            } else if canReviewLatest {
                newReview
            } else {
                JournalCard {
                    Text("No Weekly Reviews yet.")
                        .font(.headline)
                    Text("Your first review is available after a completed Monday–Sunday week.")
                        .foregroundStyle(.secondary)
                }
            }

            if selection == nil, let program, program.isReadyToAdvance(on: date) {
                ProgramProgressionView(store: store, program: program, date: date)
            }

            if let error, !generating {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .task {
            do {
                for try await update in store.weeklyReviewUpdates() {
                    reviews = update
                }
            } catch is CancellationError {
            } catch {
                self.error = "Weekly Reviews couldn’t load."
            }
        }
        .task(id: LoadKey(week: latest.key, eligible: canReviewLatest)) {
            await openLatestWeek()
        }
        .sheet(isPresented: $showModels, onDismiss: {
            Task { await openLatestWeek() }
        }) {
            NavigationStack {
                ModelSettingsView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showModels = false }
                        }
                    }
                    #if os(macOS)
                    .frame(minWidth: 450, minHeight: 420)
                    #endif
            }
        }
    }

    private var archiveMenu: some View {
        HStack {
            Menu {
                Button("Latest completed week") { selection = nil }
                ForEach(reviews) { review in
                    Button(dateTitle(for: review.week)) { selection = review.weekKey }
                }
            } label: {
                Label("Weekly Review Archive", systemImage: "archivebox")
            }
            .accessibilityIdentifier("weekly-review-archive")
            Spacer()
        }
    }

    private var newReview: some View {
        JournalCard {
            Text(dateTitle(for: latest))
                .font(.headline)
            if generating {
                ProgressView("Generating your Weekly Review…")
            } else if model?.isInferenceSupported == false && fixture == nil {
                #if targetEnvironment(simulator)
                Text("Local inference requires a physical device.")
                    .foregroundStyle(.secondary)
                #else
                Text("The selected model can’t run on this device.")
                    .foregroundStyle(.secondary)
                Button("MLX Model Settings") { showModels = true }
                    .buttonStyle(.borderless)
                #endif
            } else if model?.isDownloaded == false && fixture == nil {
                Text("Download a model to generate this Weekly Review.")
                    .foregroundStyle(.secondary)
                Button("MLX Model Settings") { showModels = true }
                    .buttonStyle(.borderless)
            } else if model != nil || fixture != nil {
                Button("Generate Weekly Review") {
                    Task { await generate(latest) }
                }
                .buttonStyle(.borderedProminent)
            } else {
                ProgressView()
            }
        }
    }

    private func artifact(_ review: WeeklyReview) -> some View {
        JournalCard {
            Text(dateTitle(for: review.week))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(review.headline)
                .font(.title2.weight(.semibold))
                .accessibilityIdentifier("weekly-review-headline")
            if let origin = review.origin {
                Text("Generated on \(origin.title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !review.highlights.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Highlights").font(.headline)
                    ForEach(Array(review.highlights.enumerated()), id: \.offset) { _, highlight in
                        Text(highlight)
                    }
                }
                .padding(.top, 7)
            }

            section("Slip reflection", review.slipReflection)
            section("Next week", review.nextWeekFocus)
            section("Phase readiness", review.phaseReadinessNote)

            if review.origin == .iPhone {
                regenerationAction(for: review)
                    .padding(.top, 7)
            }
        }
    }

    @ViewBuilder private func section(_ title: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text)
            }
            .padding(.top, 7)
        }
    }

    @ViewBuilder private func regenerationAction(for review: WeeklyReview) -> some View {
        #if os(macOS)
        if generating {
            ProgressView("Regenerating on this Mac…")
        } else if model?.isDownloaded == true && model?.isInferenceSupported == true {
            Button("Regenerate on Mac") {
                Task { await generate(review.week) }
            }
            .buttonStyle(.borderless)
        } else {
            Button("Set Up Local Model on Mac") { showModels = true }
                .buttonStyle(.borderless)
        }
        #else
        if review.regenerationRequestedAt != nil {
            Text("Regeneration requested on Mac")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Button("Regenerate on Mac") {
                do {
                    try store.requestWeeklyReviewRegeneration(for: review.week)
                } catch {
                    self.error = "The regeneration request couldn’t be saved."
                }
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("regenerate-weekly-review")
        }
        #endif
    }

    private func openLatestWeek() async {
        model = await HealthModelManager.shared.status()
        guard canReviewLatest else { return }
        do {
            if try store.weeklyReview(for: latest) == nil,
               fixture != nil || (model?.isDownloaded == true && model?.isInferenceSupported == true) {
                await generate(latest)
            }
        } catch {
            self.error = "Weekly Reviews couldn’t load."
        }
    }

    private func generate(_ week: WeeklyReviewWeek) async {
        guard !generating else { return }
        generating = true
        error = nil
        defer { generating = false }

        do {
            if let fixture {
                _ = try await store.generateWeeklyReview(
                    for: week, using: fixture, origin: .iPhone, modelRepository: "test/weekly-review"
                )
            } else if let model {
                _ = try await store.generateWeeklyReview(
                    for: week, using: HealthModelManager.shared, origin: Self.currentOrigin,
                    modelRepository: model.repository.rawValue
                )
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static var currentOrigin: WeeklyReviewOrigin {
        #if os(macOS)
        .mac
        #else
        .iPhone
        #endif
    }

    private func dateTitle(for week: WeeklyReviewWeek) -> String {
        let sunday = Calendar.current.date(byAdding: .day, value: -1, to: week.end) ?? week.start
        return Date.IntervalFormatStyle().month(.abbreviated).day().year().format(week.start..<sunday)
    }

    private struct LoadKey: Equatable {
        let week: String
        let eligible: Bool
    }

    private var fixture: (any HealthInferenceEngine)? {
        #if DEBUG && targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        if environment["HEALTH_TRACKER_TEST_WEEKLY_REVIEW"] == "1",
           environment["HEALTH_TRACKER_TEST_STORE"].flatMap(UUID.init(uuidString:)) != nil {
            return SimulatorWeeklyReviewFixture()
        }
        #endif
        return nil
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct SimulatorWeeklyReviewFixture: HealthInferenceEngine {
    func extractIntake(_ request: IntakeInferenceRequest) async throws -> IntakeExtraction {
        throw HealthInferenceFailure.invalidResponse
    }

    func generateWeeklyReview(_ request: WeeklyReviewInferenceRequest) async throws -> WeeklyReviewContent {
        WeeklyReviewContent(
            headline: "A quiet week in your journal",
            highlights: ["You made time to reflect."],
            slipReflection: "Unlogged days can stay open.",
            nextWeekFocus: "Choose one familiar whole-food meal next week.",
            phaseReadinessNote: "You can hold your current Phase."
        )
    }
}
#endif

#if os(macOS)
struct WeeklyReviewRegenerationMonitor: ViewModifier {
    let store: HealthStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var isRegenerating = false

    func body(content: Content) -> some View {
        content
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                do {
                    for try await _ in store.pendingWeeklyReviewRegenerationUpdates() {
                        await regeneratePending()
                    }
                } catch {
                    // A foreground transition restarts observation.
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .healthTrackerModelReadinessDidChange)) { _ in
                Task { await regeneratePending() }
            }
    }

    private func regeneratePending() async {
        guard scenePhase == .active, !isRegenerating, !Task.isCancelled else { return }
        isRegenerating = true
        defer { isRegenerating = false }

        let model = await HealthModelManager.shared.status()
        guard model.isDownloaded, model.isInferenceSupported, !model.isGenerating else { return }
        do {
            for review in try store.pendingWeeklyReviewRegenerations() {
                guard !Task.isCancelled else { return }
                do {
                    _ = try await store.generateWeeklyReview(
                        for: review.week, using: HealthModelManager.shared, origin: .mac,
                        modelRepository: model.repository.rawValue
                    )
                } catch is CancellationError {
                    return
                } catch HealthInferenceFailure.busy {
                    // Model completion publishes another readiness change.
                    return
                } catch {
                    // A failed request stays pending for the next trigger.
                }
            }
        } catch {
            // A later store or model update can retry.
        }
    }
}
#endif
