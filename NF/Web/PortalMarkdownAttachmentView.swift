import Combine
import SwiftUI
import UIKit
import WebKit

enum PortalMarkdownAttachment {
    static func isMarkdownFileName(_ name: String) -> Bool {
        ["md", "markdown", "mdown"].contains((name as NSString).pathExtension.lowercased())
    }

    static func isMarkdown(_ response: URLResponse) -> Bool {
        let mimeType = response.mimeType?.lowercased() ?? ""
        return ["text/markdown", "text/x-markdown"].contains(mimeType)
            || isMarkdownFileName(response.suggestedFilename ?? "")
    }

    static func decode(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16)
    }
}

nonisolated enum PortalTextAttachment: Equatable {
    case markdown(String)
    case html(Data, encoding: String)

    var isHTML: Bool {
        if case .html = self { return true }
        return false
    }

    static func isHTMLFileName(_ name: String) -> Bool {
        ["html", "htm", "xhtml"].contains((name as NSString).pathExtension.lowercased())
    }

    static func isHTML(_ response: URLResponse, for source: URL) -> Bool {
        guard let url = response.url, url.scheme == source.scheme, url.host == source.host,
              url.port == source.port, url.path == source.path else { return false }
        return ["text/html", "application/xhtml+xml"].contains(response.mimeType?.lowercased() ?? "")
            || isHTMLFileName(response.suggestedFilename ?? "")
            || isHTMLFileName(source.lastPathComponent)
    }

    static func html(_ data: Data, response: URLResponse) -> Self {
        let encoding: String
        if data.starts(with: [0xFF, 0xFE]) { encoding = "UTF-16LE" }
        else if data.starts(with: [0xFE, 0xFF]) { encoding = "UTF-16BE" }
        else if data.starts(with: [0xEF, 0xBB, 0xBF]) { encoding = "UTF-8" }
        else if let declared = response.textEncodingName { encoding = declared }
        else {
            let head = String(decoding: data.prefix(1024), as: UTF8.self)
            let charset = head.range(of: #"(?i)<meta\s[^>]*\bcharset\s*=\s*["']?[a-z\d._-]+"#, options: .regularExpression)
                .flatMap { head[$0].split(separator: "=").last }
            encoding = charset?.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'"))) ?? "UTF-8"
        }
        return .html(data, encoding: encoding)
    }
}

@MainActor
final class PortalMarkdownPreviewController: ObservableObject {
    @Published var isReady = false
    @Published var searchHasMatch: Bool?
    weak var webView: WKWebView?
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
}

struct PortalMarkdownAttachmentView: View {
    let document: PortalTextAttachment
    let title: String
    let source: URL
    let onClose: () -> Void
    @State private var editorURL: URL?
    @State private var confirmsDiscard = false
    @StateObject private var editorSession = PortalChartWebSession()
    @StateObject private var controller = PortalMarkdownPreviewController()
    @State private var shareItem: PortalPDFShareItem?
    @State private var shareError: String?
    @State private var isSharing = false
    @State private var searchQuery = ""
    @State private var interactiveHTML = false
    @AppStorage("nf.pdf.editor.fullscreen.mode.enabled") private var isAttachmentFullscreen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(document: PortalTextAttachment, title: String, source: URL, onClose: @escaping () -> Void) {
        self.document = document
        self.title = title
        self.source = source
        self.onClose = onClose
        if case let .html(data, _) = document, data.range(of: Data(#"data-nf-meeting="2""#.utf8)) != nil {
            _editorURL = State(initialValue: PortalMarkdownEditorURL.forArtifact(source, origin: PortalConfig.portalOrigin, mode: .preview))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    guard editorURL != nil else { onClose(); return }
                    Task {
                        if await editorSession.hasPendingMarkdownChanges() { confirmsDiscard = true }
                        else { onClose() }
                    }
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 38, height: 42)
                }
                .accessibilityLabel("첨부 미리보기 닫기")
                Spacer(minLength: 0)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if editorURL == nil {
                    Menu {
                        if document.isHTML {
                            Toggle(isOn: $interactiveHTML) {
                                Label("HTML 문서 동작", systemImage: "cursorarrow.click")
                            }
                            Button {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                                    isAttachmentFullscreen.toggle()
                                }
                            } label: {
                                Label(isAttachmentFullscreen ? "전체화면 종료" : "전체화면 보기",
                                      systemImage: isAttachmentFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            }
                        }
                        if let url = PortalMarkdownEditorURL.forArtifact(source, origin: PortalConfig.portalOrigin) {
                            Button { editorURL = url } label: { Label("블록 편집", systemImage: "pencil") }
                        }
                        if let url = PortalMarkdownEditorURL.forArtifact(source, origin: PortalConfig.portalOrigin, mode: .preview) {
                            Button { editorURL = url } label: { Label("문서 테마", systemImage: "paintpalette") }
                        }
                        if case .html(let data, _) = document {
                            Button { exportOriginal(data, share: true) } label: {
                                Label("공유하기", systemImage: "square.and.arrow.up")
                            }
                            .disabled(!controller.isReady || isSharing)
                        } else if let url = PortalMarkdownEditorURL.forArtifact(source, origin: PortalConfig.portalOrigin, mode: .share) {
                            Button { editorURL = url } label: { Label("공유하기", systemImage: "square.and.arrow.up") }
                        }
                        Button(action: shareRenderedPDF) {
                            Label("PDF 외부 공유하기", systemImage: "square.and.arrow.up")
                        }
                        .disabled(!controller.isReady || isSharing)
                        if case .html(let data, _) = document {
                            Button { exportOriginal(data, share: true) } label: {
                                Label("다른 앱에서 열기", systemImage: "arrow.up.right.square")
                            }
                            .disabled(!controller.isReady || isSharing)
                            Button { exportOriginal(data, share: false) } label: {
                                Label("원본 파일 저장", systemImage: "arrow.down.to.line")
                            }
                            .disabled(!controller.isReady || isSharing)
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 38, height: 42)
                    }
                    .accessibilityLabel(document.isHTML ? "HTML 더보기" : "Markdown 더보기")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .background(Color(red: 0.11, green: 0.15, blue: 0.19))

            if let editorURL {
                PortalAttachmentEditorWebView(url: editorURL, session: editorSession)
                    .id(editorURL)
            } else {
                searchBar
                PortalMarkdownWebView(document: document, interactiveHTML: interactiveHTML, controller: controller)
                    .id(document.isHTML ? (interactiveHTML ? "interactive" : "html") : "markdown")
            }
        }
        .background(Color(red: 0.11, green: 0.15, blue: 0.19))
        .alert("저장하지 않은 블록 편집 내용을 닫을까요?", isPresented: $confirmsDiscard) {
            Button("계속 편집", role: .cancel) {}
            Button("닫기", role: .destructive, action: onClose)
        }
        .sheet(item: $shareItem) { item in
            PortalPDFActivityView(fileURL: item.fileURL)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("공유 파일을 만들지 못했습니다.", isPresented: Binding(
            get: { shareError != nil },
            set: { if !$0 { shareError = nil } }
        )) {
            Button("확인", role: .cancel) { shareError = nil }
        } message: {
            Text(shareError ?? "다시 시도해 주세요.")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.gray)
            TextField("문구 검색", text: $searchQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { controller.find(searchQuery) }
                .onChange(of: searchQuery) { _, query in controller.find(query) }
                .onChange(of: controller.isReady) { _, ready in
                    if ready { controller.find(searchQuery) }
                }
            if controller.searchHasMatch == false, !searchQuery.isEmpty {
                Text("결과 없음").font(.caption).foregroundStyle(.gray)
            }
            Button {
                controller.find(searchQuery, backwards: true)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(searchQuery.isEmpty || !controller.isReady)
            .accessibilityLabel("이전 검색 결과")
            Button {
                controller.find(searchQuery)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(searchQuery.isEmpty || !controller.isReady)
            .accessibilityLabel("다음 검색 결과")
            Button {
                searchQuery = ""
                controller.find("")
            } label: {
                Image(systemName: "xmark")
            }
            .disabled(searchQuery.isEmpty)
            .accessibilityLabel("검색 닫기")
        }
        .font(.subheadline)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color(red: 0.11, green: 0.15, blue: 0.19))
    }

    private func shareRenderedPDF() {
        guard controller.isReady, !isSharing, let webView = controller.webView else { return }
        isSharing = true
        let configuration = WKPDFConfiguration()
        let contentSize = webView.scrollView.contentSize
        configuration.rect = CGRect(
            x: 0, y: 0,
            width: max(max(contentSize.width, webView.bounds.width), 1),
            height: max(max(contentSize.height, webView.bounds.height), 1)
        )
        webView.createPDF(configuration: configuration) { result in
            DispatchQueue.main.async {
                do {
                    let data = try result.get()
                    let baseName = (title as NSString).deletingPathExtension
                    try prepareShare(data, name: "\(baseName.isEmpty ? "문서" : baseName).pdf")
                } catch {
                    shareError = error.localizedDescription
                }
                isSharing = false
            }
        }
    }

    private func prepareShare(_ data: Data, name: String) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("NF-Markdown-PDF-Share", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name.components(separatedBy: CharacterSet(charactersIn: "/:\0")).joined(separator: "-"))
        try data.write(to: url, options: .atomic)
        shareItem = PortalPDFShareItem(fileURL: url)
    }

    private func exportOriginal(_ data: Data, share: Bool) {
        guard !isSharing, let webView = controller.webView else { return }
        let name = PortalTextAttachment.isHTMLFileName(title) ? title : "문서.html"
        let safeName = name.components(separatedBy: .controlCharacters.union(CharacterSet(charactersIn: "/\\:"))).joined(separator: "-")
        isSharing = true
        Task {
            defer { isSharing = false }
            do {
                _ = try await PortalGeneratedReportExporter.shared.export(
                    name: safeName, data: data, share: share, webView: webView
                )
            } catch { shareError = error.localizedDescription }
        }
    }
}

private struct PortalMarkdownWebView: UIViewRepresentable {
    let document: PortalTextAttachment
    let interactiveHTML: Bool
    @ObservedObject var controller: PortalMarkdownPreviewController

    private var interactiveDocument: String? {
        guard interactiveHTML, case .html(let data, let encoding) = document else { return nil }
        return PortalInteractiveHTML.isolatedDocument(data: data, encoding: encoding)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, isInteractiveHTML: interactiveHTML && document.isHTML)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = !document.isHTML || interactiveDocument != nil
        if document.isHTML {
            configuration.websiteDataStore = .nonPersistent()
            PortalInteractiveHTML.installControls(in: configuration)
        }
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.11, green: 0.15, blue: 0.19, alpha: 1)
        controller.webView = webView
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.loadedDocument != document else { return }
        coordinator.loadedDocument = document
        controller.isReady = false

        switch document {
        case .html(let data, let encoding):
            // Match the Mac viewer's isolation for uploaded HTML.
            let rules = #"[{"trigger":{"url-filter":"^[a-z][a-z0-9+.-]*://"},"action":{"type":"block"}}]"#
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "NFHTMLAttachment", encodedContentRuleList: rules) { [weak webView, weak coordinator] list, _ in
                guard let webView, let coordinator, coordinator.loadedDocument == .html(data, encoding: encoding) else { return }
                guard let list else {
                    webView.loadHTMLString("<p>HTML 미리보기를 준비하지 못했습니다.</p>", baseURL: nil)
                    return
                }
                webView.configuration.userContentController.removeAllContentRuleLists()
                webView.configuration.userContentController.add(list)
                if let interactiveDocument {
                    webView.loadHTMLString(interactiveDocument, baseURL: nil)
                } else {
                    webView.load(data, mimeType: "text/html", characterEncodingName: encoding, baseURL: URL(string: "about:blank")!)
                }
            }
        case .markdown(let markdown):
            loadMarkdown(markdown, in: webView)
        }
    }

    private func loadMarkdown(_ markdown: String, in webView: WKWebView) {
        guard let templateURL = Bundle.main.url(forResource: "PortalMarkdownPreview", withExtension: "html"),
              let parserURL = Bundle.main.url(forResource: "PortalMarkdownMarked", withExtension: "js"),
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
        let controller: PortalMarkdownPreviewController
        var loadedDocument: PortalTextAttachment?
        private let isInteractiveHTML: Bool

        init(controller: PortalMarkdownPreviewController, isInteractiveHTML: Bool) {
            self.controller = controller
            self.isInteractiveHTML = isInteractiveHTML
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if controller.webView === webView { controller.isReady = true }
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
            if !isInteractiveHTML, navigationAction.navigationType == .linkActivated, navigationAction.sourceFrame.isMainFrame,
               ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") {
                UIApplication.shared.open(url)
            }
            decisionHandler(.cancel)
        }
    }
}
