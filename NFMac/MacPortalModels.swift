import AppKit
import Combine
import Foundation
import SwiftUI
import WebKit

enum MacPortalConfig {
    static let host = "notefree-1076199489932.asia-northeast3.run.app"
    static let legacyHosts: Set<String> = [
        "hlp-project-portal-745194786909.asia-northeast3.run.app",
    ]
    static let origin = "https://\(host)"
    static let dashboardURL = URL(string: "\(origin)/dashboard")!
    static let googleLoginURL = URL(string: "\(origin)/api/auth/start-google?callbackUrl=%2Fapi%2Fauth%2Fmobile%2Fcomplete")!
    static let exchangeURL = URL(string: "\(origin)/api/auth/mobile/exchange")!
    static let appleLoginURL = URL(string: "\(origin)/api/auth/mobile/apple")!
    static let callbackScheme = "com.nf.portal"

    static func isPortalURL(_ url: URL) -> Bool { url.host?.lowercased() == host }

    static func normalizedPortalURL(_ url: URL) -> URL {
        guard let sourceHost = url.host?.lowercased(), legacyHosts.contains(sourceHost),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        components.scheme = "https"
        components.host = host
        components.port = nil
        return components.url ?? url
    }

    static func tabIdentity(for url: URL) -> String {
        let normalizedURL = normalizedPortalURL(url)
        guard var components = URLComponents(url: normalizedURL, resolvingAgainstBaseURL: false) else {
            return normalizedURL.absoluteString
        }
        // A route remains one tab when its search parameters or fragment change.
        // Keep the full URL on the page so reopening it still restores that state.
        components.query = nil
        components.fragment = nil
        let path = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = path.isEmpty || path == "dashboard" ? "/dashboard" : "/\(path)"
        return components.url?.absoluteString ?? normalizedURL.absoluteString
    }

    static func isLoginURL(_ url: URL) -> Bool {
        guard let sourceHost = url.host?.lowercased(),
              sourceHost == host || legacyHosts.contains(sourceHost) else { return false }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return path == "login" || path.hasPrefix("api/auth/")
    }
}

enum MacAppVersion {
    static var number: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.3"
    }

    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "47"
    }

    static var displayText: String { "v\(number) Build \(build)" }
    static var userAgentToken: String { "NFPortalMac/\(number)+\(build)" }
}

enum MacPortalAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "시스템 설정"
        case .light: "라이트"
        case .dark: "다크"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var webAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@MainActor
final class MacPortalPreferences: ObservableObject {
    @Published private var storedZoomPercent: Int

    var zoomPercent: Int {
        get { storedZoomPercent }
        set {
            let normalized = Self.normalizedZoom(newValue)
            guard storedZoomPercent != normalized else { return }
            storedZoomPercent = normalized
            defaults.set(normalized, forKey: Self.zoomKey)
        }
    }

    @Published var appearance: MacPortalAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Self.appearanceKey) }
    }

    @Published var pdfLocalStorageEnabled: Bool {
        didSet { defaults.set(pdfLocalStorageEnabled, forKey: Self.pdfLocalStorageKey) }
    }

    @Published var slideDestination: MacPortalSlideDestination {
        didSet { defaults.set(slideDestination.rawValue, forKey: "nf.mac.slideDestination.v1") }
    }

    private let defaults: UserDefaults
    private static let zoomKey = "nf.mac.portal.zoomPercent.v2"
    static let appearanceKey = "nf.mac.portal.appearance.v1"
    static let pdfLocalStorageKey = "nf.portal.pdf.localStorage.enabled"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        slideDestination = MacPortalSlideDestination(rawValue: defaults.string(forKey: "nf.mac.slideDestination.v1") ?? "") ?? .current
        let storedZoom = defaults.integer(forKey: Self.zoomKey)
        storedZoomPercent = storedZoom == 0 ? 120 : Self.normalizedZoom(storedZoom)
        appearance = MacPortalAppearance(rawValue: defaults.string(forKey: Self.appearanceKey) ?? "") ?? .system
        pdfLocalStorageEnabled = defaults.bool(forKey: Self.pdfLocalStorageKey)
    }

    private static func normalizedZoom(_ value: Int) -> Int {
        min(200, max(80, Int((Double(value) / 5).rounded()) * 5))
    }
}

