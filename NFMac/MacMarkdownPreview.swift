import AppKit
import Combine
import SwiftUI
import WebKit

@MainActor
final class MacMarkdownPreviewController: NSObject, ObservableObject, NSSharingServicePickerDelegate {
    @Published var isReady = false
    @Published var isSharing = false
    @Published var searchHasMatch: Bool?
    weak var webView: WKWebView?
    private var sharingPicker: NSSharingServicePicker?
    private var sharedPDFURL: URL?
    private var latestSearchQuery = ""

    func find(_ query: String, backwards: Bool = false) {
        guard isReady, let webView else { return }
        latestSearchQuery = query
        guard !query.isEmpty else {
            searchHasMatch = nil
            webView.evaluateJavaScript("window.getSelection().removeAllRanges()", completionHandler: nil)
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        webView.find(query, configuration: configuration) { [weak self] result in
            guard self?.latestSearchQuery == query else { return }
            self?.searchHasMatch = result.matchFound
        }
    }

    func sharePDF(fileName: String) {
        guard isReady, !isSharing, let webView else { return }
        isSharing = true
        webView.evaluateJavaScript("Math.max(document.documentElement.scrollHeight, document.body.scrollHeight)") { [weak self, weak webView] value, error in
            guard let self, let webView else { return }
            if let error {
                self.showShareError(error)
                return
            }
            let pageHeight = max((value as? NSNumber)?.doubleValue ?? 0, webView.bounds.height)
            let configuration = WKPDFConfiguration()
            configuration.rect = CGRect(x: 0, y: 0, width: max(webView.bounds.width, 1), height: pageHeight)
            webView.createPDF(configuration: configuration) { [weak self, weak webView] result in
                guard let self, let webView else { return }
                do {
                    let data = try result.get()
                    let directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent("NF-Markdown-PDF-Share", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let name = (fileName as NSString).deletingPathExtension
                        .components(separatedBy: CharacterSet(charactersIn: "/:\0"))
                        .joined(separator: "-")
                    let url = directory.appendingPathComponent(name.isEmpty ? "문서.pdf" : "\(name).pdf")
                    try data.write(to: url, options: .atomic)
                    let picker = NSSharingServicePicker(items: [url])
                    self.sharingPicker = picker
                    self.sharedPDFURL = url
                    picker.delegate = self
                    let topY = webView.isFlipped ? webView.bounds.minY + 20 : webView.bounds.maxY - 20
                    picker.show(relativeTo: NSRect(x: webView.bounds.maxX - 20, y: topY, width: 1, height: 1), of: webView, preferredEdge: .minY)
                    self.isSharing = false
                } catch {
                    self.showShareError(error)
                }
            }
        }
    }

    func sharingServicePicker(
        _ sharingServicePicker: NSSharingServicePicker,
        sharingServicesForItems items: [Any],
        proposedSharingServices proposedServices: [NSSharingService]
    ) -> [NSSharingService] {
        guard let url = sharedPDFURL else { return proposedServices }
        let icon = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "파일 저장하기")
            ?? NSImage(size: NSSize(width: 16, height: 16))
        let saveService = NSSharingService(title: "파일 저장하기", image: icon, alternateImage: nil) { [weak self] in
            self?.savePDF(url)
        }
        return [saveService] + proposedServices
    }

    private func savePDF(_ url: URL) {
        let panel = NSSavePanel()
        panel.title = "PDF 파일 저장"
        panel.prompt = "저장"
        panel.nameFieldStringValue = url.lastPathComponent
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            do {
                try Data(contentsOf: url).write(to: destination, options: .atomic)
            } catch {
                self?.showShareError(error)
            }
        }
    }

    private func showShareError(_ error: Error) {
        isSharing = false
        let alert = NSAlert()
        alert.messageText = "PDF 공유 파일을 만들지 못했습니다."
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}

struct MacMarkdownPreviewView: NSViewRepresentable {
    let markdown: String
    @ObservedObject var controller: MacMarkdownPreviewController

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isInspectable = false
        controller.webView = webView
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loadedMarkdown != markdown else { return }
        context.coordinator.loadedMarkdown = markdown
        controller.isReady = false

