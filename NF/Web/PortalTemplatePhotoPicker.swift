#if !targetEnvironment(macCatalyst)
import AVFoundation
import PhotosUI
import UIKit
import WebKit

/// WKOpenPanelParameters omits accept and capture. Remember just the current
/// template input in WebKit's isolated world, clearing the hint on every file click.
@MainActor
final class PortalTemplatePhotoPicker: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
    static let observer = WKUserScript(source: """
    document.addEventListener('click', event => {
      const field = event.target;
      if (!(field instanceof HTMLInputElement) || field.type !== 'file') return;
      globalThis.nfPhotoSource = field.closest('dialog[data-nf-template-dialog][open]') &&
        field.accept === 'image/*' ? field.dataset.nfTemplatePhoto : '';
    }, true);
    """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

    static let readSource = """
    (() => {
      const source = globalThis.nfPhotoSource;
      delete globalThis.nfPhotoSource;
      if (document.querySelector('dialog.nf-font-dialog[open] input[type=file]')) return 'font';
      return source || 'file';
    })()
    """

    private var completion: (([URL]?) -> Void)?
    private weak var presenter: UIViewController?

    func present(camera: Bool, from presenter: UIViewController, completion: @escaping ([URL]?) -> Void) {
        self.presenter = presenter
        self.completion = completion
        if !camera {
            showLibrary()
            return
        }
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            offerLibrary("카메라를 사용할 수 없습니다.")
            return
        }
        Task { [weak self] in
            let permitted = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, self.completion != nil else { return }
            guard let presenter = self.presenter else { self.finish(nil); return }
            guard permitted else {
                self.offerLibrary("설정에서 NF의 카메라 접근을 허용해 주세요.")
                return
            }
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.modalPresentationStyle = .fullScreen
            picker.delegate = self
            presenter.present(picker, animated: true)
        }
    }

    private func offerLibrary(_ message: String) {
        guard let presenter else { finish(nil); return }
        let alert = UIAlertController(title: "사진 촬영", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "취소", style: .cancel) { [weak self] _ in self?.finish(nil) })
        alert.addAction(UIAlertAction(title: "사진 불러오기", style: .default) { [weak self] _ in self?.showLibrary() })
        presenter.present(alert, animated: true)
    }

    private func showLibrary() {
        guard let presenter else { finish(nil); return }
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { finish(nil); return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            let image = object as? UIImage
            DispatchQueue.main.async { self?.finish(image) }
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        finish(nil)
    }

    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        finish(info[.originalImage] as? UIImage)
    }

    static func jpeg(_ image: UIImage) -> Data? {
        // Flatten orientation, strip metadata and keep the WebView file bounded.
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(image.scale, 1920 / max(size.width, size.height))
        let rect = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: rect.size, format: format).jpegData(withCompressionQuality: 0.93) { context in
            UIColor.white.setFill()
            context.fill(rect)
            image.draw(in: rect)
        }
    }

    func finish(_ image: UIImage?) {
        guard let callback = completion else { return }
        completion = nil
        guard let image, let data = Self.jpeg(image) else { callback(nil); return }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("nf-template-\(UUID().uuidString).jpg")
        do {
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            callback([file])
            // WebKit consumes the URL asynchronously after the delegate returns.
            DispatchQueue.global().asyncAfter(deadline: .now() + 600) { try? FileManager.default.removeItem(at: file) }
        } catch { callback(nil) }
    }
}
#endif