struct MacPortalPage: Identifiable, Codable, Equatable {
    let url: URL
    var title: String
    var accessedAt: TimeInterval

    var id: String { MacPortalConfig.tabIdentity(for: url) }
}

struct MacPortalBreadcrumb: Identifiable, Equatable {
    let title: String
    let url: URL?

    var id: String { "\(title)|\(url?.absoluteString ?? "group")" }
}

@MainActor
final class MacPortalBrowserModel: ObservableObject {
    @Published private(set) var pages: [MacPortalPage] = []
    @Published private(set) var activePageID: String?
    @Published private(set) var breadcrumbs: [MacPortalBreadcrumb] = []
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var isSidebarHoverVisible = false
    @Published private(set) var sidebarHoverWidth: CGFloat = 276
    @Published var sidebarHidden = false {
        didSet { defaults.set(sidebarHidden, forKey: sidebarKey) }
    }
    @Published var themeBackground = Color(nsColor: .windowBackgroundColor)
    @Published var themeAccent = Color(nsColor: .controlAccentColor)
    @Published var themeForeground = Color(nsColor: .labelColor)
    @Published private(set) var localPDFDocumentCount = 0
    let livePDFSurface = MacPDFLiveSurface()

    weak var webView: WKWebView?
    var onGoogleLogin: (() -> Void)?
    var onLogout: (() -> Void)?
    var onAuthenticationRequired: (() -> Void)?
    var onOpenPDFDocuments: (() -> Void)?
    var onPreviewPDFAttachment: ((MacPDFRemoteRequest) -> Void)?
    @Published var slideRoutingConfiguration: [String: Any] = ["pane": "primary", "target": "primary", "split": false]
    var onSlideRoutingMessage: (([String: Any]) -> Void)?
    var onDeletedTabs: ((Set<String>) -> Void)?
    private var leavingDeletedPageID: String?
    let identifier: String
    private let defaults: UserDefaults
    private var initialURL: URL
    private var isToolbarSidebarHovered = false
    private var isWebSidebarHovered = false
    private var sidebarHoverCloseTask: Task<Void, Never>?

    private var pagesKey: String { "nf.mac.portal.pages.\(identifier).v2" }
    private var sidebarKey: String { "nf.mac.portal.sidebarHidden.\(identifier).v2" }

    init(identifier: String, initialURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.identifier = identifier
        let requestedInitialURL = MacPortalConfig.normalizedPortalURL(initialURL ?? MacPortalConfig.dashboardURL)
        self.initialURL = MacPortalConfig.isPortalURL(requestedInitialURL)
            ? requestedInitialURL
            : MacPortalConfig.dashboardURL
        self.defaults = defaults
        sidebarHidden = defaults.bool(forKey: "nf.mac.portal.sidebarHidden.\(identifier).v2")
        if let data = defaults.data(forKey: "nf.mac.portal.pages.\(identifier).v2"),
           let stored = try? JSONDecoder().decode([MacPortalPage].self, from: data) {
            pages = Self.sanitizedPages(stored)
            // The primary pane resolves the account start screen on each launch.
            // Keep its saved tabs available and restore the secondary pane independently.
            if identifier != "primary", initialURL == nil, let first = pages.first {
                self.initialURL = first.url
                activePageID = first.id
            }
            if pages != stored,
               let sanitizedData = try? JSONEncoder().encode(pages) {
                defaults.set(sanitizedData, forKey: "nf.mac.portal.pages.\(identifier).v2")
            }
        }
    }

    func connect(_ webView: WKWebView) {
        self.webView = webView
        refreshNavigationState()
        refreshLocalPDFDocumentCount()
    }

    func refreshLocalPDFDocumentCount() {
        localPDFDocumentCount = MacPDFLocalStorageRepository().libraryItemCount()
    }

    func startURL() -> URL { initialURL }

    func cloneState(from source: MacPortalBrowserModel, sidebarHidden: Bool? = nil) {
        pages = Self.sanitizedPages(source.pages)
        breadcrumbs = source.breadcrumbs.map { breadcrumb in
            MacPortalBreadcrumb(
                title: breadcrumb.title,
                url: breadcrumb.url.map(MacPortalConfig.normalizedPortalURL)
            )
        }
        self.sidebarHidden = sidebarHidden ?? source.sidebarHidden
        let sourceURL = source.webView?.url ?? source.currentPage?.url ?? MacPortalConfig.dashboardURL
        let normalizedURL = MacPortalConfig.normalizedPortalURL(sourceURL)
        initialURL = MacPortalConfig.isPortalURL(normalizedURL) && !MacPortalConfig.isLoginURL(normalizedURL)
            ? normalizedURL
            : pages.first?.url ?? MacPortalConfig.dashboardURL
        activePageID = MacPortalConfig.tabIdentity(for: initialURL)
        persistPages()
    }