        guard let templateURL = Bundle.main.url(forResource: "MacMarkdownPreview", withExtension: "html"),
              let parserURL = Bundle.main.url(forResource: "MacMarkdownMarked", withExtension: "js"),
              let template = try? String(contentsOf: templateURL, encoding: .utf8),
              let parser = try? String(contentsOf: parserURL, encoding: .utf8) else {
            webView.loadHTMLString("<body style='background:#1b252f;color:white;font:16px system-ui;padding:24px'>Markdown 미리보기를 불러오지 못했습니다.</body>", baseURL: nil)
            return
        }

        let html = template
            .replacingOccurrences(of: "<!-- MARKED_LIBRARY -->", with: "<script>\(parser)</script>")
            .replacingOccurrences(of: "MARKDOWN_BASE64_PLACEHOLDER", with: Data(markdown.utf8).base64EncodedString())
        webView.loadHTMLString(html, baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let controller: MacMarkdownPreviewController
        var loadedMarkdown: String?
        private let isInteractiveHTML: Bool

        init(controller: MacMarkdownPreviewController, isInteractiveHTML: Bool = false) {
            self.controller = controller
            self.isInteractiveHTML = isInteractiveHTML
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            controller.isReady = true
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if url.scheme == "about" {
                decisionHandler(.allow)
                return
            }
            if !isInteractiveHTML, navigationAction.navigationType == .linkActivated,
               ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }
}

struct MacHTMLPreviewView: NSViewRepresentable {
    let data: Data
    let encodingName: String?
    let interactiveHTML: Bool
    let controller: MacMarkdownPreviewController

    static func matches(fileName: String, sourceURL: URL, mimeType: String) -> Bool {
        let extensions = ["html", "htm", "xhtml"]
        return extensions.contains((fileName as NSString).pathExtension.lowercased())
            || extensions.contains(sourceURL.pathExtension.lowercased())
            || ["text/html", "application/xhtml+xml"].contains(mimeType)
    }

    private var documentEncoding: String {
        if data.starts(with: [0xFF, 0xFE]) { return "UTF-16LE" }
        if data.starts(with: [0xFE, 0xFF]) { return "UTF-16BE" }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return "UTF-8" }
        if let encodingName { return encodingName }
        let head = String(decoding: data.prefix(1024), as: UTF8.self)
        if let meta = head.range(of: #"(?i)<meta\s[^>]*\bcharset\s*=\s*["']?[a-z\d._-]+"#, options: .regularExpression),
           let charset = head[meta].split(separator: "=").last {
            return charset.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'")))
        }
        return "UTF-8"
    }

    func makeCoordinator() -> MacMarkdownPreviewView.Coordinator {
        MacMarkdownPreviewView.Coordinator(controller: controller, isInteractiveHTML: interactiveHTML)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let interactiveDocument = interactiveHTML
            ? PortalInteractiveHTML.isolatedDocument(data: data, encoding: documentEncoding) : nil
        configuration.defaultWebpagePreferences.allowsContentJavaScript = interactiveDocument != nil
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isInspectable = false
        controller.webView = webView

        // The attachment uses a blank base URL and can only render embedded resources.
        let rules = #"[{"trigger":{"url-filter":"^[a-z][a-z0-9+.-]*://"},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "NFHTMLAttachment", encodedContentRuleList: rules) { [weak webView] list, _ in
            guard let webView else { return }
            guard let list else {
                webView.loadHTMLString("<p>HTML 미리보기를 준비하지 못했습니다.</p>", baseURL: nil)
                return
            }
            webView.configuration.userContentController.add(list)
            if let interactiveDocument {
                webView.loadHTMLString(interactiveDocument, baseURL: nil)
            } else {
                webView.load(data, mimeType: "text/html", characterEncodingName: documentEncoding, baseURL: URL(string: "about:blank")!)
            }
        }
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}
