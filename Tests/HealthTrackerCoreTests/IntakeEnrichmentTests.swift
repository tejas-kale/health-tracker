import CloudKit
import Foundation
import GRDB
import HealthTrackerCore
import SQLiteData
import Testing

@Test func aClaimIsExclusiveAndAManualEditWinsOverItsResult() async throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let intake = IntakeCapture(text: "Dal and rice").pendingDraft()
    try store.saveIntake(intake)

    let claims = try await withThrowingTaskGroup(of: IntakeEnrichmentJob?.self) { tasks in
        tasks.addTask { try store.claimIntakeEnrichment() }
        tasks.addTask { try store.claimIntakeEnrichment() }
        var claims: [IntakeEnrichmentJob] = []
        for try await claim in tasks {
            if let claim { claims.append(claim) }
        }
        return claims
    }
    #expect(claims.count == 1)
    let claim = try #require(claims.first)
    var edited = try #require(try store.intake(id: intake.id))
    edited.label = "My correction"
    edited.wholeFood = true
    try store.saveIntake(edited)

    #expect(try store.completeIntakeEnrichment(claim, applying: extraction) == false)
    let persisted = try #require(try store.intake(id: intake.id))
    #expect(persisted.label == "My correction")
    #expect(persisted.wholeFood == true)
    #expect(persisted.enrichmentStatus == .confirmed)
}

private let extraction = IntakeExtraction(
    dishName: "Dal with white rice",
    intakeKind: "meal",
    liquidSugar: false,
    wholeFood: false,
    fermentedServing: false,
    canonicalPlantSpecies: ["Lentil"],
    unlistedPlants: [],
    confidence: 0.9,
    shortRationale: "Includes white rice."
)

private func enrichmentStore() throws -> (HealthStore, URL) {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    return (try HealthStore(databaseURL: directory.appending(path: "journal.sqlite")), directory)
}

@Test func aTimedOutLeaseIsReclaimedAndTheThirdFailureNeedsManualRecovery() throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let intake = IntakeCapture(text: "Dal").pendingDraft()
    try store.saveIntake(intake)

    let now = Date()
    let first = try #require(try store.claimIntakeEnrichment(on: now))
    #expect(try store.claimIntakeEnrichment(on: now.addingTimeInterval(60)) == nil)
    let reclaimed = try #require(try store.claimIntakeEnrichment(on: now.addingTimeInterval(181)))
    #expect(try store.completeIntakeEnrichment(first, applying: extraction) == false)
    #expect(try store.failIntakeEnrichment(reclaimed))
    #expect(try store.intake(id: intake.id)?.enrichmentStatus == .pending)
    let retry = try #require(try store.claimIntakeEnrichment(on: now.addingTimeInterval(182)))
    #expect(try store.failIntakeEnrichment(retry))
    #expect(try store.intake(id: intake.id)?.enrichmentStatus == .failed)
    #expect(try store.claimIntakeEnrichment() == nil)

    try store.requestIntakeEnrichment(id: intake.id)
    let requested = try #require(try store.claimIntakeEnrichment())
    #expect(try store.completeIntakeEnrichment(requested, applying: extraction))
    let review = try #require(try store.intake(id: intake.id))
    #expect(review.enrichmentStatus == .needsReview)
    #expect(review.label == extraction.dishName)
    #expect(review.occurredAt.formatted(.iso8601) == intake.occurredAt.formatted(.iso8601))
    #expect(review.enrichmentRationale == extraction.shortRationale)
    try store.saveIntake(review)
    let confirmed = try #require(try store.intake(id: intake.id))
    #expect(confirmed.enrichmentStatus == .confirmed)
    #expect(confirmed.label == extraction.dishName)
    #expect(confirmed.plantSpecies == review.plantSpecies)
}

@Test func pendingPhotoIntakeWaitsForItsAssetAndNeverRecreatesADeletedIntake() throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let photoID = UUID()
    let pending = Intake(label: "Lunch", photoID: photoID, enrichmentStatus: .pending)
    try store.saveIntake(pending)
    #expect(try store.claimIntakeEnrichment() == nil)

    let photo = Data([0xff, 0xd8, 0xff, 0xd9])
    try store.database.write { db in
        // Model the database change applied when the independent CloudKit asset arrives.
        try db.execute(
            sql: #"INSERT INTO "intakePhotos" ("id", "intakeID", "jpegData") VALUES (?, ?, ?)"#,
            arguments: [photoID.uuidString.lowercased(), pending.id.uuidString.lowercased(), photo]
        )
    }
    let claimed = try #require(try store.claimIntakeEnrichment())
    #expect(claimed.photoJPEG == photo)
    try store.deleteIntake(id: pending.id)
    #expect(try store.completeIntakeEnrichment(claimed, applying: extraction) == false)
    #expect(try store.intake(id: pending.id) == nil)
}