    var currentPage: MacPortalPage? { pages.first { $0.id == activePageID } }

    func canReceiveTransferredPage(_ page: MacPortalPage) -> Bool {
        MacPortalConfig.isPortalURL(page.url) && !MacPortalConfig.isLoginURL(page.url)
            && (pages.contains { $0.id == page.id } || pages.count < 14)
    }

    /// Transfer only on a confirmed drop. Keep full query/fragment URLs, but
    /// deduplicate by the same route identity used by normal tab navigation.
    @discardableResult
    func transferPage(id: String, to target: MacPortalBrowserModel) -> Bool {
        guard target !== self, let page = pages.first(where: { $0.id == id }),
              target.canReceiveTransferredPage(page) else { return false }
        let wasActive = activePageID == id
        let alreadyDisplayed = target.activePageID == id && target.webView?.url == page.url
        var moved = page; moved.accessedAt = Date().timeIntervalSince1970
        target.pages.removeAll { $0.id == id }
        target.pages.insert(moved, at: 0)
        target.activePageID = id; target.initialURL = moved.url
        pages.removeAll { $0.id == id }
        if pages.isEmpty {
            pages = [MacPortalPage(url: MacPortalConfig.dashboardURL, title: "대시보드", accessedAt: Date().timeIntervalSince1970)]
        }
        if wasActive {
            activePageID = pages[0].id; initialURL = pages[0].url
            breadcrumbs = []
        }
        persistPages(); target.persistPages()
        if wasActive { webView?.load(URLRequest(url: initialURL)) }
        if !alreadyDisplayed { target.webView?.load(URLRequest(url: moved.url)) }
        if let targetView = target.webView { targetView.window?.makeFirstResponder(targetView) }
        return true
    }

    func record(url: URL, title: String?, breadcrumbRecords: [[String: Any]] = []) {
        let normalizedURL = MacPortalConfig.normalizedPortalURL(url)
        guard normalizedURL.scheme == "https" || normalizedURL.scheme == "http",
              MacPortalConfig.isPortalURL(normalizedURL) else { return }
        guard !MacPortalConfig.isLoginURL(normalizedURL) else {
            onAuthenticationRequired?()
            return
        }
        // A title/DOM update from the outgoing WebView must not restore a deleted page.
        guard MacPortalConfig.tabIdentity(for: normalizedURL) != leavingDeletedPageID else { return }
        leavingDeletedPageID = nil
        let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let existingTitle = pages.first(where: { $0.id == MacPortalConfig.tabIdentity(for: normalizedURL) })?.title
        let resolvedTitle: String
        if let cleanTitle, !cleanTitle.isEmpty, !Self.isGenericPortalTitle(cleanTitle) {
            resolvedTitle = cleanTitle
        } else if let existingTitle, !Self.isGenericPortalTitle(existingTitle) {
            resolvedTitle = existingTitle
        } else {
            resolvedTitle = Self.fallbackTitle(for: normalizedURL)
        }
        let page = MacPortalPage(url: normalizedURL, title: resolvedTitle, accessedAt: Date().timeIntervalSince1970)
        pages.removeAll { $0.id == page.id }
        pages.insert(page, at: 0)
        pages = Array(pages.prefix(14))
        activePageID = page.id
        initialURL = normalizedURL
        persistPages()
        breadcrumbs = resolveBreadcrumbs(breadcrumbRecords, url: normalizedURL, title: resolvedTitle)
        refreshNavigationState()
        applySidebarVisibility()
    }

