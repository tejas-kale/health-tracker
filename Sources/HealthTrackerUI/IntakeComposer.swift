import Foundation
import HealthTrackerCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

struct IntakeComposerReview: Sendable {
    let intake: Intake
    var shortRationale: String?
    var confidence: Double?
}

struct IntakeComposer: View {
    typealias Extraction = @Sendable (IntakeCapture) async throws -> IntakeComposerReview

    @Environment(\.dismiss) private var dismiss
    let store: HealthStore
    let occurredAt: Date?
    let extract: Extraction?

    @State private var text = ""
    @State private var photo: CapturedIntakePhoto?
    @State private var recentDishes: [SavedDish] = []
    @State private var path: [Route] = []
    @State private var isLoadingPhoto = false
    @State private var extractionTask: Task<Void, Never>?
    @State private var extractionMessage: String?
    @State private var showError = false

    #if os(iOS)
    @State private var showPhotoOptions = false
    @State private var showCamera = false
    @State private var showPhotoLibrary = false
    @State private var photoSelection: PhotosPickerItem?
    #else
    @State private var showFilePicker = false
    #endif

    init(store: HealthStore, occurredAt: Date? = nil, extract: Extraction? = nil) {
        self.store = store
        self.occurredAt = occurredAt
        self.extract = extract
    }

    var body: some View {
        NavigationStack(path: $path) {
            captureView
                .navigationTitle("Log Intake")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier("close-log")
                    }
                }
                .navigationDestination(for: Route.self) { route in
                    switch route.destination {
                    case .manual(let capture):
                        ManualIntakeView(
                            store: store,
                            prefill: capture.draft(),
                            photoJPEG: capture.photo?.jpegData,
                            onSaved: { dismiss() }
                        )
                    case .review(let review, let photoJPEG, let selectedDish):
                        IntakeReviewView(
                            store: store,
                            review: review,
                            photoJPEG: photoJPEG,
                            selectedDish: selectedDish,
                            onSaved: { dismiss() }
                        )
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 470, minHeight: 360)
        #endif
        .task {
            do {
                recentDishes = try store.recentSavedDishes()
            } catch {
                showError = true
            }
        }
        .onDisappear { extractionTask?.cancel() }
        .alert("Intake couldn’t be updated", isPresented: $showError) {
            Button("OK", role: .cancel) {}
        }
    }

