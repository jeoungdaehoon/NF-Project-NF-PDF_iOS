#if !targetEnvironment(macCatalyst)
import XCTest
import WebKit
@testable import NF

@MainActor
final class PortalTemplatePhotoTests: XCTestCase {
    func testTemplateRequestsUseOnlyTheInvokedInput() async throws {
        let config = WKWebViewConfiguration()
        config.userContentController.addUserScript(PortalTemplatePhotoPicker.observer)
        let web = WKWebView(frame: .zero, configuration: config)
        web.loadHTMLString("""
        <dialog open data-nf-template-dialog="page">
        <input id="camera" type="file" data-nf-template-photo="camera" accept="image/*" capture="environment">
        <input id="library" type="file" data-nf-template-photo="library" accept="image/*">
        <input id="file" type="file" accept=".nfptmp"></dialog>
        <script>document.addEventListener('click', e => e.preventDefault());</script>
        """, baseURL: nil)
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("!!document.getElementById('camera')")) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        func readSource() async throws -> String? {
            try await withCheckedThrowingContinuation { continuation in
                web.evaluateJavaScript(PortalTemplatePhotoPicker.readSource, in: nil, in: .defaultClient) { result in
                    continuation.resume(with: result.map { $0 as? String })
                }
            }
        }
        for kind in ["camera", "library", "file"] {
            _ = try await web.evaluateJavaScript("document.getElementById('\(kind)').click()")
            let result = try await readSource()
            XCTAssertEqual(result, kind)
            let after = try await readSource()
            XCTAssertEqual(after, "file")
        }
    }

    func testPhotoIsReturnedAsOneBoundedJPEG() throws {
        let picker = PortalTemplatePhotoPicker()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { _ in }
        let data = try XCTUnwrap(PortalTemplatePhotoPicker.jpeg(image))
        XCTAssertTrue(data.starts(with: [0xff, 0xd8]))
        let output = try XCTUnwrap(UIImage(data: data))
        XCTAssertLessThanOrEqual(output.size.width, 1920)
        XCTAssertEqual(output.size.width / output.size.height, 1.5, accuracy: 0.01)
        picker.finish(nil)
    }
}
#endif
