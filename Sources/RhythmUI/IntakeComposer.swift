import Foundation
import RhythmCore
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
    @State private var captureContentHeight: CGFloat = 120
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
                #if os(iOS)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                            .accessibilityIdentifier("close-log")
                    }
                }
                #endif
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
        #if os(iOS)
        // The detent includes room for the inline navigation bar above the capture content.
        .presentationDetents(path.isEmpty ? [.height(captureContentHeight + 56)] : [.large])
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

    private var captureContent: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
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
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Analysing…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(iOS)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            #else
            .padding(20)
            #endif
            Divider()
            buttonRow
                .padding()
        }
    }

    private var captureView: some View {
        captureLayout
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

    @ViewBuilder
    private var captureLayout: some View {
        #if os(iOS)
        ScrollView {
            captureContent
                .onGeometryChange(for: CGFloat.self) { geometry in
                    ceil(geometry.size.height)
                } action: { height in
                    captureContentHeight = height
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        #else
        captureContent
            .frame(width: 470)
            .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    private var buttonRow: some View {
        #if os(iOS)
        ViewThatFits(in: .horizontal) {
            inlineActions
            VStack(alignment: .leading, spacing: 12) {
                manualButton
                saveForMacButton
                continueButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        #else
        inlineActions
        #endif
    }

    private var inlineActions: some View {
        HStack(spacing: 12) {
            manualButton
            #if os(iOS)
            saveForMacButton
            #endif
            Spacer(minLength: 4)
            #if os(macOS)
            Button("Cancel", role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("close-log")
            #endif
            continueButton
        }
    }

    private var manualButton: some View {
        Button("Manual", action: openManual)
            .accessibilityIdentifier("manual-intake")
    }

    #if os(iOS)
    private var saveForMacButton: some View {
        Button("Save for Mac", action: saveForMac)
            .disabled(!canSave)
            .accessibilityIdentifier("defer-intake")
    }
    #endif

    private var continueButton: some View {
        Button("Continue", action: continueToReview)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave || extractionTask != nil)
            .accessibilityIdentifier("continue-intake")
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
                #if os(iOS)
                extractionMessage = "Automatic extraction is unavailable. Use Manual or Save for Mac."
                #else
                extractionMessage = "Automatic extraction is unavailable. Use Manual."
                #endif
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