    private var captureView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 10) {
                    TextField("What did you have?", text: $text, axis: .vertical)
                        .lineLimit(1...4)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("capture-description")
                        .onChange(of: text) {
                            extractionTask?.cancel()
                            extractionTask = nil
                            extractionMessage = nil
                        }
                    Button {
                        choosePhoto()
                    } label: {
                        Image(systemName: "camera")
                            .font(.title3)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Add a plate photo")
                    .disabled(isLoadingPhoto)
                }
                if let photo {
                    HStack(alignment: .top) {
                        IntakePhotoImage(jpegData: photo.jpegData, width: 84, height: 66)
                        Button("Remove photo", systemImage: "xmark.circle") {
                            self.photo = nil
                            extractionTask?.cancel()
                            extractionTask = nil
                            extractionMessage = nil
                        }
                        .buttonStyle(.borderless)
                        .labelStyle(.iconOnly)
                    }
                }
                if isLoadingPhoto {
                    ProgressView("Opening photo")
                }
                if capture.text.isEmpty, photo == nil, !recentDishes.isEmpty {
                    recentDishButtons
                }
                if let extractionMessage {
                    Text(extractionMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if extractionTask != nil {
                    ProgressView("Analyzing Intake")
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 12) {
                Button("Manual", action: openManual)
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("manual-intake")
                Button("Save for Mac", action: saveForMac)
                    .buttonStyle(.borderless)
                    .disabled(!canSave)
                    .accessibilityIdentifier("defer-intake")
                Spacer(minLength: 4)
                Button("Continue", action: continueToReview)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSave || extractionTask != nil)
                    .accessibilityIdentifier("continue-intake")
            }
            .padding()
            .background(.bar)
        }
        #if os(iOS)
        .confirmationDialog("Add a plate photo", isPresented: $showPhotoOptions) {
            Button("Take Photo") { showCamera = true }
            Button("Photo Library") { showPhotoLibrary = true }
        }
        .photosPicker(
            isPresented: $showPhotoLibrary,
            selection: $photoSelection,
            matching: .images,
            preferredItemEncoding: .current
        )
        .onChange(of: photoSelection) {
            guard let item = photoSelection else { return }
            isLoadingPhoto = true
            Task {
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        isLoadingPhoto = false
                        showError = true
                        return
                    }
                    await loadPhoto(data)
                } catch {
                    isLoadingPhoto = false
                    showError = true
                }
                photoSelection = nil
            }
        }
        .sheet(isPresented: $showCamera) {
            IntakeCameraView { data in
                showCamera = false
                if let data { Task { await loadPhoto(data, fallbackDate: Date()) } }
            }
        }
        #else
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            isLoadingPhoto = true
            Task {
                do {
                    let data = try await Task.detached {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try Data(contentsOf: url)
                    }.value
                    await loadPhoto(data)
                } catch {
                    isLoadingPhoto = false
                    showError = true
                }
            }
        }
        #endif
    }

    private var recentDishButtons: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(recentDishes) { dish in
                    Button(dish.name) { openSavedDish(dish, at: capture.occurredAt) }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .accessibilityIdentifier("recent-saved-dish")
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var capture: IntakeCapture {
        IntakeCapture(text: text, photo: photo, capturedAt: occurredAt ?? Date())
    }

    private var canSave: Bool {
        !isLoadingPhoto && (!capture.text.isEmpty || photo != nil)
    }

    private func openManual() {
        extractionTask?.cancel()
        extractionTask = nil
        path.append(Route(destination: .manual(capture)))
    }

    private func choosePhoto() {
        #if os(iOS)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            showPhotoOptions = true
        } else {
            showPhotoLibrary = true
        }
        #else
        showFilePicker = true
        #endif
    }

    private func loadPhoto(_ data: Data, fallbackDate: Date? = nil) async {
        isLoadingPhoto = true
        extractionTask?.cancel()
        extractionTask = nil
        extractionMessage = nil
        defer { isLoadingPhoto = false }
        do {
            photo = try await Task.detached {
                try CapturedIntakePhoto.prepare(data, fallbackDate: fallbackDate)
            }.value
        } catch {
            showError = true
        }
    }

    private func continueToReview() {
        let captured = capture
        do {
            if captured.photo == nil, let dish = try store.savedDish(matching: captured.text) {
                openSavedDish(dish, at: captured.occurredAt)
                return
            }
        } catch {
            showError = true
            return
        }

        guard let extract else {
            openReview(IntakeComposerReview(intake: captured.draft()))
            return
        }

        extractionMessage = nil
        extractionTask = Task {
            do {
                let draft = try await extract(captured)
                guard !Task.isCancelled else { return }
                extractionTask = nil
                openReview(draft)
            } catch {
                guard !Task.isCancelled else { return }
                extractionTask = nil
                extractionMessage = "Automatic extraction is unavailable. Use Manual or Save for Mac."
            }
        }
    }

    private func openSavedDish(_ dish: SavedDish, at date: Date) {
        openReview(IntakeComposerReview(intake: dish.intake(at: date)), usingSavedDish: true)
    }

    private func openReview(_ review: IntakeComposerReview, usingSavedDish: Bool = false) {
        path.append(Route(destination: .review(review, photo?.jpegData, usingSavedDish)))
    }

    private func saveForMac() {
        extractionTask?.cancel()
        extractionTask = nil
        let captured = capture
        do {
            try store.saveIntake(captured.pendingDraft(), photoJPEG: captured.photo?.jpegData)
            dismiss()
        } catch {
            showError = true
        }
    }

    private struct Route: Hashable {
        enum Destination {
            case manual(IntakeCapture)
            case review(IntakeComposerReview, Data?, Bool)
        }

        let id = UUID()
        let destination: Destination

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }
}
