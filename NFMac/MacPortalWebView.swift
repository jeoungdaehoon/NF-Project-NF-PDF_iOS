import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

private final class MacPortalCommandWebView: WKWebView {
    var isActivePane = false
    var onPaneFocus: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        onPaneFocus?()
        return true
    }

    private var ownsWebShortcut: Bool {
        guard let window else { return false }
        if let responder = window.firstResponder as? NSView {
            return responder.isDescendant(of: self)
        }
        return isActivePane && (window.firstResponder == nil || window.firstResponder === window)
    }

    private func forwardChartShortcut(_ event: NSEvent, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard modifiers.contains([.command, .control]), ownsWebShortcut else { return false }
        let option = modifiers.contains(.option)
        let shift = modifiers.contains(.shift)
        let key: String
        let code: String
        switch (option, shift, event.keyCode) {
        case (false, false, 4): (key, code) = ("h", "KeyH")
        case (false, false, 14): (key, code) = ("e", "KeyE")
        case (false, true, 47): (key, code) = (">", "Period")
        case (false, false, 126): (key, code) = ("ArrowUp", "ArrowUp")
        case (false, false, 125): (key, code) = ("ArrowDown", "ArrowDown")
        case (false, false, 123): (key, code) = ("ArrowLeft", "ArrowLeft")
        case (false, false, 124): (key, code) = ("ArrowRight", "ArrowRight")
        case (false, false, 31): (key, code) = ("o", "KeyO")
        case (true, true, 24): (key, code) = ("+", "Equal")
        case (true, _, 69): (key, code) = ("+", "NumpadAdd")
        case (true, false, 2): (key, code) = ("d", "KeyD")
        case (true, false, 17): (key, code) = ("t", "KeyT")
        case (true, true, 50): (key, code) = ("~", "Backquote")
        case (false, false, 33): (key, code) = ("[", "BracketLeft")
        case (_, false, 42): (key, code) = ("₩", "Backslash")
        case (_, false, 93): (key, code) = ("₩", "IntlYen")
        case (true, true, 43): (key, code) = ("<", "Comma")
        case (true, false, 8): (key, code) = ("c", "KeyC")
        case (true, false, 3): (key, code) = ("f", "KeyF")
        default: return false
        }
        evaluateJavaScript("""
        (document.activeElement ?? document.body).dispatchEvent(new KeyboardEvent('keydown', {
            key: '\(key)', code: '\(code)', metaKey: true, ctrlKey: true,
            altKey: \(option), shiftKey: \(shift), repeat: \(event.isARepeat),
            bubbles: true, cancelable: true
        }))
        """, completionHandler: nil)
        return true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if forwardChartShortcut(event, modifiers: modifiers) { return true }
        let key = event.charactersIgnoringModifiers?.lowercased()
        let command = modifiers.contains(.command)
        let control = modifiers.contains(.control)
        let shift = modifiers.contains(.shift)
        let nonLatin = key?.unicodeScalars.contains { !$0.isASCII } == true
        let find = key == "f" || (nonLatin && event.keyCode == 3)
        let next = key == "g" || (nonLatin && event.keyCode == 5)
        if command != control, !modifiers.contains(.option), (find && !shift) || next {
            guard ownsWebShortcut else { return false }
            if find && event.isARepeat { return true }
            // The active document owns both the query and the match index.
            evaluateJavaScript("""
            (() => {
                const target = document.activeElement ?? document.body ?? window;
                const unhandled = target.dispatchEvent(new KeyboardEvent('keydown', {
                    key: '\(next ? "g" : "f")', code: '\(next ? "KeyG" : "KeyF")',
                    metaKey: \(command), ctrlKey: \(control), shiftKey: \(shift), repeat: \(event.isARepeat),
                    bubbles: true, cancelable: true
                }));
                // Older portal pages already support Enter in the document find field.
                if (\(next) && unhandled && target.matches?.('[data-project-search-find-bar] input')) {
                    target.dispatchEvent(new KeyboardEvent('keydown', {
                        key: 'Enter', code: 'Enter', shiftKey: \(shift), bubbles: true, cancelable: true
                    }));
                }
            })()
            """, completionHandler: nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct MacPortalWebView: NSViewRepresentable {
    static let hideEditingAssistantBarScript = """
    if (!document.getElementById('nf-mac-editing-assistant-style')) {
        const style = document.createElement('style');
        style.id = 'nf-mac-editing-assistant-style';
        style.textContent = `
            html { --mobile-assistant-reserve: 0px !important; }
            [data-mobile-keyboard-bar] { display: none !important; }
            html[data-pdf-volume-popup="true"] body:has(.pdf-free-note-workspace) [data-linked-document-body] { padding-inline-start: 60px !important; }
        `;
        document.head.appendChild(style);
    }
    """

    @ObservedObject var model: MacPortalBrowserModel
    @ObservedObject var preferences: MacPortalPreferences
    let isActivePane: Bool
    let onFocus: () -> Void
    let onSidebarNavigate: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            model: model,
            preferences: preferences,
            onFocus: onFocus,
            onSidebarNavigate: onSidebarNavigate
        )
    }

    func makeNSView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        model.livePDFSurface.bridge = context.coordinator.liveDetailPDF
        controller.addScriptMessageHandler(context.coordinator.liveDetailPDF, contentWorld: .page, name: LiveDetailPDF.bridgeName)
        if let origin = URL(string: MacPortalConfig.origin) {
            controller.addScriptMessageHandler(PortalMarkdownFileDelivery(markupPortalOrigin: origin),
                contentWorld: .page, name: "NFMarkupFile")
        }
        controller.addScriptMessageHandler(context.coordinator.pdfLibrarySearch, contentWorld: .page, name: PortalPDFLibrarySearch.bridgeName)
        controller.addUserScript(WKUserScript(source: Self.slideConfigurationScript(model.slideRoutingConfiguration),
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(
            source: Self.bootstrapScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        controller.add(context.coordinator, name: "NFMeeting")
        controller.add(context.coordinator, name: "NFPortalMacNavigation")
        controller.add(context.coordinator, name: "NFPortalMacDeletedTabs")
        controller.add(context.coordinator, name: "NFPortalIOSGoogleLogin")
        controller.add(context.coordinator, name: "NFChecks")
        controller.add(context.coordinator, name: "NFPortalIOSLogout")
        controller.add(context.coordinator, name: "NFPortalIOSPDFLocalStorage")
        controller.add(context.coordinator, name: "NFPortalIOSPDFDocuments")
        controller.add(context.coordinator, name: "NFPortalMacPageZoom")
        controller.add(context.coordinator, name: "NFPortalWorkspace")
        controller.add(context.coordinator, name: "NFPortalMacGlobalSearch")
        controller.add(context.coordinator, name: "NFPortalMacProjectEntry")
        controller.add(context.coordinator, name: "NFPortalMacPaneFocus")
        controller.add(context.coordinator, name: "NFPortalMacSidebarNavigation")
        controller.add(context.coordinator, name: "NFPortalMacSidebarHover")
        controller.add(context.coordinator, name: "NFPortalMacPDFShare")
        controller.add(context.coordinator, name: "NFPortalMacSlideRouting")

        let configuration = WKWebViewConfiguration()
        controller.addUserScript(WKUserScript(source: Self.hideEditingAssistantBarScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        configuration.websiteDataStore = .default()
        configuration.userContentController = controller
        configuration.applicationNameForUserAgent = "\(MacAppVersion.userAgentToken) \(DetailPDFWorkspace.userAgentToken)"
        configuration.defaultWebpagePreferences.preferredContentMode = .desktop
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.setValue(true, forKey: "developerExtrasEnabled")

        let webView = MacPortalCommandWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isActivePane = isActivePane
        webView.onPaneFocus = { [weak coordinator = context.coordinator] in
            coordinator?.onFocus()
        }
        webView.allowsMagnification = false
        webView.setValue(false, forKey: "drawsBackground")
        webView.pageZoom = CGFloat(preferences.zoomPercent) / 100
        webView.appearance = preferences.appearance.webAppearance
        context.coordinator.lastAppliedZoomPercent = preferences.zoomPercent
        context.coordinator.lastAppliedAppearance = preferences.appearance
        context.coordinator.lastAppliedPDFLocalStorageEnabled = preferences.pdfLocalStorageEnabled
        context.coordinator.lastAppliedPDFDocumentCount = model.localPDFDocumentCount
        model.connect(webView)

        var request = URLRequest(url: model.startURL())
        request.setValue("ko-KR,ko;q=0.9,en;q=0.7", forHTTPHeaderField: "Accept-Language")
        webView.load(request)
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if context.coordinator.model !== model {
            context.coordinator.model.livePDFSurface.reset()
            context.coordinator.model.livePDFSurface.bridge = nil
            model.livePDFSurface.bridge = context.coordinator.liveDetailPDF
        }
        context.coordinator.model = model
        context.coordinator.preferences = preferences
        context.coordinator.onFocus = onFocus
        context.coordinator.onSidebarNavigate = onSidebarNavigate
        (webView as? MacPortalCommandWebView)?.isActivePane = isActivePane
        let slideScript = Self.slideConfigurationScript(model.slideRoutingConfiguration)
        if context.coordinator.lastSlideConfiguration != slideScript {
            context.coordinator.lastSlideConfiguration = slideScript
            let controller = webView.configuration.userContentController
            let scripts = controller.userScripts.filter { !$0.source.hasPrefix("/* nf-slide-config */") }
            controller.removeAllUserScripts()
            controller.addUserScript(WKUserScript(source: slideScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            scripts.forEach(controller.addUserScript)
            webView.evaluateJavaScript(slideScript)
        }
        if model.webView !== webView { model.connect(webView) }
        if context.coordinator.lastAppliedZoomPercent != preferences.zoomPercent {
            webView.pageZoom = CGFloat(preferences.zoomPercent) / 100
            context.coordinator.lastAppliedZoomPercent = preferences.zoomPercent
            webView.evaluateJavaScript("""
            try { localStorage.setItem('nfPortalMacPageZoom', '\(preferences.zoomPercent)'); } catch (_) {}
            window.dispatchEvent(new CustomEvent('nfPortalMacZoomState', { detail: { percent: \(preferences.zoomPercent) } }));
            """)
        }
        if context.coordinator.lastAppliedAppearance != preferences.appearance {
            webView.appearance = preferences.appearance.webAppearance
            context.coordinator.lastAppliedAppearance = preferences.appearance
            let scheme = preferences.appearance == .dark ? "dark" : preferences.appearance == .light ? "light" : "normal"
            webView.evaluateJavaScript("document.documentElement.style.colorScheme='\(scheme)';")
        }
        if context.coordinator.lastAppliedPDFLocalStorageEnabled != preferences.pdfLocalStorageEnabled
            || context.coordinator.lastAppliedPDFDocumentCount != model.localPDFDocumentCount {
            context.coordinator.deliverPDFState(to: webView)
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.closePopupWindows()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "NFMarkupFile", contentWorld: .page)
        coordinator.liveDetailPDF.reset()
        let controller = webView.configuration.userContentController
        [
            "NFMeeting",
            "NFPortalMacNavigation",
            "NFPortalMacDeletedTabs",
            "NFPortalIOSGoogleLogin",
            "NFChecks", "NFPortalIOSLogout",
            "NFPortalIOSPDFLocalStorage",
            "NFPortalIOSPDFDocuments",
            "NFPortalMacPageZoom",
            "NFPortalWorkspace",
            "NFPortalMacGlobalSearch",
            "NFPortalMacProjectEntry",
            "NFPortalMacPaneFocus",
            "NFPortalMacSidebarNavigation",
            "NFPortalMacSidebarHover",
            "NFPortalMacPDFShare",
            "NFPortalMacSlideRouting",
        ]
            .forEach(controller.removeScriptMessageHandler(forName:))
        controller.removeScriptMessageHandler(forName: LiveDetailPDF.bridgeName, contentWorld: .page)
        controller.removeScriptMessageHandler(forName: PortalPDFLibrarySearch.bridgeName, contentWorld: .page)
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        if let commandWebView = webView as? MacPortalCommandWebView {
            commandWebView.onPaneFocus = nil
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler, NSWindowDelegate, NSSharingServicePickerDelegate {
        var model: MacPortalBrowserModel
        var preferences: MacPortalPreferences
        var onFocus: () -> Void
        var onSidebarNavigate: (URL) -> Void
        var lastAppliedZoomPercent: Int?
        var lastAppliedAppearance: MacPortalAppearance?
        var lastAppliedPDFLocalStorageEnabled: Bool?
        var lastAppliedPDFDocumentCount: Int?
        var lastSlideConfiguration: String?
        let liveDetailPDF = LiveDetailPDF()
        let pdfLibrarySearch = PortalPDFLibrarySearch(origin: MacPortalConfig.origin) {
            MacPDFLocalStorageRepository().searchableDocuments()
        }
        private var popupWindows: [ObjectIdentifier: NSWindow] = [:]
        private var popupWebViews: [ObjectIdentifier: WKWebView] = [:]
        private var sharingPicker: NSSharingServicePicker?
        private weak var sharingPopupWebView: WKWebView?
        private var temporaryShareURLs: [URL] = []
        private var pdfCreationWebViews: Set<ObjectIdentifier> = []

        init(
            model: MacPortalBrowserModel,
            preferences: MacPortalPreferences,
            onFocus: @escaping () -> Void,
            onSidebarNavigate: @escaping (URL) -> Void
        ) {
            self.model = model
            self.preferences = preferences
            self.onFocus = onFocus
            self.onSidebarNavigate = onSidebarNavigate
            super.init()
            liveDetailPDF.syncData = MacPDFLiveSurface.syncData
            liveDetailPDF.applySync = MacPDFLiveSurface.applySync
            liveDetailPDF.backgroundTiles = MacPDFLiveSurface.backgroundTiles
            liveDetailPDF.openNativeEditor = { [weak self] directory, legacy in
                try self?.model.livePDFSurface.open(directory: directory, legacy: legacy)
            }
            liveDetailPDF.updateNativeViewport = { [weak self] viewport in self?.model.livePDFSurface.update(viewport) }
            liveDetailPDF.reportNativeError = { [weak self] error in self?.model.livePDFSurface.editor?.error = error }
            liveDetailPDF.prepareNativeClose = { [weak self] in await self?.model.livePDFSurface.prepareToClose() ?? true }
            liveDetailPDF.closeNativeEditor = { [weak self] in self?.model.livePDFSurface.reset() }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            model.connect(webView)
            webView.evaluateJavaScript("""
            try { localStorage.setItem('nfPortalMacPageZoom', '\(preferences.zoomPercent)'); } catch (_) {}
            window.dispatchEvent(new CustomEvent('nfPortalMacZoomState', { detail: { percent: \(preferences.zoomPercent) } }));
            if (window.__nfMacNotifyNavigation) {
                [0, 120, 350, 800].forEach(function(delay) {
                    setTimeout(function() { window.__nfMacNotifyNavigation(0); }, delay);
                });
            }
            """)
            deliverPDFState(to: webView)
            webView.evaluateJavaScript(MacPortalWebView.slideConfigurationScript(model.slideRoutingConfiguration))
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            liveDetailPDF.reset()
            model.onSlideRoutingMessage?(["action": "reset"])
            NotificationCenter.default.post(name: .macPortalProjectEntry, object: model, userInfo: ["action": "navigation"])
            model.refreshNavigationState()
            model.applySidebarVisibility()
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            liveDetailPDF.reset()
            NotificationCenter.default.post(name: .macPortalProjectEntry, object: model, userInfo: ["action": "navigation"])
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let normalizedURL = MacPortalConfig.normalizedPortalURL(url)
            if normalizedURL != url {
                var request = navigationAction.request
                request.url = normalizedURL
                webView.load(request)
                decisionHandler(.cancel)
                return
            }
            if url.scheme == MacPortalConfig.callbackScheme {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            if url == MacPortalConfig.googleLoginURL {
                model.onGoogleLogin?()
                decisionHandler(.cancel)
                return
            }
            let noteLibraryLink = PDFNoteWorkspaceState.libraryInvocation(url)
            if let documentID = noteLibraryLink?.id ?? pdfLibrarySearch.localID(url),
               pdfLibrarySearch.accepts(navigationAction.sourceFrame, in: webView) {
                if let local = MacPDFLocalStorageRepository().documents().first(where: { $0.id == documentID && !$0.isDeleted }) {
                    model.onPreviewPDFAttachment?(MacPDFRemoteRequest(
                        url: local.localFileURL, cookieHeader: nil, localDocument: local, initialFreeNote: noteLibraryLink?.note
                    ))
                } else {
                    webView.evaluateJavaScript("alert('이 기기에서 연결된 PDF를 찾을 수 없습니다.')")
                }
                decisionHandler(.cancel)
                return
            }
            if let origin = URL(string: MacPortalConfig.origin),
               liveDetailPDF.intercept(navigationAction, webView: webView, origin: origin) {
                decisionHandler(.cancel)
                return
            }
            if isAttachmentNavigationURL(url) {
                presentAttachmentPreview(url, from: webView)
                decisionHandler(.cancel)
                return
            }
            if navigationAction.shouldPerformDownload || isDownloadNavigationURL(url) {
                decisionHandler(.download)
                return
            }
            if let scheme = url.scheme, !["http", "https", "about", "blob", "data"].contains(scheme) {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
        ) {
            if let responseURL = navigationResponse.response.url,
               (isPDFResponse(navigationResponse.response) || MacAttachmentQuickLookKind.handlesResponse(navigationResponse.response)) {
                presentAttachmentPreview(responseURL, from: webView)
                decisionHandler(.cancel)
                return
            }
            let disposition = (navigationResponse.response as? HTTPURLResponse)?
                .value(forHTTPHeaderField: "Content-Disposition")?
                .lowercased() ?? ""
            if disposition.contains("attachment") || !navigationResponse.canShowMIMEType {
                decisionHandler(.download)
                return
            }
            decisionHandler(.allow)
        }

        func webView(
            _ webView: WKWebView,
            navigationAction: WKNavigationAction,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        func webView(
            _ webView: WKWebView,
            navigationResponse: WKNavigationResponse,
            didBecome download: WKDownload
        ) {
            download.delegate = self
        }

        func webView(
            _ webView: WKWebView,
            createWebViewWith configuration: WKWebViewConfiguration,
            for navigationAction: WKNavigationAction,
            windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            let requestedURL = navigationAction.request.url
            let isBlankPopup = requestedURL == nil
                || requestedURL?.absoluteString.isEmpty == true
                || requestedURL?.scheme?.lowercased() == "about"
            if navigationAction.targetFrame == nil,
               isBlankPopup {
                return makePDFSharePopup(configuration: configuration, sourceWebView: webView)
            }

            if let url = requestedURL {
                let normalizedURL = MacPortalConfig.normalizedPortalURL(url)
                if isAttachmentNavigationURL(normalizedURL) { presentAttachmentPreview(normalizedURL, from: webView) }
                else if MacPortalConfig.isPortalURL(normalizedURL) { webView.load(URLRequest(url: normalizedURL)) }
                else { NSWorkspace.shared.open(normalizedURL) }
            }
            return nil
        }

        func webViewDidClose(_ webView: WKWebView) {
            let identifier = ObjectIdentifier(webView)
            if let window = popupWindows.removeValue(forKey: identifier) {
                popupWebViews.removeValue(forKey: identifier)
                window.delegate = nil
                window.close()
                return
            }
            model.refreshNavigationState()
        }

        func windowWillClose(_ notification: Notification) {
            guard let window = notification.object as? NSWindow,
                  let entry = popupWindows.first(where: { $0.value === window }) else { return }
            popupWindows.removeValue(forKey: entry.key)
            if let webView = popupWebViews.removeValue(forKey: entry.key) {
                webView.uiDelegate = nil
            }
        }

        func closePopupWindows() {
            let windows = Array(popupWindows.values)
            popupWindows.removeAll()
            popupWebViews.values.forEach {
                $0.uiDelegate = nil
            }
            popupWebViews.removeAll()
            sharingPicker?.close()
            sharingPicker = nil
            sharingPopupWebView = nil
            pdfCreationWebViews.removeAll()
            temporaryShareURLs.forEach { try? FileManager.default.removeItem(at: $0) }
            temporaryShareURLs.removeAll()
            windows.forEach {
                $0.delegate = nil
                $0.close()
            }
        }

        private func makePDFSharePopup(
            configuration: WKWebViewConfiguration,
            sourceWebView: WKWebView
        ) -> WKWebView {
            let sourceSize = sourceWebView.window?.contentLayoutRect.size ?? NSSize(width: 1200, height: 800)
            let width = min(max(sourceSize.width * 0.78, 720), 1280)
            let height = min(max(sourceSize.height * 0.82, 620), 960)
            MacPortalPDFSharing.preparePopup(configuration: configuration, handler: self)
            let popupWebView = WKWebView(
                frame: NSRect(x: 0, y: 0, width: width, height: height),
                configuration: configuration
            )
            popupWebView.uiDelegate = self
            popupWebView.setValue(false, forKey: "drawsBackground")
            popupWebView.appearance = preferences.appearance.webAppearance
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "PDF 공유"
            window.contentView = popupWebView
            window.delegate = self
            window.isReleasedWhenClosed = false
            window.center()

            let identifier = ObjectIdentifier(popupWebView)
            popupWindows[identifier] = window
            popupWebViews[identifier] = popupWebView
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return popupWebView
        }

        private func createPDFForSharing(from webView: WKWebView) {
            let identifier = ObjectIdentifier(webView)
            guard pdfCreationWebViews.insert(identifier).inserted else { return }
            webView.evaluateJavaScript(MacPortalPDFSharing.measurementScript) { [weak self, weak webView] pageValue, _ in
                guard let self, let webView else { return }
                let page = pageValue as? [String: Any]
                let rawTitle = (page?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = Self.safeFileName((rawTitle?.isEmpty == false ? rawTitle : nil) ?? "차트")
                let captureWidth = max((page?["width"] as? NSNumber)?.doubleValue ?? webView.bounds.width, 1)
                let captureHeight = max((page?["height"] as? NSNumber)?.doubleValue ?? webView.bounds.height, 1)
                let configuration = WKPDFConfiguration()
                configuration.rect = CGRect(x: 0, y: 0, width: captureWidth, height: captureHeight)

                webView.createPDF(configuration: configuration) { [weak self, weak webView] result in
                    guard let self, let webView else { return }
                    pdfCreationWebViews.remove(identifier)
                    do {
                        let data = try result.get()
                        let fileURL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("\(title)-\(UUID().uuidString)")
                            .appendingPathExtension("pdf")
                        try data.write(to: fileURL, options: .atomic)
                        temporaryShareURLs.append(fileURL)
                        presentPDFActions(fileURL: fileURL, title: title, from: webView)
                    } catch {
                        presentPDFShareError(error, from: webView)
                    }
                }
            }
        }

        private func presentPDFActions(fileURL: URL, title: String, from webView: WKWebView) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "PDF 공유"
            alert.informativeText = "PDF 파일을 외부 앱으로 공유하거나 Mac에 다운로드할 수 있습니다."
            alert.addButton(withTitle: "외부 공유")
            alert.addButton(withTitle: "PDF 다운로드")
            let cancelButton = alert.addButton(withTitle: "취소")
            cancelButton.keyEquivalent = "\u{1b}"

            let finish: (NSApplication.ModalResponse) -> Void = { [weak self, weak webView] response in
                guard let self, let webView else { return }
                switch response {
                case .alertFirstButtonReturn:
                    presentSharingPicker(fileURL: fileURL, from: webView)
                case .alertSecondButtonReturn:
                    presentPDFSavePanel(fileURL: fileURL, title: title, from: webView)
                default:
                    closePopup(for: webView)
                }
            }
            if let window = webView.window {
                alert.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(alert.runModal())
            }
        }

        private func presentSharingPicker(fileURL: URL, from webView: WKWebView) {
            let picker = NSSharingServicePicker(items: [fileURL])
            picker.delegate = self
            sharingPicker = picker
            sharingPopupWebView = webView
            let anchor = NSRect(x: webView.bounds.maxX - 1, y: webView.bounds.maxY - 1, width: 1, height: 1)
            picker.show(relativeTo: anchor, of: webView, preferredEdge: .minY)
        }

        private func presentPDFSavePanel(fileURL: URL, title: String, from webView: WKWebView) {
            let panel = NSSavePanel()
            panel.title = "PDF 다운로드"
            panel.prompt = "다운로드"
            panel.canCreateDirectories = true
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = title.lowercased().hasSuffix(".pdf") ? title : "\(title).pdf"

            let finish: (NSApplication.ModalResponse) -> Void = { [weak self, weak webView] response in
                guard let self, let webView else { return }
                guard response == .OK, let destination = panel.url else {
                    closePopup(for: webView)
                    return
                }
                do {
                    let data = try Data(contentsOf: fileURL)
                    try data.write(to: destination, options: .atomic)
                    closePopup(for: webView)
                } catch {
                    presentPDFShareError(error, from: webView)
                }
            }
            if let window = webView.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }

        private func closePopup(for webView: WKWebView) {
            let identifier = ObjectIdentifier(webView)
            guard let window = popupWindows.removeValue(forKey: identifier) else { return }
            popupWebViews.removeValue(forKey: identifier)
            webView.uiDelegate = nil
            window.delegate = nil
            window.close()
        }

        private func presentPDFShareError(_ error: Error, from webView: WKWebView) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "PDF를 공유할 수 없습니다."
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "확인")
            if let window = webView.window {
                alert.beginSheetModal(for: window)
            } else {
                alert.runModal()
            }
        }

        func sharingServicePicker(
            _ sharingServicePicker: NSSharingServicePicker,
            didChoose service: NSSharingService?
        ) {
            sharingPicker = nil
            guard let webView = sharingPopupWebView else { return }
            sharingPopupWebView = nil
            closePopup(for: webView)
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping () -> Void
        ) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "NF Portal"
            alert.informativeText = message
            alert.addButton(withTitle: "확인")

            if let window = webView.window {
                alert.beginSheetModal(for: window) { _ in completionHandler() }
            } else {
                alert.runModal()
                completionHandler()
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (Bool) -> Void
        ) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "작업을 진행하시겠습니까?"
            alert.informativeText = message
            alert.addButton(withTitle: "확인")
            let cancelButton = alert.addButton(withTitle: "취소")
            cancelButton.keyEquivalent = "\u{1b}"

            let finish: (NSApplication.ModalResponse) -> Void = { response in
                completionHandler(response == .alertFirstButtonReturn)
            }
            if let window = webView.window {
                alert.beginSheetModal(for: window, completionHandler: finish)
            } else {
                finish(alert.runModal())
            }
        }

        func webView(
            _ webView: WKWebView,
            runJavaScriptTextInputPanelWithPrompt prompt: String,
            defaultText: String?,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping (String?) -> Void
        ) {
            let alert = NSAlert()
            alert.alertStyle = .informational
            alert.messageText = "값을 입력해 주세요."
            alert.informativeText = prompt
            alert.addButton(withTitle: "확인")
            let cancelButton = alert.addButton(withTitle: "취소")
            cancelButton.keyEquivalent = "\u{1b}"

            let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
            input.stringValue = defaultText ?? ""
            input.placeholderString = prompt
            alert.accessoryView = input

            let finish: (NSApplication.ModalResponse) -> Void = { response in
                completionHandler(response == .alertFirstButtonReturn ? input.stringValue : nil)
            }
            if let window = webView.window {
                alert.beginSheetModal(for: window) { response in
                    finish(response)
                }
                window.makeFirstResponder(input)
            } else {
                finish(alert.runModal())
            }
        }

        func webView(
            _ webView: WKWebView,
            runOpenPanelWith parameters: WKOpenPanelParameters,
            initiatedByFrame frame: WKFrameInfo,
            completionHandler: @escaping ([URL]?) -> Void
        ) {
            let panel = NSOpenPanel()
            panel.title = "첨부할 파일 선택"
            panel.prompt = "선택"
            panel.canChooseFiles = true
            panel.canChooseDirectories = parameters.allowsDirectories
            panel.allowsMultipleSelection = parameters.allowsMultipleSelection
            panel.resolvesAliases = true

            let finish: (NSApplication.ModalResponse) -> Void = { response in
                completionHandler(response == .OK ? panel.urls : nil)
            }
            if let window = webView.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }

        func download(
            _ download: WKDownload,
            decideDestinationUsing response: URLResponse,
            suggestedFilename: String,
            completionHandler: @escaping (URL?) -> Void
        ) {
            let panel = NSSavePanel()
            panel.title = "첨부 파일 저장"
            panel.prompt = "저장"
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = Self.safeFileName(suggestedFilename)

            let finish: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else {
                    completionHandler(nil)
                    return
                }
                if FileManager.default.fileExists(atPath: url.path) {
                    do {
                        try FileManager.default.removeItem(at: url)
                    } catch {
                        completionHandler(nil)
                        return
                    }
                }
                completionHandler(url)
            }
            if let window = model.webView?.window {
                panel.beginSheetModal(for: window, completionHandler: finish)
            } else {
                panel.begin(completionHandler: finish)
            }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "첨부 파일을 저장하지 못했습니다."
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.name {
            case "NFChecks":
                guard let url = message.frameInfo.request.url, url.scheme == "https", MacPortalConfig.isPortalURL(url), (url.port ?? 443) == 443 else { return }
                LocalChecks.shared.receive(message)
            case "NFMeeting":
                guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url, url.scheme == "https", MacPortalConfig.isPortalURL(url), let input = message.body as? [String: Any], let webView = message.webView else { return }
                if #available(macOS 15.0, *) { Task { @MainActor in await PortalMeeting.shared.handle(input, webView: webView) } }
                else if let requestID = input["requestId"] as? String, let data = try? JSONSerialization.data(withJSONObject: ["requestId": requestID, "error": "단말 음성 기능은 macOS 15 이상에서 지원합니다."]), let json = String(data: data, encoding: .utf8) { webView.evaluateJavaScript("window.dispatchEvent(new CustomEvent('nf-meeting-result',{detail:\(json)}));") }
            case "NFPortalWorkspace":
                guard message.frameInfo.isMainFrame,
                      let url = message.frameInfo.request.url, url.scheme == "https", MacPortalConfig.isPortalURL(url),
                      let record = message.body as? [String: Any], let enabled = record["enabled"] as? Bool else { return }
                NotificationCenter.default.post(name: .init("nfPortalWorkspaceRequest"), object: model, userInfo: ["enabled": enabled])
            case "NFPortalMacProjectEntry":
                guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
                      url.scheme == "https", MacPortalConfig.isPortalURL(url),
                      let record = message.body as? [String: Any], let action = record["action"] as? String,
                      ["locked", "clear", "unlocked"].contains(action),
                      let lockID = record["lockId"] as? String, !lockID.isEmpty, lockID.count <= 400 else { return }
                NotificationCenter.default.post(name: .macPortalProjectEntry, object: model, userInfo: record)
            case "NFPortalMacGlobalSearch":
                guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
                      url.scheme == "https", MacPortalConfig.isPortalURL(url), let action = message.body as? String,
                      action == "open" || action == "back" else { return }
                NotificationCenter.default.post(name: .init("nfPortalMacGlobalSearch"), object: model, userInfo: ["resume": action == "back"])
            case "NFPortalMacSlideRouting":
                guard message.frameInfo.isMainFrame,
                      let url = message.frameInfo.request.url, MacPortalConfig.isPortalURL(url),
                      let record = message.body as? [String: Any] else { return }
                model.onSlideRoutingMessage?(record)
            case "NFPortalMacDeletedTabs":
                guard message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
                      url.scheme == "https", MacPortalConfig.isPortalURL(url),
                      let keys = message.body as? [String], !keys.isEmpty else { return }
                model.onDeletedTabs?(Set(keys))
            case "NFPortalMacNavigation":
                guard let record = message.body as? [String: Any],
                      let rawURL = record["url"] as? String,
                      let url = URL(string: rawURL) else { return }
                let title = record["title"] as? String
                let breadcrumbs = record["breadcrumbs"] as? [[String: Any]] ?? []
                model.record(url: url, title: title, breadcrumbRecords: breadcrumbs)
                model.updatePageTitles(from: record["navigationTitles"] as? [[String: Any]] ?? [])
                model.updateTheme(
                    background: record["background"] as? String,
                    foreground: record["foreground"] as? String,
                    accent: record["accent"] as? String
                )
            case "NFPortalIOSGoogleLogin":
                model.onGoogleLogin?()
            case "NFPortalIOSLogout":
                model.onLogout?()
            case "NFPortalIOSPDFLocalStorage":
                if let enabled = boolValue(from: message.body) {
                    preferences.pdfLocalStorageEnabled = enabled
                    deliverPDFState(to: model.webView)
                }
            case "NFPortalIOSPDFDocuments":
                model.onOpenPDFDocuments?()
            case "NFPortalMacPageZoom":
                if let value = message.body as? NSNumber {
                    preferences.zoomPercent = value.intValue
                } else if let record = message.body as? [String: Any], let value = record["percent"] as? NSNumber {
                    preferences.zoomPercent = value.intValue
                }
            case "NFPortalMacPaneFocus":
                onFocus()
            case "NFPortalMacSidebarNavigation":
                guard let record = message.body as? [String: Any],
                      let rawURL = record["url"] as? String,
                      let url = URL(string: rawURL) else { return }
                onSidebarNavigate(url)
            case "NFPortalMacSidebarHover":
                if let record = message.body as? [String: Any] {
                    if (record["dismissAfterSelection"] as? NSNumber)?.boolValue == true {
                        model.dismissTransientSidebarAfterSelection()
                        return
                    }
                    let hovering = (record["hovering"] as? NSNumber)?.boolValue ?? false
                    let width = (record["width"] as? NSNumber).map { CGFloat(truncating: $0) }
                    model.setWebSidebarHover(hovering, width: width)
                } else if let hovering = message.body as? Bool {
                    model.setWebSidebarHover(hovering)
                }
            case "NFPortalMacPDFShare":
                guard let sourceWebView = message.webView else { return }
                createPDFForSharing(from: sourceWebView)
            default:
                break
            }
        }

        func deliverPDFState(to webView: WKWebView?) {
            guard let webView else { return }
            let enabled = preferences.pdfLocalStorageEnabled ? "true" : "false"
            let count = max(0, model.localPDFDocumentCount)
            lastAppliedPDFLocalStorageEnabled = preferences.pdfLocalStorageEnabled
            lastAppliedPDFDocumentCount = count
            webView.evaluateJavaScript("""
            (function() {
                var enabled = \(enabled);
                var count = \(count);
                window.__NF_PORTAL_PDF_LOCAL_STORAGE_ENABLED__ = enabled;
                window.__NF_PORTAL_LOCAL_PDF_DOCUMENT_COUNT__ = count;
                try {
                    localStorage.setItem('nfPortalPDFLocalStorageEnabled', String(enabled));
                    localStorage.setItem('nfPortalLocalPDFDocumentCount', String(count));
                } catch (_) {}
                window.dispatchEvent(new CustomEvent('nfPortalPDFLocalStorageState', {
                    detail: { platform: 'mac', enabled: enabled }
                }));
                window.dispatchEvent(new CustomEvent('nfPortalLocalPDFDocumentState', {
                    detail: { platform: 'mac', count: count }
                }));
            })();
            """)
        }

        private func boolValue(from body: Any) -> Bool? {
            if let value = body as? Bool { return value }
            if let value = body as? NSNumber { return value.boolValue }
            if let value = body as? String {
                if ["true", "1", "on"].contains(value.lowercased()) { return true }
                if ["false", "0", "off"].contains(value.lowercased()) { return false }
            }
            if let record = body as? [String: Any] {
                return record["enabled"].flatMap(boolValue(from:))
            }
            return nil
        }

        private func isAttachmentNavigationURL(_ url: URL) -> Bool {
            if url.path.hasPrefix("/api/artifacts/files") { return true }
            if pdfLibrarySearch.isPortalURL(url), url.path.hasPrefix("/api/pdf-library/") { return true }
            if url.pathExtension.lowercased() == "pdf" { return true }
            if MacAttachmentQuickLookKind.handlesNavigation(url) { return true }
            if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: {
                $0.name.lowercased() == "download"
            }) == true { return true }
            return false
        }

        private func isPDFResponse(_ response: URLResponse) -> Bool {
            if response.mimeType?.lowercased() == "application/pdf" { return true }
            return response.suggestedFilename?.lowercased().hasSuffix(".pdf") == true
        }

        private func isDownloadNavigationURL(_ url: URL) -> Bool {
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: {
                $0.name.lowercased() == "download"
                    && ($0.value == nil || !["0", "false", "no"].contains($0.value?.lowercased() ?? ""))
            }) == true
        }

        private static func safeFileName(_ value: String) -> String {
            let cleaned = value
                .components(separatedBy: CharacterSet(charactersIn: "/:\0"))
                .joined(separator: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? "첨부 파일" : cleaned
        }

        private func presentAttachmentPreview(_ url: URL, from webView: WKWebView) {
            let invocation = PDFNoteWorkspaceState.attachmentInvocation(url)
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                let host = url.host?.lowercased()
                let matching = cookies.filter { cookie in
                    guard let host else { return false }
                    let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
                    return host == domain || host.hasSuffix(".\(domain)")
                }
                let cookieHeader = matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                Task { @MainActor in
                    self.model.onPreviewPDFAttachment?(MacPDFRemoteRequest(
                        url: invocation.url,
                        cookieHeader: cookieHeader.isEmpty ? nil : cookieHeader,
                        initialFreeNote: invocation.note
                    ))
                }
            }
        }
    }

    static func slideConfigurationScript(_ configuration: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: configuration, options: [.sortedKeys])) ?? Data("{}".utf8)
        let json = String(decoding: data, as: UTF8.self)
        return "/* nf-slide-config */ window.__nfMacSlideRouting = \(json); window.__nfNativeWorkspace = { enabled: window.__nfMacSlideRouting.split === true }; window.dispatchEvent(new Event('nfPortalWorkspaceState')); window.dispatchEvent(new CustomEvent('nfMacSlideRoutingChanged'));"
    }

    private static let bootstrapScript = #"""
    (function() {
        window.print = function() {
            window.webkit.messageHandlers.NFPortalMacPDFShare.postMessage({ action: 'sharePDF' });
        };
        document.documentElement.lang = 'ko-KR';
        document.documentElement.style.setProperty('-webkit-locale', '"ko-KR"');
        document.documentElement.setAttribute('data-nf-desktop-host', 'true');
        window.NFPortalIOS = window.NFPortalIOS || {};
        window.NFPortalIOS.setPDFLocalStorageEnabled = function(enabled) {
            window.webkit.messageHandlers.NFPortalIOSPDFLocalStorage.postMessage({ enabled: !!enabled });
        };
        window.NFPortalIOS.openPDFDocuments = function() {
            window.webkit.messageHandlers.NFPortalIOSPDFDocuments.postMessage('open');
        };

        function installDesktopHostStyle() {
            if (document.getElementById('__nfMacDesktopHostStyle')) return;
            var style = document.createElement('style');
            style.id = '__nfMacDesktopHostStyle';
            style.textContent = `
                #__nfMacBreadcrumbBar {
                    display: none; position: fixed; z-index: 30;
                    inset: 0 0 auto 0; height: 26px; box-sizing: border-box;
                    align-items: center; gap: 8px; padding: 0 14px;
                    overflow-x: auto; overflow-y: hidden; scrollbar-width: none;
                    background: var(--background); color: var(--foreground);
                    font: 500 12px/26px -apple-system, BlinkMacSystemFont, sans-serif;
                    transition: left 220ms ease-out;
                }
                #__nfMacBreadcrumbBar::-webkit-scrollbar { display: none; }
                #__nfMacBreadcrumbBar > * { flex-shrink: 0; white-space: nowrap; }
                #__nfMacBreadcrumbBar a { color: inherit; text-decoration: none; }
                #__nfMacBreadcrumbBar a:hover { text-decoration: underline; }
                html[data-nf-mac-sidebar-collapsed="true"] #__nfMacBreadcrumbBar { display: flex; }
                html[data-nf-mac-sidebar-preview="true"] #__nfMacBreadcrumbBar {
                    left: calc(var(--nf-mac-sidebar-preview-width, 276px) - 1px);
                }
                html[data-nf-desktop-host="true"] .portal-titlebar button[aria-controls="portal-navigation"],
                html[data-nf-desktop-host="true"] .portal-titlebar button[aria-label="탭바 열기"] {
                    display: none !important;
                }
                html[data-nf-desktop-host="true"] .mobile-navigation-overlay {
                    display: none !important;
                }
                html[data-nf-desktop-host="true"] .portal-titlebar {
                    height: 40px !important;
                    min-height: 40px !important;
                }
                html[data-nf-desktop-host="true"] .portal-titlebar > div:first-child {
                    height: 40px !important;
                    min-height: 40px !important;
                }
                html[data-nf-desktop-host="true"]:not([data-nf-mac-sidebar-collapsed="true"]) *:has(> #portal-navigation) {
                    display: grid !important;
                    grid-template-columns: 276px minmax(0, 1fr) !important;
                    width: 100% !important;
                    height: 100dvh !important;
                    min-height: 0 !important;
                    overflow: hidden !important;
                }
                html[data-nf-desktop-host="true"]:not([data-nf-mac-sidebar-collapsed="true"]) #portal-navigation {
                    display: block !important;
                    position: sticky !important;
                    inset: auto !important;
                    top: 0 !important;
                    width: 276px !important;
                    height: 100dvh !important;
                    padding-left: 0 !important;
                    align-self: start !important;
                    visibility: visible !important;
                    opacity: 1 !important;
                    translate: none !important;
                    transform: none !important;
                    -webkit-transform: none !important;
                    animation: none !important;
                    box-shadow: none !important;
                }
                html[data-nf-desktop-host="true"]:not([data-nf-mac-sidebar-collapsed="true"]) #portal-content {
                    width: 100% !important;
                    min-width: 0 !important;
                    height: 100dvh !important;
                    min-height: 0 !important;
                    overflow-y: auto !important;
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] #portal-navigation {
                    --nf-mac-sidebar-overscan: 12px;
                    display: block !important;
                    position: fixed !important;
                    inset: 0 auto 0 0 !important;
                    top: 0 !important;
                    right: auto !important;
                    bottom: 0 !important;
                    left: calc(0px - var(--nf-mac-sidebar-overscan)) !important;
                    margin-left: 0 !important;
                    width: calc(var(--nf-mac-sidebar-preview-width, 276px) + var(--nf-mac-sidebar-overscan)) !important;
                    height: 100% !important;
                    box-sizing: border-box !important;
                    padding-left: var(--nf-mac-sidebar-overscan) !important;
                    overflow-x: hidden !important;
                    z-index: 90 !important;
                    visibility: visible !important;
                    opacity: 1 !important;
                    background-color: var(--sidebar-background) !important;
                    background-clip: border-box !important;
                    transform: translate3d(calc(-100% + var(--nf-mac-sidebar-overscan)), 0, 0) !important;
                    animation: none !important;
                    transition: transform 220ms ease-out !important;
                    will-change: transform;
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"][data-nf-mac-sidebar-preview="true"] #portal-navigation {
                    transform: none !important;
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] #portal-content {
                    /* A transformed scroll container re-bases fixed editor controls and makes
                       their pointer-relative position drift by the vertical scroll offset. */
                    position: relative !important;
                    left: 0 !important;
                    transform: none !important;
                    transition: left 220ms ease-out !important;
                    will-change: left;
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"][data-nf-mac-sidebar-preview="true"] #portal-content {
                    left: calc(var(--nf-mac-sidebar-preview-width, 276px) - 1px) !important;
                }
                /* The month calendar is a body portal (z-index: 200), outside
                   #portal-content. Keep the shared menu above it in both hover
                   and pinned modes, but below document slides and dialogs. */
                html[data-nf-desktop-host="true"]:has([data-project-month-calendar="true"]) #portal-navigation {
                    z-index: 210 !important;
                }
                @media (prefers-reduced-motion: reduce) {
                    #__nfMacBreadcrumbBar,
                    html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] #portal-navigation,
                    html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] #portal-content {
                        transition-duration: 1ms !important;
                    }
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] [data-linked-document-panel="true"] {
                    top: 0 !important;
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] [data-linked-document-panel="true"][data-linked-document-fullscreen="true"] {
                    inset: 0 0 0 !important;
                    height: auto !important;
                }
                html[data-nf-desktop-host="true"][data-nf-mac-sidebar-collapsed="true"] [data-linked-document-panel="true"] > [data-linked-document-body="true"] {
                    height: calc(100% - 56px) !important;
                }
            `;
            (document.head || document.documentElement).appendChild(style);
        }
        installDesktopHostStyle();

        function prepareProjectViewDatePicker(input) {
            var menu = input.closest('[data-project-view-settings-menu="true"], [data-popup-menu-list]');
            var clearance = 340;
            if (!menu || window.innerHeight - input.getBoundingClientRect().bottom >= clearance) return false;
            menu.dataset.projectViewDatePickerPrepared = 'true';
            menu.style.paddingBottom = clearance + 'px';
            var section = input.closest('[data-project-view-setting-section]');
            if (section) {
                var menuTop = menu.getBoundingClientRect().top;
                menu.scrollTop += Math.max(0, section.getBoundingClientRect().top - menuTop - 12);
            }
            return true;
        }

        addEventListener('focusin', function(event) {
            var input = event.target instanceof HTMLInputElement
                ? event.target.closest('input[type="date"][data-project-view-date-input="true"]')
                : null;
            if (input) prepareProjectViewDatePicker(input);
        }, true);

        addEventListener('pointerdown', function(event) {
            if (event.button !== 0 || !(event.target instanceof Element)) return;
            var input = event.target.closest('input[type="date"][data-project-view-date-input="true"]');
            if (!input || !prepareProjectViewDatePicker(input)) return;
            event.preventDefault();
            input.focus({ preventScroll: true });
            input.getBoundingClientRect();
            try { input.showPicker(); } catch (_) { input.click(); }
        }, true);

        addEventListener('change', function(event) {
            if (!(event.target instanceof Element)) return;
            var input = event.target.closest('input[type="date"][data-project-view-date-input="true"]');
            if (!input) return;
            var menu = input.closest('[data-project-view-settings-menu="true"], [data-popup-menu-list]');
            if (!menu || menu.dataset.projectViewDatePickerPrepared !== 'true') return;
            delete menu.dataset.projectViewDatePickerPrepared;
            menu.style.removeProperty('padding-bottom');
        }, true);

        function clean(value) { return String(value || '').replace(/\s+/g, ' ').trim(); }
        function normalizedPath(value) {
            try {
                var path = new URL(value, location.href).pathname.replace(/\/+$/, '');
                return path || '/';
            } catch (_) {
                var fallback = String(value || '').replace(/\/+$/, '');
                return fallback || '/';
            }
        }
        function routeFallbackTitle() {
            var path = normalizedPath(location.href);
            var titles = {
                '/': 'NF Portal',
                '/dashboard': 'NF Portal',
                '/projects': '프로젝트',
                '/daily-reports': '일일보고',
                '/weekly-reports': '주간보고',
                '/artifacts': '산출물',
                '/releases': '배포',
                '/environment': '환경 정보',
                '/slack': 'Slack',
                '/logs': '로그',
                '/logs/history': '수정 히스토리',
                '/logs/errors': '오류',
                '/logs/trash': '휴지통',
                '/settings': '설정',
                '/settings/font-accessories': '폰트 액세서리',
                '/custom-tabs': '페이지 추가·관리'
            };
            return titles[path] || (path.indexOf('/custom/') === 0 ? '상세 페이지' : clean(path.split('/').pop())) || 'NF Portal';
        }
        function navigationLinks() {
            var navigation = document.getElementById('portal-navigation');
            return navigation ? Array.from(navigation.querySelectorAll('a[href]')) : [];
        }
        function currentNavigationLink() {
            var currentExact = normalizedPath(location.href) + location.search;
            var currentPath = normalizedPath(location.href);
            var links = navigationLinks();
            return links.find(function(link) {
                try {
                    var url = new URL(link.href, location.href);
                    return normalizedPath(url.href) + url.search === currentExact;
                } catch (_) { return false; }
            }) || links.find(function(link) {
                try { return normalizedPath(link.href) === currentPath; }
                catch (_) { return false; }
            });
        }
        function linkTitle(link) {
            if (!link) return '';
            var label = link.querySelector('span.truncate') || link.querySelector('span') || link;
            return clean(label.textContent);
        }
        function navigationTitles() {
            var seen = {};
            return navigationLinks().reduce(function(records, link) {
                try {
                    var url = new URL(link.href, location.href);
                    var path = normalizedPath(url.href);
                    var title = linkTitle(link);
                    if (url.origin !== location.origin || !title || title === 'NF Portal' || seen[path]) return records;
                    seen[path] = true;
                    records.push({ url: url.href, title: title });
                } catch (_) {}
                return records;
            }, []);
        }
        function currentTitle() {
            var active = currentNavigationLink();
            if (active) return linkTitle(active) || routeFallbackTitle();
            var titleControl = document.querySelector('.portal-titlebar [aria-label="두 번 선택하면 페이지 최상단으로 이동"]');
            var portalTitle = clean(titleControl && titleControl.textContent);
            if (portalTitle && portalTitle !== 'NF Portal') return portalTitle;
            var documentTitle = clean(document.title);
            if (documentTitle && documentTitle !== 'NF Portal') return documentTitle;
            return routeFallbackTitle();
        }
        function breadcrumbs() {
            var home = { title: 'NF Portal', url: location.origin + '/' };
            var active = currentNavigationLink();
            if (!active) return [home, { title: currentTitle(), url: location.href }];
            var labels = [];
            var row = active.closest('[data-navigation-key], li, [role="treeitem"]') || active;
            var key = clean(row.getAttribute && row.getAttribute('data-navigation-key'));
            if (/[>›/]/.test(key)) labels = key.split(/\s*[>›/]\s*/).map(clean).filter(Boolean);
            var page = linkTitle(active) || currentTitle();
            labels = labels.filter(function(label) { return label !== page; });
            labels.push(page);
            return [home].concat(labels.map(function(label, index) {
                return { title: label, url: index === labels.length - 1 ? active.href : null };
            }));
        }

        window.__nfMacSidebarHidden = false;
        function renderBreadcrumbBar(records) {
            if (!document.body) return;
            var bar = document.getElementById('__nfMacBreadcrumbBar');
            if (!bar) {
                bar = document.createElement('nav');
                bar.id = '__nfMacBreadcrumbBar';
                bar.setAttribute('aria-label', '페이지 히스토리');
                // A body-level web layer sits below slides (240) and calendars (10000).
                // Never derive its width from the linked-document panel.
                document.body.appendChild(bar);
            }
            var signature = JSON.stringify(records);
            if (bar.dataset.breadcrumbSignature === signature) return;
            bar.dataset.breadcrumbSignature = signature;
            bar.replaceChildren();
            records.forEach(function(record, index) {
                if (index) {
                    var separator = document.createElement('span');
                    separator.textContent = '›';
                    separator.setAttribute('aria-hidden', 'true');
                    bar.appendChild(separator);
                }
                var item = document.createElement(record.url ? 'a' : 'span');
                item.textContent = record.title;
                if (record.url) item.href = record.url;
                if (index === records.length - 1) item.setAttribute('aria-current', 'page');
                bar.appendChild(item);
            });
        }
        window.__nfMacSetSidebarContentInset = function(reserved) {
            var requestToken = (window.__nfMacSidebarContentInsetToken || 0) + 1;
            window.__nfMacSidebarContentInsetToken = requestToken;
            function apply() {
                if (requestToken !== window.__nfMacSidebarContentInsetToken) return;
                var content = document.getElementById('portal-content');
                if (!content) return;
                if (reserved) {
                    content.dataset.nfMacSidebarContentInset = 'true';
                    content.style.setProperty('padding-top', '26px', 'important');
                    content.style.setProperty('box-sizing', 'border-box', 'important');
                } else {
                    delete content.dataset.nfMacSidebarContentInset;
                    content.style.removeProperty('padding-top');
                    content.style.removeProperty('box-sizing');
                }
            }
            [0, 80, 250, 700].forEach(function(delay) { setTimeout(apply, delay); });
        };
        var sidebarPreviewWidth = 276;
        var sidebarPointerInside = false;
        function reportSidebarPointer(inside) {
            if (sidebarPointerInside === inside) return;
            sidebarPointerInside = inside;
            window.webkit.messageHandlers.NFPortalMacSidebarHover.postMessage({ hovering: inside });
        }
        window.__nfMacSetSidebarPreviewVisible = function(visible, width) {
            var root = document.documentElement;
            var resolvedWidth = Number(width);
            if (Number.isFinite(resolvedWidth) && resolvedWidth > 0) {
                sidebarPreviewWidth = resolvedWidth;
                root.style.setProperty('--nf-mac-sidebar-preview-width', resolvedWidth + 'px');
            }
            if (!window.__nfMacSidebarHidden) visible = false;
            if (visible) root.setAttribute('data-nf-mac-sidebar-preview', 'true');
            else {
                root.removeAttribute('data-nf-mac-sidebar-preview');
                sidebarPointerInside = false;
            }
            var openButton = document.querySelector('.portal-titlebar button[aria-controls="portal-navigation"]');
            if (visible && openButton && openButton.getAttribute('aria-expanded') !== 'true') {
                openButton.click();
            } else if (!visible) {
                var closeButton = document.querySelector('button[aria-label="탭바 닫기"]');
                if (closeButton) closeButton.click();
            }
        };
        window.__nfMacSetSidebarHidden = function(hidden) {
            renderBreadcrumbBar(breadcrumbs());
            window.__nfMacSidebarHidden = !!hidden;
            if (hidden) document.documentElement.setAttribute('data-nf-mac-sidebar-collapsed', 'true');
            else document.documentElement.removeAttribute('data-nf-mac-sidebar-collapsed');
            if (!hidden) window.__nfMacSetSidebarPreviewVisible(false);
            var requestToken = (window.__nfMacSidebarToken || 0) + 1;
            window.__nfMacSidebarToken = requestToken;
            function apply() {
                if (requestToken !== window.__nfMacSidebarToken) return;
                var navigation = document.getElementById('portal-navigation');
                var content = document.getElementById('portal-content');
                var root = navigation && navigation.parentElement;
                if (!navigation || !content || !root) return;
                if (hidden) {
                    navigation.dataset.nfMacHidden = 'true';
                    navigation.style.removeProperty('display');
                    root.style.setProperty('display', 'block', 'important');
                    root.style.setProperty('grid-template-columns', 'minmax(0, 1fr)', 'important');
                    content.style.setProperty('width', '100%', 'important');
                } else {
                    delete navigation.dataset.nfMacHidden;
                    document.documentElement.removeAttribute('data-nf-mac-sidebar-preview');
                    navigation.style.removeProperty('display');
                    root.style.removeProperty('display');
                    root.style.removeProperty('grid-template-columns');
                    content.style.removeProperty('width');
                    if (getComputedStyle(navigation).display === 'none') navigation.style.setProperty('display', 'block', 'important');
                }
            }
            [0, 80, 250, 700].forEach(function(delay) { setTimeout(apply, delay); });
            window.dispatchEvent(new CustomEvent('nfPortalDesktopSidebarToggle', {
                detail: { collapsed: !!hidden, platform: 'mac' }
            }));
        };

        var timer = null;
        var lastSignature = '';
        window.__nfMacNotifyNavigation = function(delay) {
            clearTimeout(timer);
            timer = setTimeout(function() {
                document.documentElement.lang = 'ko-KR';
                document.querySelectorAll('input[type="date"]').forEach(function(input) { input.lang = 'ko-KR'; });
                if (window.__nfMacSidebarHidden) window.__nfMacSetSidebarHidden(true);
                var style = getComputedStyle(document.body || document.documentElement);
                var title = currentTitle();
                var breadcrumbRecords = breadcrumbs();
                renderBreadcrumbBar(breadcrumbRecords);
                var resolvedNavigationTitles = navigationTitles();
                var accent = style.getPropertyValue('--detail-animation-color').trim();
                var signature = location.href + '|' + accent + '|' + style.backgroundColor + '|' + style.color + '|' + title + '|' + resolvedNavigationTitles.map(function(item) {
                    return item.url + '=' + item.title;
                }).join(';');
                if (signature === lastSignature && delay !== 0) return;
                lastSignature = signature;
                window.webkit.messageHandlers.NFPortalMacNavigation.postMessage({
                    url: location.href,
                    title: title,
                    breadcrumbs: breadcrumbRecords,
                    navigationTitles: resolvedNavigationTitles,
                    background: style.backgroundColor,
                    foreground: style.color,
                    accent: accent
                });
            }, typeof delay === 'number' ? delay : 100);
        };
        ['pushState', 'replaceState'].forEach(function(name) {
            var original = history[name];
            history[name] = function() {
                var result = original.apply(this, arguments);
                window.__nfMacNotifyNavigation(80);
                return result;
            };
        });
        addEventListener('popstate', function() { window.__nfMacNotifyNavigation(40); });
        addEventListener('pageshow', function() { window.__nfMacNotifyNavigation(0); });
        var navigationObserver = new MutationObserver(function() {
            window.__nfMacNotifyNavigation(60);
        });
        var observedNavigation = null;
        var observedTitlebar = null;
        function watchNavigationTargets() {
            var navigation = document.getElementById('portal-navigation');
            var titlebar = document.querySelector('.portal-titlebar');
            if (navigation === observedNavigation && titlebar === observedTitlebar) return;
            navigationObserver.disconnect();
            observedNavigation = navigation;
            observedTitlebar = titlebar;
            var options = { subtree: true, childList: true, characterData: true,
                attributes: true, attributeFilter: ['href', 'aria-current'] };
            if (navigation) navigationObserver.observe(navigation, options);
            if (titlebar) navigationObserver.observe(titlebar, options);
            window.__nfMacNotifyNavigation(60);
        }
        function installNavigationObserver() {
            new MutationObserver(function() { window.__nfMacNotifyNavigation(60); })
                .observe(document.documentElement, { attributes: true, attributeFilter: ['style', 'class', 'data-portal-theme'] });
            // The large project editor is outside these two small navigation trees.
            // Watch only their replacement boundaries so document rendering cannot
            // trigger a scan of every inserted chart cell.
            new MutationObserver(watchNavigationTargets).observe(document.body, { childList: true });
            var content = document.getElementById('portal-content');
            if (content) {
                new MutationObserver(watchNavigationTargets).observe(content, { childList: true });
                if (content.parentElement) new MutationObserver(watchNavigationTargets).observe(content.parentElement, { childList: true });
            }
            watchNavigationTargets();
        }
        if (document.body) installNavigationObserver();
        else document.addEventListener('DOMContentLoaded', installNavigationObserver, { once: true });
        document.addEventListener('pointerdown', function(event) {
            var target = event.target;
            if (!target || !target.closest || target.closest('#portal-navigation')) return;
            window.webkit.messageHandlers.NFPortalMacPaneFocus.postMessage('focus');
        }, true);
        function trackSidebarPointer(event) {
            if (!document.documentElement.hasAttribute('data-nf-mac-sidebar-preview')) return;
            var navigation = document.getElementById('portal-navigation');
            // The pointer can enter the web view before the sliding panel
            // reaches it. Use the panel's destination as the hover area.
            var overPreviewArea = event.clientX >= 0 &&
                event.clientX < Math.min(sidebarPreviewWidth, window.innerWidth) &&
                event.clientY >= 0 && event.clientY < window.innerHeight;
            reportSidebarPointer(!!navigation && (navigation.contains(event.target) || overPreviewArea));
        }
        document.addEventListener('pointerover', trackSidebarPointer, true);
        document.addEventListener('pointermove', trackSidebarPointer, true);
        document.addEventListener('pointerout', function(event) {
            if (!event.relatedTarget) reportSidebarPointer(false);
        }, true);
        document.addEventListener('click', function(event) {
            var target = event.target;
            var link = target && target.closest && target.closest('a[href]');
            var navigation = target && target.closest && target.closest('#portal-navigation');
            var disclosureButton = navigation && target && target.closest && target.closest('button[aria-expanded]');
            var isDisclosureInteraction = !!(disclosureButton && navigation.contains(disclosureButton));
            if (navigation && window.__nfMacSidebarHidden && event.isTrusted && isDisclosureInteraction) {
                if (document.documentElement.hasAttribute('data-nf-mac-sidebar-preview')) reportSidebarPointer(true);
            } else if (navigation && window.__nfMacSidebarHidden && event.isTrusted) {
                document.documentElement.removeAttribute('data-nf-mac-sidebar-preview');
                sidebarPointerInside = false;
                window.webkit.messageHandlers.NFPortalMacSidebarHover.postMessage({
                    hovering: false,
                    dismissAfterSelection: true
                });
            }
            if (link && navigation) {
                try {
                    var url = new URL(link.href, location.href);
                    if (url.origin === location.origin) {
                        event.preventDefault();
                        event.stopImmediatePropagation();
                        window.webkit.messageHandlers.NFPortalMacSidebarNavigation.postMessage({ url: url.href });
                        return;
                    }
                } catch (_) {}
            }
            if (link) {
                window.__nfMacNotifyNavigation(160);
                setTimeout(function() { window.__nfMacNotifyNavigation(0); }, 450);
            }
        }, true);
        if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', function() { window.__nfMacNotifyNavigation(0); }, { once: true });
        } else {
            window.__nfMacNotifyNavigation(0);
        }
    })();
    """#
}
