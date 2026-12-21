import Combine
import CoreFoundation
import Foundation
import WebKit
#if os(macOS)
import AppKit
#endif

/// Own the chart editor across attachment viewer layout and fullscreen changes.
@MainActor
final class PortalChartWebSession: ObservableObject {
    private(set) var webView: WKWebView?
    private var requestedURL: URL?
    #if os(macOS)
    private let library = MacChartLibraryNavigation()
    #endif

    func view(for url: URL) -> WKWebView {
        if let webView, requestedURL == url { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        if url.path.hasPrefix("/markdown/files/") {
            configuration.userContentController.addScriptMessageHandler(
                PortalMarkdownFileDelivery(viewerURL: url), contentWorld: .page, name: "NFMarkdownFile"
            )
        }
        let view = WKWebView(frame: .zero, configuration: configuration)
        #if os(macOS)
        configuration.userContentController.addScriptMessageHandler(library.search, contentWorld: .page, name: PortalPDFLibrarySearch.bridgeName)
        view.navigationDelegate = library
        #endif
        requestedURL = url
        webView = view
        view.load(URLRequest(url: url))
        return view
    }

    func export(_ format: String, from url: URL) async throws -> (name: String, data: Data) {
        guard let webView, requestedURL == url else { throw Self.failure("NF 차트 연결이 닫혔습니다. 차트를 다시 열어 주세요.") }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(3))
        repeat {
            try Task.checkCancellation()
            guard self.webView === webView, requestedURL == url else {
                throw Self.failure("내보내는 중에 차트가 바뀌었습니다.")
            }
            if Self.matches(webView.url, chart: url) {
                let response = try await webView.callAsyncJavaScript(
                    """
                    const chart = document.querySelector('main[data-nf-chart-file]');
                    if (!chart || chart.dataset.nfChartFile !== sourceId || typeof window.__nfChartExport !== 'function') {
                        return {pending: true};
                    }
                    return await window.__nfChartExport(format, sourceId);
                    """,
                    arguments: ["format": format, "sourceId": url.lastPathComponent], in: nil, contentWorld: .page
                )
                try Task.checkCancellation()
                guard self.webView === webView, Self.matches(webView.url, chart: url),
                      let result = response as? [String: Any] else {
                    throw Self.failure("차트 내보내기 응답을 읽지 못했습니다.")
                }
                if result["pending"] as? Bool != true {
                    if let error = result["error"] as? String { throw Self.failure(error) }
                    guard let name = result["filename"] as? String, (name as NSString).pathExtension.lowercased() == format,
                          let base64 = result["base64"] as? String, let data = Data(base64Encoded: base64), !data.isEmpty else {
                        throw Self.failure("내보낼 파일을 생성하지 못했습니다.")
                    }
                    return (name, data)
                }
            } else if webView.url != nil && !webView.isLoading {
                throw Self.failure("이 창에서 내보낼 NF 차트를 확인하지 못했습니다. 차트를 다시 열어 주세요.")
            }
            try await Task.sleep(for: .milliseconds(100))
        } while clock.now < deadline
        throw Self.failure("차트 내보내기를 준비하지 못했습니다. 차트를 새로 열어 다시 시도해 주세요.")
    }

    func save(from url: URL) async -> Bool {
        guard let webView, requestedURL == url, Self.matches(webView.url, chart: url) else { return true }
        return (try? await webView.callAsyncJavaScript(
            "return typeof window.__nfChartSave !== 'function' || await window.__nfChartSave();",
            arguments: [:], in: nil, contentWorld: .page
        ) as? Bool) == true
    }

    #if os(macOS)
    func find(in url: URL) async throws {
        guard let webView, requestedURL == url, Self.matches(webView.url, chart: url) else {
            throw Self.failure("NF 차트를 불러온 뒤 다시 검색해 주세요.")
        }
        webView.window?.makeFirstResponder(webView)
        let opened = try await webView.callAsyncJavaScript(
            """
            const chart = document.querySelector('main[data-nf-chart-file]');
            if (chart?.dataset.nfChartFile !== sourceId) return false;
            const editor = Array.from(chart.querySelectorAll('[data-rich-editor="true"]'))
                .find(node => node.dataset.editorId === 'chart-file-' + sourceId);
            const table = Array.from(editor?.querySelectorAll('[data-rich-table="true"]') ?? [])
                .find(node => node.closest('[data-rich-editor]') === editor);
            if (!table) return false;
            editor.dispatchEvent(new CustomEvent('hlp-table-action', {detail: {action: 'search', table}}));
            return true;
            """,
            arguments: ["sourceId": url.lastPathComponent], in: nil, contentWorld: .page
        )
        try Task.checkCancellation()
        guard self.webView === webView, Self.matches(webView.url, chart: url), opened as? Bool == true else {
            throw Self.failure("검색할 NF 차트를 찾지 못했습니다. 차트 내용을 확인해 주세요.")
        }
    }
    #endif

    func hasPendingMarkdownChanges() async -> Bool {
        guard let webView, let requestedURL, Self.matches(webView.url, chart: requestedURL) else { return false }
        return (try? await webView.callAsyncJavaScript(
            "return window.__nfMarkdownHasUnsavedChanges?.() === true;",
            arguments: [:], in: nil, contentWorld: .page
        ) as? Bool) == true
    }