    func updatePageTitles(from records: [[String: Any]]) {
        let titlesByPath = records.reduce(into: [String: String]()) { result, record in
            guard let rawURL = record["url"] as? String,
                  let url = URL(string: rawURL),
                  let rawTitle = record["title"] as? String else { return }
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, !Self.isGenericPortalTitle(title) else { return }
            result[Self.normalizedPath(for: url)] = title
        }

        var revisedPages = pages
        var changed = false
        for index in revisedPages.indices {
            let page = revisedPages[index]
            let resolvedTitle = titlesByPath[Self.normalizedPath(for: page.url)]
                ?? (Self.isGenericPortalTitle(page.title) ? Self.fallbackTitle(for: page.url) : page.title)
            guard !Self.isGenericPortalTitle(resolvedTitle), resolvedTitle != page.title else { continue }
            revisedPages[index].title = resolvedTitle
            changed = true
        }
        guard changed else { return }
        pages = revisedPages
        persistPages()
    }

    func open(_ page: MacPortalPage) {
        guard let index = pages.firstIndex(where: { $0.id == page.id }) else { return }
        var selectedPage = pages.remove(at: index)
        selectedPage = MacPortalPage(
            url: MacPortalConfig.normalizedPortalURL(selectedPage.url),
            title: selectedPage.title,
            accessedAt: selectedPage.accessedAt
        )
        selectedPage.accessedAt = Date().timeIntervalSince1970
        pages.insert(selectedPage, at: 0)
        activePageID = selectedPage.id
        initialURL = selectedPage.url
        persistPages()
        webView?.load(URLRequest(url: selectedPage.url))
    }

