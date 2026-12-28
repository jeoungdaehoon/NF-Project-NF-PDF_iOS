import CryptoKit
import Foundation
import WebKit

/// Keeps the portal's existing editor mounted while the WebView hosts the annotation layer.
@MainActor
final class LiveDetailPDF: NSObject, WKScriptMessageHandlerWithReply {
    static let bridgeName = "NFAppleLiveDetailPDF"
    private static let maximumBytes = 64 * 1024 * 1024

    private struct Session {
        let token: String
        let origin: URL
        let file: URL
        let account: String
        let document: String
        var revision: String
    }

    private var pending: Task<Void, Never>?
    private var session: Session?
    private weak var nativeWebView: WKWebView?
    private var nativeZoom = NativeZoomQueue()

    var requestedNativeZoom: Double? { nativeZoom.requested }

    struct NativeZoomQueue {
        private var inFlight: Double?
        private var waiting: Double?

        var requested: Double? { waiting ?? inFlight }

        mutating func enqueue(_ factor: Double) -> Double? {
            guard factor.isFinite else { return nil }
            let bounded = min(10, max(0.1, factor))
            if let inFlight {
                waiting = bounded == inFlight ? nil : bounded
                return nil
            }
            inFlight = bounded
            return bounded
        }

        mutating func complete() -> Double? {
            inFlight = waiting
            waiting = nil
            return inFlight
        }
    }

    struct NativeViewport: Decodable, Equatable {
        let x, y, width, height: Double
        let scrollX, scrollY, scale, zoom, pageZoom: Double
        let contentWidth, contentHeight: Double
    }

    var syncData: ((URL,Data) throws -> Data)?
    var applySync: ((URL,Data,Data) throws -> Data)?
    private weak var syncView: WKWebView?
    private var upload: Task<Void,Never>?
    var backgroundTiles: ((URL, Data) throws -> [[String: Any]])?
    var openNativeEditor: ((URL, Data) throws -> Void)?
    var updateNativeViewport: ((NativeViewport) -> Void)?
    var reportNativeError: ((String) -> Void)?
    var prepareNativeClose: (() async -> Bool)?
    var closeNativeEditor: (() -> Void)?

    func nativeCommand(_ command: String, x: Double = 0, y: Double = 0) {
        guard let session, let webView = nativeWebView else { return }
        if command == "zoom" {
            if let factor = nativeZoom.enqueue(x) { sendNativeZoom(factor, session: session.token, webView: webView) }
            return
        }
        webView.callAsyncJavaScript(
            "return await window.__nfAppleLiveDetailPDF?.nativeCommand(token, command, x, y);",
            arguments: ["token": session.token, "command": command, "x": x, "y": y],
            in: nil, in: .page, completionHandler: nil
        )
    }

    private func sendNativeZoom(_ factor: Double, session token: String, webView: WKWebView) {
        webView.callAsyncJavaScript(
            "return await window.__nfAppleLiveDetailPDF?.nativeCommand(token, 'zoom', factor, 0);",
            arguments: ["token": token, "factor": factor], in: nil, in: .page
        ) { [weak self, weak webView] _ in
            guard let self, let webView, self.session?.token == token else { return }
            if let next = self.nativeZoom.complete() {
                self.sendNativeZoom(next, session: token, webView: webView)
            }
        }
    }

