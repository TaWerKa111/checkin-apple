#if os(iOS)
import GarageCore
import SwiftUI
import VisionKit

struct QuickCaptureCamera: UIViewControllerRepresentable {
    var finish: (Result<Data, Error>?) -> Void
    static var isSupported: Bool { VNDocumentCameraViewController.isSupported }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

    @MainActor
    final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
        let finish: (Result<Data, Error>?) -> Void

        init(finish: @escaping (Result<Data, Error>?) -> Void) { self.finish = finish }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            guard scan.pageCount == 1 else {
                finish(.failure(GarageError("Для одной записи отсканируйте один чек.")))
                return
            }
            let image = scan.imageOfPage(at: 0)
            let ratio = min(1, 2_800 / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            for quality: CGFloat in [0.85, 0.65, 0.45] {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= QuickCaptureSession.imageLimit {
                    finish(.success(data))
                    return
                }
            }
            finish(.failure(GarageError("Не удалось обработать изображение чека.")))
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { finish(nil) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) { finish(.failure(error)) }
    }
}
#endif