    private static func matches(_ loaded: URL?, chart: URL) -> Bool {
        guard let loaded, let actual = URLComponents(url: loaded, resolvingAgainstBaseURL: false),
              let expected = URLComponents(url: chart, resolvingAgainstBaseURL: false) else { return false }
        return actual.scheme == "https" && expected.scheme == actual.scheme && actual.host == expected.host
            && (actual.port ?? 443) == (expected.port ?? 443) && actual.user == nil && actual.password == nil
            && actual.percentEncodedPath == expected.percentEncodedPath
    }

    private static func failure(_ message: String) -> NSError {
        NSError(domain: "NF.ChartWebSession", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

enum PortalInteractiveHTML {
    // Keep page JavaScript disabled in static mode. Only our bundled UI runs
    // in the isolated client world, with no attachment data in the source.
    @MainActor
    static func installControls(in configuration: WKWebViewConfiguration) {
        guard let url = Bundle.main.url(forResource: "PortalHTMLControls", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8) else { return }
        configuration.userContentController.addUserScript(WKUserScript(
            source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient
        ))
    }

    static func isolatedDocument(data: Data, encoding: String) -> String? {
        let ianaEncoding = CFStringConvertIANACharSetNameToEncoding(encoding as CFString)
        guard ianaEncoding != kCFStringEncodingInvalidId,
              let html = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(ianaEncoding))) else { return nil }
        let policy = "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data:; font-src data:; media-src data:; base-uri 'none'; form-action 'none'"
        return """
            <!doctype html><meta http-equiv="Content-Security-Policy" content="\(policy)"><meta name="referrer" content="no-referrer">
            \(html)
            """
    }
}

enum PortalMarkdownEditorURL {
    enum Mode { case preview, edit, share }

    static func forArtifact(_ source: URL, origin: String, mode: Mode = .edit) -> URL? {
        guard let file = URLComponents(url: source, resolvingAgainstBaseURL: false),
              var portal = URLComponents(string: origin),
              file.scheme == portal.scheme, file.host == portal.host, file.port == portal.port,
              file.user == nil, file.password == nil,
              file.percentEncodedPath.range(of: #"^/api/artifacts/files/[A-Za-z0-9_-]{1,120}$"#, options: .regularExpression) != nil else { return nil }
        portal.path = "/markdown/files/" + source.lastPathComponent
        var query = [URLQueryItem(name: "embedded", value: "1"), URLQueryItem(name: "native", value: "1")]
        if mode == .edit { query.append(URLQueryItem(name: "edit", value: "1")) }
        if mode == .share { query.append(URLQueryItem(name: "share", value: "1")) }
        portal.queryItems = query
        return portal.url
    }
}

#if os(macOS)
@MainActor
final class PortalMarkdownFileDelivery: NSObject, WKScriptMessageHandlerWithReply {
    private let viewerURL: URL
    private var picker: NSSharingServicePicker?
    private var savePending = false

    private let markupPortal: Bool
    init(viewerURL: URL) { self.viewerURL = viewerURL; markupPortal = false }
    init(markupPortalOrigin: URL) { viewerURL = markupPortalOrigin; markupPortal = true }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let view = message.webView, let window = view.window, let current = view.url,
              current.scheme == "https", current.host == viewerURL.host,
              (current.port ?? 443) == (viewerURL.port ?? 443),
              markupPortal ? message.name == "NFMarkupFile" : current.path == viewerURL.path,
              message.frameInfo.securityOrigin.host == viewerURL.host,
              message.frameInfo.securityOrigin.protocol == "https",
              let body = message.body as? [String: Any], let name = body["name"] as? String,
              (4...150).contains(name.count), !name.contains("/"), !name.contains("\\"),
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              ["pdf", "md", "html"].contains((name as NSString).pathExtension),
              let encoded = body["base64"] as? String, encoded.utf8.count <= 11_184_812,
              let data = Data(base64Encoded: encoded), !data.isEmpty else {
            replyHandler(nil, "공유할 파일을 확인하지 못했습니다."); return
        }
        if body["share"] as? Bool == true {
            do {
                let base = FileManager.default.temporaryDirectory.appendingPathComponent("nf-markdown-share", isDirectory: true)
                let folder = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for old in (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.creationDateKey])) ?? [] {
                    if let created = try? old.resourceValues(forKeys: [.creationDateKey]).creationDate,
                       Date().timeIntervalSince(created) > 86_400 {
                        try? FileManager.default.removeItem(at: old)
                    }
                }
                let file = folder.appendingPathComponent(name)
                do { try data.write(to: file, options: .atomic) }
                catch { try? FileManager.default.removeItem(at: folder); throw error }
                let picker = NSSharingServicePicker(items: [file])
                self.picker = picker
                picker.show(relativeTo: NSRect(x: view.bounds.maxX - 20, y: view.bounds.midY, width: 1, height: 1), of: view, preferredEdge: .minY)
                replyHandler(["saved": true], nil)
            } catch { replyHandler(["error": "공유 파일을 준비하지 못했습니다."], nil) }
        } else {
            guard !savePending else { replyHandler(["error": "파일 저장을 먼저 완료해 주세요."], nil); return }
            savePending = true
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            panel.beginSheetModal(for: window) { [weak self] result in
                self?.savePending = false
                guard result == .OK, let url = panel.url else { replyHandler(["saved": false], nil); return }
                do { try data.write(to: url, options: .atomic); replyHandler(["saved": true], nil) }
                catch { replyHandler(["error": "파일을 저장하지 못했습니다."], nil) }
            }
        }
    }
}
#endif
