import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct IntakePhotoImage: View {
    let jpegData: Data
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        if let image {
            image
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .clipShape(.rect(cornerRadius: 9))
                .accessibilityLabel("Plate photo")
        }
    }

    private var image: Image? {
        #if os(iOS)
        return UIImage(data: jpegData).map(Image.init(uiImage:))
        #else
        return NSImage(data: jpegData).map(Image.init(nsImage:))
        #endif
    }
}

#if os(iOS)
struct IntakeCameraView: UIViewControllerRepresentable {
    let completion: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(completion: completion)
    }

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let completion: (Data?) -> Void

        init(completion: @escaping (Data?) -> Void) {
            self.completion = completion
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            completion(nil)
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let photo = info[.originalImage] as? UIImage
            completion(photo?.jpegData(compressionQuality: 0.9))
        }
    }
}
#endif