    func closeDeletedTabs(_ keys: Set<String>) {
        func matches(_ url: URL) -> Bool {
            let parts = url.path.split(separator: "/")
            guard parts.count == 2 else { return false }
            if parts[0] == "custom" { return keys.contains(String(parts[1])) }
            guard parts[0] == "linked-document",
                  let tab = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "tab" })?.value else { return false }
            return keys.contains(tab)
        }
        // A restored route can report deletion before the first title message arrives.
        let visibleURL = webView?.url.flatMap { MacPortalConfig.isPortalURL($0) ? $0 : nil }
        let currentURL = visibleURL ?? initialURL
        let currentID = MacPortalConfig.tabIdentity(for: currentURL)
        let leaving = matches(currentURL) && currentID != leavingDeletedPageID
        let remaining = pages.filter { !matches($0.url) }
        guard leaving || remaining.count != pages.count else { return }
        pages = remaining
        if leaving {
            leavingDeletedPageID = currentID
            let next = pages.first { $0.url.path != "/resume" } ?? MacPortalPage(
                url: MacPortalConfig.dashboardURL, title: "홈", accessedAt: Date().timeIntervalSince1970
            )
            pages.removeAll { $0.id == next.id }
            pages.insert(next, at: 0)
            activePageID = next.id
            initialURL = next.url
            breadcrumbs = []
            webView?.load(URLRequest(url: next.url))
        }
        persistPages()
    }

    func close(_ page: MacPortalPage) {
        guard pages.count > 1,
              let index = pages.firstIndex(where: { $0.id == page.id }) else { return }
        let closesActivePage = page.id == activePageID
        pages.remove(at: index)

        if closesActivePage, let nextPage = pages.first {
            activePageID = nextPage.id
            initialURL = nextPage.url
            webView?.load(URLRequest(url: nextPage.url))
        }
        persistPages()
    }

    func open(_ breadcrumb: MacPortalBreadcrumb) {
        guard let url = breadcrumb.url else { return }
        navigate(to: url)
    }

    func navigate(to url: URL) {
        let normalizedURL = MacPortalConfig.normalizedPortalURL(url)
        guard normalizedURL.scheme == "https" || normalizedURL.scheme == "http",
              MacPortalConfig.isPortalURL(normalizedURL),
              !MacPortalConfig.isLoginURL(normalizedURL) else { return }
        initialURL = normalizedURL
        activePageID = MacPortalConfig.tabIdentity(for: normalizedURL)
        webView?.load(URLRequest(url: normalizedURL))
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }

    func reloadCurrentPage() {
        guard let webView else { return }
        if webView.url == nil {
            webView.load(URLRequest(url: initialURL))
        } else {
            webView.reload()
        }
    }

    func goHome() {
        navigate(to: MacPortalConfig.dashboardURL)
    }

    func toggleSidebar() {
        sidebarHoverCloseTask?.cancel()
        isToolbarSidebarHovered = false
        isWebSidebarHovered = false
        isSidebarHoverVisible = false
        sidebarHidden.toggle()
        applySidebarVisibility()
    }

    func setToolbarSidebarHover(_ hovering: Bool) {
        isToolbarSidebarHovered = hovering
        updateSidebarHoverVisibility()
    }

    func setWebSidebarHover(_ hovering: Bool, width: CGFloat? = nil) {
        // Only the toolbar can open a preview. WebKit may deliver a queued
        // pointerover after a menu selection or after the panel has closed.
        guard sidebarHidden, isSidebarHoverVisible else { return }
        if let width, width.isFinite, width > 0 {
            sidebarHoverWidth = min(max(width, 180), 420)
        }
        isWebSidebarHovered = hovering
        updateSidebarHoverVisibility()
    }

    func dismissTransientSidebarAfterSelection() {
        guard sidebarHidden else { return }
        sidebarHoverCloseTask?.cancel()
        sidebarHoverCloseTask = nil
        isToolbarSidebarHovered = false
        isWebSidebarHovered = false
        isSidebarHoverVisible = false
        applySidebarPreviewVisibility(false)
    }

    func refreshNavigationState() {
        let nextCanGoBack = webView?.canGoBack ?? false
        let nextCanGoForward = webView?.canGoForward ?? false
        if canGoBack != nextCanGoBack { canGoBack = nextCanGoBack }
        if canGoForward != nextCanGoForward { canGoForward = nextCanGoForward }
    }

    func applySidebarVisibility(hidden override: Bool? = nil) {
        guard let webView else { return }
        // 상단 경로 영역은 hover 여부와 무관하게 같은 공간을 사용해야 WKWebView의
        // backing layer가 재배치되지 않습니다.
        applySidebarContentInset(sidebarHidden)
        let shouldHide = override ?? sidebarHidden
        let hidden = shouldHide ? "true" : "false"
        webView.evaluateJavaScript("window.__nfMacSetSidebarHidden && window.__nfMacSetSidebarHidden(\(hidden));")
        applySidebarPreviewVisibility(shouldHide && isSidebarHoverVisible)
    }

    private func updateSidebarHoverVisibility() {
        sidebarHoverCloseTask?.cancel()
        guard sidebarHidden else { return }

        if isToolbarSidebarHovered || isWebSidebarHovered {
            isSidebarHoverVisible = true
            applySidebarPreviewVisibility(true)
            return
        }

        guard isSidebarHoverVisible else { return }
        sidebarHoverCloseTask = Task { @MainActor [weak self] in
            // The pointer can arrive before WebKit installs the sliding panel.
            // Recheck only while both hover signals are absent, so the pane
            // still closes on exit even if WebKit never sends a pointerout.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, let self, self.sidebarHidden,
                      self.isSidebarHoverVisible, !self.isToolbarSidebarHovered,
                      !self.isWebSidebarHovered else { return }
                if self.pointerIsOverSidebarPreview { continue }
                self.isSidebarHoverVisible = false
                self.applySidebarPreviewVisibility(false)
                return
            }
        }
    }

    private var pointerIsOverSidebarPreview: Bool {
        guard let webView, let window = webView.window, !webView.isHiddenOrHasHiddenAncestor else { return false }
        let point = webView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        // AppKit's visibleRect can extend into the neighbouring split pane.
        // Convert the CSS width to points and clip it to this view.
        var preview = webView.bounds
        preview.size.width = min(preview.width, sidebarHoverWidth * webView.pageZoom)
        return preview.intersection(webView.visibleRect).contains(point)
    }

    private func applySidebarPreviewVisibility(_ visible: Bool) {
        guard let webView else { return }
        let isVisible = visible ? "true" : "false"
        let width = String(format: "%.2f", Double(sidebarHoverWidth))
        webView.evaluateJavaScript(
            "window.__nfMacSetSidebarPreviewVisible && window.__nfMacSetSidebarPreviewVisible(\(isVisible), \(width));"
        )
    }

    private func applySidebarContentInset(_ reserved: Bool) {
        guard let webView else { return }
        let enabled = reserved ? "true" : "false"
        webView.evaluateJavaScript("window.__nfMacSetSidebarContentInset && window.__nfMacSetSidebarContentInset(\(enabled));")
    }

    func updateTheme(background: String?, foreground: String?, accent: String? = nil) {
        if let accent, let color = NSColor(cssColor: accent) {
            themeAccent = Color(nsColor: color)
        }
        if let background, let color = NSColor(cssColor: background) {
            themeBackground = Color(nsColor: color)
        }
        if let foreground, let color = NSColor(cssColor: foreground) {
            themeForeground = Color(nsColor: color)
        }
    }

    private func persistPages() {
        if let data = try? JSONEncoder().encode(pages) {
            defaults.set(data, forKey: pagesKey)
        }
    }

    private static func sanitizedPages(_ stored: [MacPortalPage]) -> [MacPortalPage] {
        let migrated = stored.compactMap { page -> MacPortalPage? in
            let normalizedURL = MacPortalConfig.normalizedPortalURL(page.url)
            guard MacPortalConfig.isPortalURL(normalizedURL),
                  !MacPortalConfig.isLoginURL(normalizedURL) else { return nil }

            let resolvedTitle: String
            if isGenericPortalTitle(page.title) {
                let fallback = fallbackTitle(for: normalizedURL)
                resolvedTitle = isGenericPortalTitle(fallback) ? page.title : fallback
            } else {
                resolvedTitle = page.title
            }
            return MacPortalPage(
                url: normalizedURL,
                title: resolvedTitle,
                accessedAt: page.accessedAt
            )
        }
        .sorted { $0.accessedAt > $1.accessedAt }

        var seenPageIDs = Set<String>()
        let uniquePages = migrated.filter { seenPageIDs.insert($0.id).inserted }
        return Array(uniquePages.prefix(14))
    }

    private static func fallbackTitle(for url: URL) -> String {
        let titles: [String: String] = [
            "/daily-reports": "일일보고",
            "/weekly-reports": "주간보고",
            "/projects": "프로젝트",
            "/artifacts": "산출물",
            "/releases": "배포",
            "/environment": "환경 정보",
            "/slack": "Slack",
            "/logs": "로그",
            "/logs/history": "수정 히스토리",
            "/logs/errors": "오류",
            "/logs/trash": "휴지통",
            "/settings": "설정",
            "/settings/font-accessories": "폰트 액세서리",
            "/custom-tabs": "페이지 추가·관리",
        ]
        let path = normalizedPath(for: url)
        if let title = titles[path] { return title }
        if path.hasPrefix("/custom/") { return "NF Portal" }
        let name = url.deletingPathExtension().lastPathComponent.removingPercentEncoding ?? ""
        return name.isEmpty || name == "dashboard" ? "NF Portal" : name
    }

    private static func normalizedPath(for url: URL) -> String {
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return path.isEmpty ? "/" : "/\(path)"
    }

    private static func isGenericPortalTitle(_ title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "nf portal" || normalized == "nf"
    }

    private func resolveBreadcrumbs(
        _ records: [[String: Any]],
        url: URL,
        title: String
    ) -> [MacPortalBreadcrumb] {
        let resolved = records.compactMap { record -> MacPortalBreadcrumb? in
            guard let rawTitle = record["title"] as? String else { return nil }
            let clean = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let itemURL = (record["url"] as? String)
                .flatMap(URL.init(string:))
                .map(MacPortalConfig.normalizedPortalURL)
            return MacPortalBreadcrumb(title: clean, url: itemURL)
        }
        if !resolved.isEmpty { return resolved }
        return [
            MacPortalBreadcrumb(title: "NF Portal", url: URL(string: MacPortalConfig.origin)),
            MacPortalBreadcrumb(title: title, url: url)
        ]
    }
}

private extension NSColor {
    convenience init?(cssColor: String) {
        let text = cssColor.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count == 7, text.first == "#", let hex = UInt32(text.dropFirst(), radix: 16) {
            self.init(srgbRed: CGFloat(hex >> 16)/255, green: CGFloat(hex >> 8 & 255)/255,
                      blue: CGFloat(hex & 255)/255, alpha: 1)
            return
        }
        let values = cssColor
            .replacingOccurrences(of: "rgba(", with: "")
            .replacingOccurrences(of: "rgb(", with: "")
            .replacingOccurrences(of: ")", with: "")
            .split(separator: ",")
            .compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard values.count >= 3 else { return nil }
        let alpha = values.count > 3 ? values[3] : 1
        self.init(srgbRed: values[0] / 255, green: values[1] / 255, blue: values[2] / 255, alpha: alpha)
    }
}