@Test func analysisPassesTheSyncedDietaryProfileAndLocalCatalogToTheEngine() async throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    #expect(try store.dietaryProfile().text == DietaryProfile.defaultText)
    try store.saveDietaryProfile(text: "  Vegetarian with Marathi staples  ")
    let engine = RecordingInference()
    let photo = Data([1, 2, 3])
    let actual = try await IntakeAnalysis(store: store, engine: engine)
        .extract(text: "Dal", photo: photo, timeout: .seconds(2))
    let request = try #require(await engine.request)
    #expect(actual == extraction)
    #expect(request.text == "Dal")
    #expect(request.photo == photo)
    #expect(request.dietaryProfile == "Vegetarian with Marathi staples")
    #expect(request.canonicalPlantSpecies.contains("Spinach"))
}

private actor RecordingInference: HealthInferenceEngine {
    var request: IntakeInferenceRequest?

    func extractIntake(_ request: IntakeInferenceRequest) async throws -> IntakeExtraction {
        self.request = request
        return extraction
    }

    func generateWeeklyReview(_ request: WeeklyReviewInferenceRequest) async throws -> WeeklyReviewContent {
        throw HealthInferenceFailure.invalidResponse
    }
}

@Test func aSlowEngineFallsBackWithoutWaitingForTheModelToReturn() async throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let started = ContinuousClock.now
    do {
        _ = try await IntakeAnalysis(store: store, engine: SlowInference())
            .extract(text: "Dal", photo: nil, timeout: .milliseconds(30))
        Issue.record("The request should have timed out.")
    } catch {
        #expect(error.localizedDescription == "Intake extraction took too long.")
        #expect(started.duration(to: .now) < .seconds(1))
    }
}

private struct SlowInference: HealthInferenceEngine {
    func extractIntake(_ request: IntakeInferenceRequest) async throws -> IntakeExtraction {
        // Simulates a GPU operation that does not return immediately on cancellation.
        await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                continuation.resume(returning: extraction)
            }
        }
    }

    func generateWeeklyReview(_ request: WeeklyReviewInferenceRequest) async throws -> WeeklyReviewContent {
        throw HealthInferenceFailure.invalidResponse
    }
}