    @discardableResult
    func intercept(_ action: WKNavigationAction, webView: WKWebView, origin: URL) -> Bool {
        guard action.sourceFrame.isMainFrame, let source = action.sourceFrame.request.url, let pageURL = webView.url,
              Self.isSameOrigin(source, origin), Self.isSameOrigin(pageURL, origin),
              let requestURL = action.request.url,
              var components = URLComponents(url: requestURL, resolvingAgainstBaseURL: false) else { return false }

        // Resolve the saved document key without allowing a preview to start an editing session.
        let preview = requestURL.path.hasPrefix("/api/detail-pdf/") && requestURL.lastPathComponent == "markup-preview"
        if preview {
            components.percentEncodedPath = String(components.percentEncodedPath.dropLast("markup-preview".count)) + "detail.pdf"
        }
        guard let url = components.url, DetailPDFWorkspace.matches(url, origin: origin),
              components.queryItems?.contains(.init(name: "download", value: "0")) == true else { return preview }
        let background = components.queryItems?.first(where: { $0.name == "markupBackground" })?.value
        if preview && background == nil { return true }
        if let background, UUID(uuidString: background) == nil { return true }

        let parts = url.pathComponents
        guard parts.count == 6, parts[1] == "api", parts[2] == "detail-pdf",
              parts[4].range(of: #"^[a-zA-Z0-9_-]{1,120}$"#, options: .regularExpression) != nil else { return false }
        let noteID = parts[3] == "note" && pageURL.path == "/custom/" + parts[4] ? parts[4] : nil

        pending?.cancel()
        pending = Task { [weak self, weak webView] in
            guard let self, let webView else { return }
            do {
                let account = try await webView.callAsyncJavaScript("""
                    const response = await fetch('/api/auth/session', { cache: 'no-store', redirect: 'error' });
                    if (!response.ok) return null;
                    return (await response.json()).user?.id ?? null;
                    """, arguments: [:], in: nil, contentWorld: .page)
                try Task.checkCancellation()
                guard let account = account as? String, !account.isEmpty, webView.url == pageURL else {
                    throw URLError(.userAuthenticationRequired)
                }
                try await open(webView: webView, origin: origin, pageURL: pageURL, document: url.path, noteID: noteID, account: account, background: background)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, webView.url == pageURL else { return }
                if let background {
                    _ = try? await webView.callAsyncJavaScript(
                        "window.dispatchEvent(new CustomEvent('nf-markup-background',{detail:{request,error:true}}));",
                        arguments: ["request": background], in: nil, contentWorld: .page)
                    return
                }
                _ = try? await webView.callAsyncJavaScript(
                    "alert(message);", arguments: ["message": "마크업을 활성화하지 못했습니다. 문서와 로그인 상태를 확인해 주세요."],
                    in: nil, contentWorld: .page
                )
            }
        }
        return true
    }

    func reset() {
        pending?.cancel()
        pending = nil
        session = nil
        nativeWebView = nil
        nativeZoom = NativeZoomQueue()
        closeNativeEditor?()
    }

    private func open(webView: WKWebView, origin: URL, pageURL: URL, document: String, noteID: String?, account: String, background: String?) async throws {
        guard let resource = Bundle.main.url(forResource: "apple-live-detail-pdf", withExtension: "js") else {
            throw CocoaError(.fileNoSuchFile)
        }
        // A switch within the same WebView must finish saving the previous annotations first.
        let closed = try await webView.callAsyncJavaScript(
            "return window.__nfAppleLiveDetailPDF ? await window.__nfAppleLiveDetailPDF.close(false) : true;",
            arguments: [:], in: nil, contentWorld: .page
        )
        try Task.checkCancellation()
        guard closed as? Bool == true, webView.url == pageURL else { return }

        let directory = URL.applicationSupportDirectory.appendingPathComponent("NF/LiveDetailPDF", isDirectory: true)
        let key = Self.digest(Data("\(origin.absoluteString)\n\(account)\n\(document)".utf8))
        let file = directory.appendingPathComponent(key).appendingPathExtension("json")
        let local = try Self.savedData(at: file)
        let saved: Data
        do {
            saved = try await exchange(webView,file:file,account:account,document:document,saved:local,pull:true)
        } catch {
            try Task.checkCancellation()
            guard webView.url == pageURL else { return }
            saved = try Self.savedData(at:file)
            _ = try? await webView.callAsyncJavaScript("window.nfMarkupSync?.notice(); return true;",
                arguments:[:], in:nil, contentWorld:.page)
        }
        try Task.checkCancellation()
        guard webView.url == pageURL else { return }
        if let background {
            let native = file.deletingPathExtension().appendingPathExtension("native")
            let tiles = try backgroundTiles?(native, saved) ?? []
            let script = try String(contentsOf: resource, encoding: .utf8)
            let sent = try await webView.callAsyncJavaScript(
                "return (\(script))(request, noteID, previous, nativeEditor, pageZoom, documentPath, tiles);",
                arguments: ["request": background, "noteID": noteID.map { $0 as Any } ?? NSNull(),
                            "previous": String(decoding: saved, as: UTF8.self), "nativeEditor": backgroundTiles != nil,
                            "pageZoom": webView.pageZoom, "documentPath": document, "tiles": tiles], in: nil, contentWorld: .page)
            guard sent as? Bool == true else { throw CocoaError(.fileReadUnknown) }
            return
        }
        let token = UUID().uuidString
        let revision = Self.digest(saved)
        session = Session(token: token, origin: origin, file: file, account: account, document: document, revision: revision)
        syncView = webView
        nativeZoom = NativeZoomQueue()
        nativeWebView = openNativeEditor == nil ? nil : webView
        do {
            let script = try String(contentsOf: resource, encoding: .utf8)
            try openNativeEditor?(file.deletingPathExtension().appendingPathExtension("native"), saved)
            let opened = try await webView.callAsyncJavaScript(
                "return (\(script))(token, noteID, previous, useNativeEditor, pageZoom, documentPath);",
                arguments: ["token": token, "noteID": noteID.map { $0 as Any } ?? NSNull(),
                            "previous": String(decoding: saved, as: UTF8.self),
                            "useNativeEditor": openNativeEditor != nil, "pageZoom": webView.pageZoom, "documentPath": document],
                in: nil, contentWorld: .page
            )
            guard opened as? Bool == true else { throw CocoaError(.fileReadUnknown) }
        } catch {
            if session?.token == token {
                session = nil
                nativeWebView = nil
                nativeZoom = NativeZoomQueue()
                closeNativeEditor?()
            }
            throw error
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let frameURL = message.frameInfo.request.url,
              let currentURL = message.webView?.url, let body = message.body as? [String: Any], var current = session,
              Self.isSameOrigin(frameURL, current.origin), Self.isSameOrigin(currentURL, current.origin),
              body["token"] as? String == current.token else {
            replyHandler(nil, "PDFView 세션이 종료되었습니다.")
            return
        }
        if body["closed"] as? Bool == true {
            upload?.cancel()
            Task { @MainActor in
                await uploadNow()
                if session?.token == current.token {
                    session = nil
                    nativeWebView = nil
                    syncView = nil
                    nativeZoom = NativeZoomQueue()
                    closeNativeEditor?()
                }
                replyHandler(true,nil)
            }
            return
        }
        if nativeWebView === message.webView, body["prepareNativeClose"] as? Bool == true {
            Task { @MainActor in replyHandler(await prepareNativeClose?() ?? true, nil) }
            return
        }
        if nativeWebView === message.webView, let error = body["nativeError"] as? String, !error.isEmpty {
            reportNativeError?(String(error.prefix(240)))
            replyHandler(true, nil)
            return
        }
        if nativeWebView === message.webView, let raw = body["viewport"] as? String {
            guard raw.utf8.count < 2048,
                  let viewport = try? JSONDecoder().decode(NativeViewport.self, from: Data(raw.utf8)),
                  (0.05...25).contains(viewport.scale), (0.25...5).contains(viewport.pageZoom),
                  (0.1...10).contains(viewport.zoom),
                  [viewport.x, viewport.y, viewport.width, viewport.height, viewport.scrollX, viewport.scrollY,
                   viewport.contentWidth, viewport.contentHeight].allSatisfy({ abs($0) < 10_000_000 }),
                  viewport.width > 0, viewport.height > 0, viewport.contentWidth > 0, viewport.contentHeight > 0 else {
                replyHandler(nil, "상세페이지 영역을 확인하지 못했습니다.")
                return
            }
            updateNativeViewport?(viewport)
            replyHandler(true, nil)
            return
        }
        if let title = body["createNote"] as? String {
            let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.utf16.count <= 40 else {
                replyHandler(nil, "새 문서 제목은 40자 이내로 입력해 주세요.")
                return
            }
            Task { @MainActor in
                do {
                    let url = try await PDFPageCreation().create(title, origin: current.origin)
                    guard let href = PDFPageLink.href(for: url, origin: current.origin) else {
                        throw URLError(.badServerResponse)
                    }
                    replyHandler(href, nil)
                } catch {
                    replyHandler(nil, error.localizedDescription)
                }
            }
            return
        }
        guard let raw = body["annotations"] as? String, raw.utf8.count <= Self.maximumBytes,
              let data = raw.data(using: .utf8) else {
            replyHandler(nil, "주석 저장 용량을 초과했습니다.")
            return
        }
        do {
            let value = try JSONSerialization.jsonObject(with: data)
            guard value is [Any] || (value as? [String: Any])?["annotations"] is [Any] else {
                replyHandler(nil, "주석 형식이 올바르지 않습니다.")
                return
            }
            let previousRevision = Self.digest(try Self.savedData(at: current.file))
            let digest = Self.digest(data)
            if digest != previousRevision {
                guard current.revision == previousRevision else {
                    replyHandler(nil, "다른 창에서 이 문서의 주석을 수정했습니다.")
                    return
                }
                var directory = current.file.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? directory.setResourceValues(values)
                try data.write(to: current.file, options: .atomic)
            }
            current.revision = digest
            session = current
            if syncData == nil { scheduleUpload() }
            replyHandler(true, nil)
        } catch {
            replyHandler(nil, "주석을 기기에 저장하지 못했습니다.")
        }
    }

    // Exchange with the authenticated, same-origin portal. If offline, the
    // on-device copy remains authoritative for unsent changes on the next open.
    private func exchange(_ webView: WKWebView, file: URL, account: String, document: String,
                          saved: Data, pull: Bool) async throws -> Data {
        let native = file.deletingPathExtension().appendingPathExtension("native")
        let manifest = native.appendingPathComponent("edits.plist")
        let previous = pull ? try? Data(contentsOf:manifest) : nil
        let payload = try syncData?(native,saved) ?? saved
        let platform = syncData == nil ? "ios" : "mac"
        let page = webView.url
        let result = try await webView.callAsyncJavaScript(
            "return await window.nfMarkupSync?.exchange({user,path,platform,payload,pull,fresh}) || '';",
            arguments:["user":account,"path":document,"platform":platform,"payload":String(decoding:payload,as:UTF8.self),
                       "pull":pull,"fresh":pull && previous == nil && !FileManager.default.fileExists(atPath:file.path)],
            in:nil,contentWorld:.page)
        try Task.checkCancellation()
        guard pull, page == webView.url, let raw = result as? String, !raw.isEmpty else { return saved }
        let response = Data(raw.utf8)
        guard var obj = try JSONSerialization.jsonObject(with:response) as? [String:Any],
              let token = obj.removeValue(forKey:"token") as? String,
              obj["annotations"] is [Any], try Self.savedData(at:file) == saved,
              previous == (try? Data(contentsOf:manifest)) else { throw CocoaError(.fileReadUnknown) }
        obj.removeValue(forKey:"keep")
        let merged = try applySync?(native,saved,response) ?? JSONSerialization.data(withJSONObject:obj)
        guard merged.count <= Self.maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        let folder = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let backup = file.appendingPathExtension("before-sync")
        if FileManager.default.fileExists(atPath:file.path) && !FileManager.default.fileExists(atPath:backup.path) {
            try FileManager.default.copyItem(at:file,to:backup)
        }
        try merged.write(to:file,options:.atomic)
        let applied = try syncData?(native,merged) ?? merged
        _ = try? await webView.callAsyncJavaScript("await window.nfMarkupSync?.confirm(token,applied);return true;",
                        arguments:["token":token,"applied":String(decoding:applied,as:UTF8.self)],in:nil,contentWorld:.page)
        return merged
    }

    func scheduleUpload() {
        upload?.cancel()
        upload = Task { [weak self] in
            try? await Task.sleep(nanoseconds:600_000_000)
            if !Task.isCancelled { await self?.uploadNow() }
        }
    }

    private func uploadNow() async {
        guard let s = session, let view = syncView, let url = view.url,
              Self.isSameOrigin(url,s.origin), let saved = try? Self.savedData(at:s.file) else { return }
        _ = try? await exchange(view,file:s.file,account:s.account,document:s.document,saved:saved,pull:false)
    }
    private static func savedData(at url: URL) throws -> Data {
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
            return data
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return Data()
        }
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme == rhs.scheme && lhs.host == rhs.host && lhs.port == rhs.port &&
            lhs.user == nil && lhs.password == nil
    }
}