@Test(arguments: [true, false])
func anOfflineEditWinsInEitherCloudArrivalOrder(proposalFirst: Bool) throws {
    let (mac, macDirectory) = try enrichmentStore()
    let (phone, phoneDirectory) = try enrichmentStore()
    let (merged, mergedDirectory) = try enrichmentStore()
    defer {
        for directory in [macDirectory, phoneDirectory, mergedDirectory] {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    let original = IntakeCapture(text: "Lunch").pendingDraft()
    try mac.saveIntake(original)
    let seed = try #require(try mac.intake(id: original.id))
    try phone.saveIntake(seed)
    try merged.saveIntake(seed)
    let job = try #require(try mac.claimIntakeEnrichment())
    var corrected = seed
    corrected.label = "My correction"
    corrected.wholeFood = true
    corrected.plantSpecies = ["Spinach"]
    try phone.saveIntake(corrected)

    #expect(try mac.completeIntakeEnrichment(job, applying: extraction))
    let id = original.id.uuidString.lowercased()
    let proposal = try mac.database.read { db in
        try Row.fetchOne(db, sql: """
            SELECT "id", "progress" FROM "intakeEnrichmentRuns" WHERE "intakeID" = ?
            """, arguments: [id])
    }
    let proposalID: String = try #require(proposal?["id"])
    let progress: String = try #require(proposal?["progress"])
    let rawLabels = try mac.database.read { db in
        try String.fetchOne(db, sql: #"SELECT "label" FROM "intakes" WHERE "id" = ?"#, arguments: [id])
    }
    #expect(rawLabels == "Lunch")

    let editRevision = try phone.database.read { db in
        try String.fetchOne(db, sql: #"SELECT "editRevision" FROM "intakes" WHERE "id" = ?"#, arguments: [id])
    }
    #expect(editRevision != nil)

    func deliverProposal() throws {
        try merged.database.write { db in
            try db.execute(sql: """
                INSERT INTO "intakeEnrichmentRuns" ("id", "intakeID", "progress") VALUES (?, ?, ?)
                """, arguments: [proposalID, id, progress])
        }
    }

    func deliverManualEdit() throws {
        try merged.database.write { db in
            try db.execute(sql: """
                UPDATE "intakes" SET "label" = 'My correction', "wholeFood" = 1,
                  "plantSpecies" = '["Spinach"]', "editRevision" = ?
                WHERE "id" = ?
                """, arguments: [editRevision, id])
        }
    }

    if proposalFirst {
        try deliverProposal()
        #expect(try merged.intake(id: original.id)?.label == extraction.dishName)
        #expect(try merged.plantDiversity(on: original.occurredAt).logged.map(\.name) == ["Lentil"])
        try deliverManualEdit()
    } else {
        try deliverManualEdit()
        try deliverProposal()
    }

    let effective = try #require(try merged.intake(id: original.id))
    #expect(effective.label == "My correction")
    #expect(effective.wholeFood == true)
    #expect(effective.enrichmentStatus == .confirmed)
    #expect(try merged.plantDiversity(on: original.occurredAt).logged.map(\.name) == ["Spinach"])
}

@Test func reanalyzingUsesTheNewRequestEvenIfTheOlderProposalStillExists() throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let intake = IntakeCapture(text: "Lunch").pendingDraft()
    try store.saveIntake(intake)

    let old = try #require(try store.claimIntakeEnrichment())
    #expect(try store.completeIntakeEnrichment(old, applying: extraction))
    try store.requestIntakeEnrichment(id: intake.id)
    let pending = try #require(try store.intake(id: intake.id))
    #expect(pending.enrichmentStatus == .pending)
    #expect(pending.label == "Lunch")
    #expect(try store.completeIntakeEnrichment(old, applying: extraction) == false)
    #expect(try store.claimIntakeEnrichment() != nil)
}

@Test func deletedIntakeRejectsAWorkerResultAndItsPreviouslySyncedChild() throws {
    let (store, directory) = try enrichmentStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let intake = IntakeCapture(text: "Lunch").pendingDraft()
    try store.saveIntake(intake)

    let job = try #require(try store.claimIntakeEnrichment())
    let id = intake.id.uuidString.lowercased()
    let savedChild = try store.database.read { db in
        try Row.fetchOne(db, sql: """
            SELECT "id", "progress" FROM "intakeEnrichmentRuns" WHERE "intakeID" = ?
            """, arguments: [id])
    }
    let childID: String = try #require(savedChild?["id"])
    let progress: String = try #require(savedChild?["progress"])

    try store.deleteIntake(id: intake.id)
    #expect(try store.completeIntakeEnrichment(job, applying: extraction) == false)
    #expect(throws: DatabaseError.self) {
        try store.database.write { db in
            try db.execute(sql: """
                INSERT INTO "intakeEnrichmentRuns" ("id", "intakeID", "progress") VALUES (?, ?, ?)
                """, arguments: [childID, id, progress])
        }
    }
    #expect(try store.intake(id: intake.id) == nil)
    #expect(try store.claimIntakeEnrichment() == nil)
}

@Test func enrichmentChildSyncsWithItsParentInThePrivateCloudKitZone() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let container = "iCloud.com.tejaskale.healthtracker"
    let store = try HealthStore(
        databaseURL: directory.appending(path: "journal.sqlite"),
        cloudKitContainer: container
    )
    let engine = try #require(store.syncEngine)
    try await engine.start()
    defer { engine.stop() }

    let intake = IntakeCapture(text: "Lunch").pendingDraft()
    try store.saveIntake(intake)
    let job = try #require(try store.claimIntakeEnrichment())
    #expect(try store.completeIntakeEnrichment(job, applying: extraction))
    try await engine.syncChanges()

    let metadata = try await store.database.read { db in
        try db.attachMetadatabase(containerIdentifier: container)
        return try SyncMetadata.where { $0.recordType.eq("intakeEnrichmentRuns") }.fetchOne(db)
    }
    let child = try #require(metadata?.lastKnownServerRecord)
    let parent = try #require(child.parent)
    #expect(child.recordID.zoneID.ownerName == CKCurrentUserDefaultName)
    #expect(parent.recordID.zoneID == child.recordID.zoneID)
    #expect(parent.recordID.recordName == "\(intake.id.uuidString.lowercased()):intakes")
    #expect(metadata?.isShared == false)
}

@Test func plainCoffeeAndTeaVariationsDoNotBreakACleanFast() throws {
    func result(_ title: String, capturedText: String? = nil, sweetened: Bool = false) throws -> Bool {
        try IntakeExtraction(
            dishName: title, intakeKind: "beverage", liquidSugar: sweetened,
            wholeFood: true, fermentedServing: false,
            canonicalPlantSpecies: [], unlistedPlants: [], confidence: 0.9
        )
        .applying(to: Intake(captureText: capturedText))
        .breaksFast
    }

    #expect(try !result("A cup of black coffee"))
    #expect(try !result("Plain unsweetened green tea"))
    #expect(try !result("Mug of black coffee", capturedText: "Coffee without milk or sugar"))
    #expect(try result("Black coffee", capturedText: "A dash of milk in my coffee"))
    #expect(try result("Green tea with honey"))
    #expect(try result("Black coffee", sweetened: true))
}
