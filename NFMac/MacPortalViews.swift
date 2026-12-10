import AppKit
import AuthenticationServices
import SwiftUI
import WebKit

enum MacPortalTitlebarPalette {
    static let backgroundNSColor = NSColor(
        srgbRed: 40.0 / 255.0,
        green: 40.0 / 255.0,
        blue: 40.0 / 255.0,
        alpha: 1
    )
    static let background = Color(nsColor: backgroundNSColor)
    static let foreground = Color(
        nsColor: NSColor(
            srgbRed: 220.0 / 255.0,
            green: 220.0 / 255.0,
            blue: 218.0 / 255.0,
            alpha: 1
        )
    )
    static let separator = Color.white.opacity(0.18)
}

private final class MacPortalTitlebarBackgroundView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private func applyMacPortalTitlebarBackground(to window: NSWindow) {
    guard let closeButton = window.standardWindowButton(.closeButton),
          let titlebarView = closeButton.superview else { return }

    // macOS draws the traffic-light area in a separate AppKit titlebar view.
    // An opaque child must sit above the system material but below the buttons;
    // changing only the container layer is hidden by NSVisualEffectView.
    let backgroundIdentifier = NSUserInterfaceItemIdentifier("NFMacTitlebarBackground")
    let backgroundView: NSView
    if let existing = titlebarView.subviews.first(where: { $0.identifier == backgroundIdentifier }) {
        backgroundView = existing
    } else {
        let created = MacPortalTitlebarBackgroundView(frame: titlebarView.bounds)
        created.identifier = backgroundIdentifier
        created.autoresizingMask = [.width, .height]
        titlebarView.addSubview(created, positioned: .below, relativeTo: nil)
        backgroundView = created
    }
    backgroundView.frame = titlebarView.bounds
    backgroundView.wantsLayer = true
    backgroundView.layer?.backgroundColor = MacPortalTitlebarPalette.backgroundNSColor.cgColor

    [titlebarView, titlebarView.superview]
        .compactMap { $0 }
        .forEach { view in
            view.wantsLayer = true
            view.layer?.backgroundColor = MacPortalTitlebarPalette.backgroundNSColor.cgColor
        }
}

struct MacPortalRootView: View {
    @EnvironmentObject private var preferences: MacPortalPreferences
    @StateObject private var authentication = MacAuthenticationModel()
    @State private var showingIntro = true

    var body: some View {
        ZStack {
            if showingIntro {
                MacIntroView()
                    .transition(.opacity)
            } else if authentication.isAuthenticated {
                MacPortalWorkspace(authentication: authentication)
                    .transition(.opacity)
            } else {
                MacLoginView(authentication: authentication)
                .transition(.opacity)
            }
        }
        .frame(minWidth: 980, minHeight: 680)
        .preferredColorScheme(preferences.appearance.colorScheme)
        .background(MacWindowConfigurator())
        .task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation(.easeInOut(duration: 0.72)) { showingIntro = false }
        }
        .onOpenURL(perform: authentication.handle)
        .alert("안내", isPresented: Binding(
            get: { authentication.message != nil },
            set: { if !$0 { authentication.message = nil } }
        )) {
            Button("확인", role: .cancel) { authentication.message = nil }
        } message: {
            Text(authentication.message ?? "")
        }
    }
}

private struct MacIntroView: View {
    var body: some View {
        ZStack {
            MacLoginPalette.background.ignoresSafeArea()

            VStack(spacing: 20) {
                MacNoteFreeMark()
                    .frame(width: 86, height: 86)

                HStack(spacing: 8) {
                    Text("NF")
                    Text("Portal")
                }
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(MacLoginPalette.introTitle)

                Text("PROJECT OPERATIONS")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(3)
                    .foregroundStyle(MacLoginPalette.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct MacLoginView: View {
    @ObservedObject var authentication: MacAuthenticationModel
    @State private var rawAppleNonce: String?

    private let privacyURL = URL(string: "\(MacPortalConfig.origin)/privacy")!
    private let accountDeletionURL = URL(string: "\(MacPortalConfig.origin)/account-deletion")!

    var body: some View {
        ZStack {
            MacLoginPalette.background.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                MacNoteFreeMark()
                    .frame(width: 32, height: 32)

                Text("NF PROJECT OPERATIONS")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(2.2)
                    .foregroundStyle(MacLoginPalette.muted)
                    .padding(.top, 20)

                Text("NF Project Portal")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(MacLoginPalette.title)
                    .padding(.top, 12)

                Text("Apple, Gmail 또는 Google Workspace 계정으로 가입할 수 있습니다. 계정별 데이터는 분리되며 상호 동의한 회원만 서로의 프로젝트를 볼 수 있습니다.")
                    .font(.system(size: 14, weight: .regular))
                    .lineSpacing(6)
                    .foregroundStyle(MacLoginPalette.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)

                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.white)

                    HStack(spacing: 8) {
                        Image(systemName: "apple.logo")
                        Text("Apple로 로그인")
                    }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.black)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)

                    SignInWithAppleButton(.signIn) { request in
                        authentication.beginAppleRequest(request, rawNonce: &rawAppleNonce)
                    } onCompletion: { result in
                        authentication.completeAppleLogin(result, rawNonce: rawAppleNonce)
                        rawAppleNonce = nil
                    }
                    .signInWithAppleButtonStyle(.white)
                    .opacity(0.001)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .disabled(authentication.isProcessing)
                .opacity(authentication.isProcessing ? 0.72 : 1)
                .padding(.top, 32)

                Button(action: authentication.startGoogleLogin) {
                    HStack(spacing: 8) {
                        if authentication.isProcessing {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(authentication.isProcessing ? "로그인 페이지로 이동 중…" : "Google 계정으로 로그인")
                            .font(.system(size: 16, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(MacLoginPalette.blue)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(authentication.isProcessing)
                .opacity(authentication.isProcessing ? 0.72 : 1)
                .padding(.top, 12)

                Divider()
                    .overlay(MacLoginPalette.border)
                    .padding(.top, 24)

                HStack(spacing: 16) {
                    Link("개인정보처리방침", destination: privacyURL)
                    Link("계정 및 데이터 삭제 요청", destination: accountDeletionURL)
                }
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(MacLoginPalette.muted)
                .padding(.top, 16)
            }
            .padding(32)
            .frame(width: 448)
            .background(MacLoginPalette.card)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(MacLoginPalette.border, lineWidth: 1) }
        }
        .overlay(alignment: .bottomTrailing) {
            Text(MacAppVersion.displayText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacLoginPalette.muted)
                .padding(16)
        }

    }


}

private enum MacLoginPalette {
    static let background = Color(red: 0.098, green: 0.098, blue: 0.098)
    static let card = Color(red: 0.125, green: 0.125, blue: 0.125)
    static let border = Color(red: 0.20, green: 0.20, blue: 0.20)
    static let title = Color(red: 0.831, green: 0.831, blue: 0.831)
    static let body = Color(red: 0.651, green: 0.651, blue: 0.651)
    static let muted = Color(red: 0.561, green: 0.561, blue: 0.561)
    static let blue = Color(red: 0.184, green: 0.494, blue: 0.847)
    static let borderLight = Color(red: 0.561, green: 0.718, blue: 1.0)
    static let borderDeep = Color(red: 0.122, green: 0.333, blue: 0.820)
    static let borderBlue = Color(red: 0.275, green: 0.404, blue: 0.925)
    static let introTitle = Color(red: 0.930, green: 0.930, blue: 0.930)
    static let mint = Color(red: 0.231, green: 0.965, blue: 0.722)
}

struct MacNoteFreeMark: View {
    var foreground = MacLoginPalette.introTitle

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height

            ZStack {
                Capsule()
                    .fill(foreground)
                    .frame(width: width * 0.08, height: height * 0.72)
                    .position(x: width * 0.20, y: height * 0.50)
                Capsule()
                    .fill(foreground)
                    .frame(width: width * 0.08, height: height * 0.84)
                    .rotationEffect(.degrees(-30))
                    .position(x: width * 0.42, y: height * 0.50)
                Capsule()
                    .fill(foreground)
                    .frame(width: width * 0.08, height: height * 0.72)
                    .position(x: width * 0.62, y: height * 0.50)
                Capsule()
                    .fill(foreground)
                    .frame(width: width * 0.34, height: height * 0.08)
                    .position(x: width * 0.75, y: height * 0.16)
                Capsule()
                    .fill(MacLoginPalette.mint)
                    .frame(width: width * 0.25, height: height * 0.08)
                    .position(x: width * 0.72, y: height * 0.50)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("NoteFree")
    }
}

private struct MacPortalPaneFramesPreferenceKey: PreferenceKey {
    static var defaultValue: [MacPortalPaneSelection: CGRect] = [:]
    static func reduce(value: inout [MacPortalPaneSelection: CGRect], nextValue: () -> [MacPortalPaneSelection: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct MacPrimaryPaneWidthPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let nextValue = nextValue()
        if nextValue > 0 {
            value = nextValue
        }
    }
}

private struct MacPortalWorkspace: View {
    @EnvironmentObject private var preferences: MacPortalPreferences
    @ObservedObject var authentication: MacAuthenticationModel
    @StateObject private var primary = MacPortalBrowserModel(identifier: "primary")
    @StateObject private var secondary = MacPortalBrowserModel(identifier: "secondary")
    @StateObject private var tabTransfer = MacPortalTabTransfer()
    @State private var slideRouter = MacPortalSlideRouter()
    @State private var slideRoutingError: String?
    @State private var workspaceRequestBusy = false
    @State private var entryChallenges: [MacPortalPaneSelection: MacProjectEntryChallenge] = [:]
    @State private var entryFallbackID: String?
    @State private var entryResumeID: UUID?
    @State private var isSplit = false
    @State private var activePane: MacPortalPaneSelection = .primary
    @State private var isPDFLibraryPresented = false
    @State private var globalSearchPane: MacPortalPaneSelection?
    @State private var lastGlobalSearchPane: MacPortalPaneSelection = .primary
    @State private var globalSearchQuery = ""
    @State private var showsSearchPDFLibrary = false
    @State private var remotePDFRequest: MacPDFRemoteRequest?
    @State private var isRemotePDFClosing = false
    @State private var remotePDFPane: MacPortalPaneSelection = .primary
    @State private var paneFrames: [MacPortalPaneSelection: CGRect] = [:]
    @State private var primaryPaneWidth: CGFloat = 0
    @State private var titlebarLeadingInset: CGFloat = 0

    private var sharedEntry: MacProjectEntryChallenge? {
        guard isSplit, let left = entryChallenges[.primary], left.id == entryChallenges[.secondary]?.id else { return nil }
        return left
    }

    private var showsSharedEntry: Bool { sharedEntry.map { $0.id != entryFallbackID } ?? false }
    private var shieldsWorkspace: Bool { showsSharedEntry || entryResumeID != nil }

    var body: some View {
        HSplitView {
            MacPortalPane(
                model: primary,
                isActive: activePane == .primary,
                onActivate: { activePane = .primary },
                onSidebarNavigate: navigateFromSharedSidebar
            )
            .frame(minWidth: 480)
            .background { if isSplit && !shieldsWorkspace { MacWorkspaceDivider() } }
            .background(MacPortalTabDropRegion(transfer: tabTransfer, pane: primary.identifier))
            .overlay { if tabTransfer.targetPane == primary.identifier { MacPortalTabDropHighlight() } }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: MacPrimaryPaneWidthPreferenceKey.self,
                        value: proxy.size.width
                    )
                    .preference(key: MacPortalPaneFramesPreferenceKey.self, value: [.primary: proxy.frame(in: .named("portal.workspace"))])
                }
            }

            if isSplit {
                MacPortalPane(
                    model: secondary,
                    isActive: activePane == .secondary,
                    onActivate: { activePane = .secondary },
                    onSidebarNavigate: navigateFromSharedSidebar
                )
                .frame(minWidth: 480)
                .overlay {
                    if sharedEntry?.id == entryFallbackID, entryFallbackID != nil {
                        secondary.themeBackground
                    }
                }
                .accessibilityHidden(sharedEntry?.id == entryFallbackID && entryFallbackID != nil)
                .background(MacPortalTabDropRegion(transfer: tabTransfer, pane: secondary.identifier))
                .overlay { if tabTransfer.targetPane == secondary.identifier { MacPortalTabDropHighlight() } }
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: MacPortalPaneFramesPreferenceKey.self, value: [.secondary: proxy.frame(in: .named("portal.workspace"))])
                    }
                }
            }
        }
        .allowsHitTesting(!shieldsWorkspace)
        .accessibilityHidden(shieldsWorkspace)
        .coordinateSpace(name: "portal.workspace")
        .ignoresSafeArea(.container, edges: .top)
        .onPreferenceChange(MacPortalPaneFramesPreferenceKey.self) { paneFrames = $0 }
        .onPreferenceChange(MacPrimaryPaneWidthPreferenceKey.self) { width in
            if width > 0, abs(primaryPaneWidth - width) > 0.5 {
                primaryPaneWidth = width
            }
        }
        .background {
            MacTitlebarAccessory(onLeadingInsetChange: { inset in
                if abs(titlebarLeadingInset - inset) > 0.5 {
                    titlebarLeadingInset = inset
                }
            }) {
                HStack(spacing: 0) {
                    if isSplit, primaryPaneWidth > titlebarLeadingInset {
                        primaryToolbar
                            .frame(width: primaryPaneWidth - titlebarLeadingInset)
                    } else {
                        primaryToolbar
                            .frame(maxWidth: .infinity)
                    }

                    if isSplit {
                        secondaryToolbar
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .frame(width: 0, height: 0)
        }
        .onAppear {
            tabTransfer.configure(primary: primary, secondary: secondary)
            configureCallbacks(for: primary)
            configureCallbacks(for: secondary)
            if preferences.slideDestination != .current && !isSplit { toggleSplit() }
            configureSlideRouting()
            refreshPDFLibraryState()
        }
        .onDisappear {
            tabTransfer.cancel(animated: false)
            slideRouter.onFailure = nil
        }
        .onChange(of: preferences.slideDestination) { _, _ in configureSlideRouting() }
        .onChange(of: isSplit) { _, split in
            configureSlideRouting()
            if !split {
                entryChallenges[.secondary] = nil
                entryFallbackID = nil
                entryResumeID = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .macPortalProjectEntry)) { receiveProjectEntry($0) }
        .onReceive(NotificationCenter.default.publisher(for: .init("nfPortalWorkspaceRequest"))) { note in
            guard let source = note.object as? MacPortalBrowserModel,
                  source === primary || source === secondary,
                  let enabled = note.userInfo?["enabled"] as? Bool, enabled != isSplit, !workspaceRequestBusy else { return }
            workspaceRequestBusy = true
            publishWorkspaceBusy(true)
            Task { @MainActor in
                defer { workspaceRequestBusy = false; publishWorkspaceBusy(false) }
                do {
                    for model in isSplit ? [primary, secondary] : [source] {
                        guard let view = model.webView else { return }
                        _ = try await view.callAsyncJavaScript("if (typeof window.__nfDisplayPrepare !== 'function') throw new Error('페이지 로딩 후 다시 시도해 주세요.'); await Promise.race([window.__nfDisplayPrepare(), new Promise((_, reject) => setTimeout(() => reject(new Error('저장 확인 시간 초과')), 20000))]); return true;", arguments: [:], in: nil, contentWorld: .page)
                    }
                    if enabled != isSplit { toggleSplit() }
                } catch { slideRoutingError = "변경 내용을 저장하지 못했습니다. 페이지 로딩과 저장 상태를 확인해 주세요." }
            }
        }
        .alert("슬라이드 표시 위치", isPresented: Binding(get: { slideRoutingError != nil }, set: { if !$0 { slideRoutingError = nil } })) {
            Button("확인", role: .cancel) { slideRoutingError = nil }
        } message: { Text(slideRoutingError ?? "") }
        .onChange(of: tabTransfer.completedPane) { _, pane in
            guard let pane else { return }
            activePane = pane == secondary.identifier ? .secondary : .primary
        }
        .onReceive(NotificationCenter.default.publisher(for: MacPDFLocalStorageRepository.didChangeNotification)) { _ in
            refreshPDFLibraryState()
        }
        .overlay(alignment: .trailing) {
            if let request = remotePDFRequest {
                MacResizableRemotePDFPanel(
                    request: request,
                    storesLocally: preferences.pdfLocalStorageEnabled,
                    isClosing: isRemotePDFClosing,
                    onClose: closeRemotePDFPreview,
                    onClosed: {
                        guard remotePDFRequest?.id == request.id else { return }
                        remotePDFRequest = nil
                        refreshPDFLibraryState()
                    },
                    paneBounds: isSplit ? paneFrames[remotePDFPane] : nil,
                    containerBounds: isSplit ? (paneFrames[remotePDFPane] ?? .zero) : nil
                )
            }
        }
        .sheet(isPresented: $isPDFLibraryPresented, onDismiss: refreshPDFLibraryState) {
            MacPDFLibraryView(onSelectAttachment: openLibraryAttachment)
                .frame(minWidth: 820, minHeight: 620)
        }
        .overlay {
            if showsSearchPDFLibrary {
                GeometryReader { geometry in
                    let container = MacPDFSlidePanelLayout.containerFrame(paneBounds: isSplit ? paneFrames[.secondary] : nil, availableSize: geometry.size)
                    let frame = MacPDFSlidePanelLayout.frame(preferredWidth: nil, availableSize: container.size)
                        .offsetBy(dx: container.minX, dy: container.minY)
                    MacPDFLibraryView(onRequestClose: dismissSearchPDFLibrary, onSelectDocument: openSearchPDF, onSelectAttachment: openLibraryAttachment)
                        .frame(width: frame.width, height: frame.height)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .clipped()
                        .position(x: frame.midX, y: frame.midY)
                }
                .transition(isSplit ? .opacity : .move(edge: .trailing))
            }
        }
        .overlay {
            if let pane = globalSearchPane {
                let model = pane == .secondary ? secondary : primary
                MacPortalGlobalSearch(webView: model.webView,
                    repository: MacPDFLocalStorageRepository(), includesLibrary: true,
                    fallbackPalette: MacPortalSearchPalette(
                        background: NSColor(model.themeBackground), foreground: NSColor(model.themeForeground)
                    ),
                    query: $globalSearchQuery,
                    onOpen: { try await openGlobalSearchResult($0, source: pane) },
                    onClose: { globalSearchPane = nil })
            }
        }
        .overlay {
            if shieldsWorkspace {
                ZStack {
                    primary.themeBackground
                    if entryResumeID != nil {
                        ProgressView("잠금 해제 확인 중…")
                    } else if let challenge = sharedEntry {
                        MacProjectEntryPrompt(challenge: challenge, submit: { credential in
                            let result = try await projectEntryCommand("unlock", model: primary, lockID: challenge.id, credential: credential)
                            if ["reset", "reloadRequired"].contains(result["mode"] ?? "") {
                                entryFallbackID = challenge.id
                                primary.webView?.window?.makeFirstResponder(primary.webView)
                            }
                            if let error = result["error"] { return error }
                            return ["entry", "reload", "reset"].contains(result["mode"] ?? "") ? nil : "잠금 상태를 확인한 뒤 다시 시도해 주세요."
                        }, showRecovery: {
                            entryFallbackID = challenge.id
                            primary.webView?.window?.makeFirstResponder(primary.webView)
                        })
                        .id(challenge.id)
                    }
                }
                .foregroundStyle(primary.themeForeground)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .init("nfPortalMacGlobalSearch"))) { note in
            guard let model = note.object as? MacPortalBrowserModel, model === primary || model === secondary else { return }
            primary.dismissTransientSidebarAfterSelection()
            showGlobalSearch(resuming: note.userInfo?["resume"] as? Bool == true)
        }
        .background {
            MacPortalSearchShortcut(open: { showGlobalSearch() }, dismiss: {
                guard globalSearchPane != nil else { return false }
                globalSearchPane = nil
                return true
            }).frame(width: 0, height: 0)
        }
    }

    private func receiveProjectEntry(_ notification: Notification) {
        guard let source = notification.object as? MacPortalBrowserModel, source === primary || source === secondary,
              let action = notification.userInfo?["action"] as? String else { return }
        let pane: MacPortalPaneSelection = source === primary ? .primary : .secondary
        guard pane == .primary || isSplit else { return }
        if action == "navigation" {
            entryChallenges[pane] = nil
            entryFallbackID = nil
            return
        }
        guard let lockID = notification.userInfo?["lockId"] as? String else { return }
        if action == "locked", let title = notification.userInfo?["title"] as? String {
            entryChallenges[pane] = MacProjectEntryChallenge(id: lockID, title: title, canRecover: notification.userInfo?["canRecover"] as? Bool ?? false)
            return
        }
        if entryChallenges[pane]?.id == lockID { entryChallenges[pane] = nil }
        // A Server Action may re-render the submitting view before its success message.
        guard action == "unlocked", isSplit else { return }
        entryFallbackID = nil
        let opposite: MacPortalPaneSelection = pane == .primary ? .secondary : .primary
        guard entryChallenges[opposite]?.id == lockID else { return }
        let model = opposite == .primary ? primary : secondary
        let attempt = UUID()
        entryResumeID = attempt
        Task { @MainActor in
            defer { if entryResumeID == attempt { entryResumeID = nil } }
            for delay in [0, 100, 250] {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard entryResumeID == attempt, entryChallenges[opposite]?.id == lockID else { return }
                let result = try? await projectEntryCommand("resume", model: model, lockID: lockID)
                if result?["mode"] == "entry" { return }
            }
        }
    }

    private func projectEntryCommand(_ action: String, model: MacPortalBrowserModel, lockID: String, credential: String? = nil) async throws -> [String: String] {
        guard let view = model.webView, let url = view.url, url.scheme == "https", MacPortalConfig.isPortalURL(url) else {
            throw CocoaError(.fileReadNoPermission)
        }
        let result = try await view.callAsyncJavaScript(
            "return await window.__nfMacProjectEntry?.(action, lockID, credential) ?? { mode: 'unavailable' };",
            arguments: ["action": action, "lockID": lockID, "credential": credential ?? ""],
            in: nil, contentWorld: .page
        )
        return result as? [String: String] ?? [:]
    }

    private func showGlobalSearch(resuming: Bool = false) {
        guard globalSearchPane == nil else { return }
        if !resuming {
            lastGlobalSearchPane = activePane
            globalSearchQuery = ""
        }
        globalSearchPane = isSplit ? lastGlobalSearchPane : .primary
    }

    private func openGlobalSearchResult(_ result: MacPortalSearchResult, source: MacPortalPaneSelection) async throws {
        if let document = result.document { openSearchPDF(document); return }
        if result.kind == "library" {
            closeRemotePDFPreview()
            withAnimation(MacPDFSlidePanelLayout.animation) { showsSearchPDFLibrary = true }
            return
        }
        let sourceModel = source == .secondary ? secondary : primary
        let destination = result.openInCurrentPane == true || !isSplit ? sourceModel : secondary
        guard let href = result.href, let view = destination.webView, let url = view.url,
              url.scheme == "https", MacPortalConfig.isPortalURL(url) else { throw searchOpenError() }
        do {
            if sourceModel !== destination, let sourceView = sourceModel.webView,
               let sourceURL = sourceView.url, sourceURL.scheme == "https", MacPortalConfig.isPortalURL(sourceURL) {
                _ = try await sourceView.callAsyncJavaScript(
                    "await window.__nfGlobalSearchPrepare?.(); return true;", arguments: [:], in: nil, contentWorld: .page)
            }
            let item: [String: Any] = ["id": result.id, "href": href, "title": result.title,
                "kind": result.kind, "openInCurrentPane": result.openInCurrentPane == true]
            let opened = try await view.callAsyncJavaScript(
                "return typeof window.__nfGlobalSearchOpen === 'function' && await window.__nfGlobalSearchOpen(item);",
                arguments: ["item": item], in: nil, contentWorld: .page)
            guard opened as? Bool == true else { throw searchOpenError() }
        } catch { throw searchOpenError() }
        let targetPane: MacPortalPaneSelection = destination === secondary ? .secondary : .primary
        if !isSplit || targetPane == .secondary { dismissSearchPDFLibrary() }
        if remotePDFRequest != nil, !isSplit || remotePDFPane == targetPane { closeRemotePDFPreview() }
        activePane = targetPane
    }

    private func searchOpenError() -> NSError {
        NSError(domain: "NFPortalSearch", code: 1, userInfo: [NSLocalizedDescriptionKey: "선택한 페이지를 열 수 없습니다. 페이지 로딩과 저장 상태를 확인해 주세요."])
    }

    private func dismissSearchPDFLibrary() {
        withAnimation(MacPDFSlidePanelLayout.animation) { showsSearchPDFLibrary = false }
    }

    private func openLibraryAttachment(_ request: MacPDFRemoteRequest) {
        isPDFLibraryPresented = false
        dismissSearchPDFLibrary()
        remotePDFPane = isSplit ? .secondary : .primary
        activePane = remotePDFPane
        presentRemotePDFPreview(request)
    }

    private func openSearchPDF(_ document: MacLocalPDFDocument) {
        dismissSearchPDFLibrary()
        remotePDFPane = isSplit ? .secondary : .primary
        activePane = remotePDFPane
        let request = MacPDFRemoteRequest(url: document.localFileURL, cookieHeader: nil, localDocument: document)
        presentRemotePDFPreview(request)
    }

    private func configureCallbacks(for model: MacPortalBrowserModel) {
        model.onGoogleLogin = authentication.startGoogleLogin
        model.onLogout = authentication.logout
        model.onAuthenticationRequired = authentication.requireLogin
        model.onOpenPDFDocuments = {
            activePane = model.identifier == secondary.identifier ? .secondary : .primary
            isPDFLibraryPresented = true
        }
        model.onPreviewPDFAttachment = { request in
            activePane = model.identifier == secondary.identifier ? .secondary : .primary
            remotePDFPane = preferences.slideDestination.pane(source: activePane, isSplit: isSplit)
            presentRemotePDFPreview(request)
        }
    }

    private func presentRemotePDFPreview(_ request: MacPDFRemoteRequest) {
        isRemotePDFClosing = false
        remotePDFRequest = request
    }

    private func closeRemotePDFPreview() {
        guard remotePDFRequest != nil else { return }
        isRemotePDFClosing = true
    }

    private func refreshPDFLibraryState() {
        primary.refreshLocalPDFDocumentCount()
        secondary.refreshLocalPDFDocumentCount()
    }

    private func publishWorkspaceBusy(_ busy: Bool) {
        for model in [primary, secondary] {
            guard let view = model.webView, let url = view.url,
                  url.scheme == "https", MacPortalConfig.isPortalURL(url) else { continue }
            view.evaluateJavaScript("window.__nfNativeWorkspace = {enabled: \(isSplit), busy: \(busy)}; window.dispatchEvent(new Event('nfPortalWorkspaceState'));")
        }
    }

    private func toggleSplit() {
        if isSplit && slideRouter.hasOpenSlides {
            slideRoutingError = "편집 중인 슬라이드를 먼저 닫은 뒤 좌우 분할을 닫아 주세요. 저장 중인 내용을 보호하기 위한 안내입니다."
            return
        }
        tabTransfer.cancel(animated: false)
        if isSplit {
            activePane = .primary
            isSplit = false
            return
        }

        secondary.cloneState(from: primary, sidebarHidden: true)
        activePane = .primary
        isSplit = true
    }

    private func configureSlideRouting() {
        slideRouter.configure(primary: primary, secondary: secondary,
                              destination: preferences.slideDestination, isSplit: isSplit)
        slideRouter.onFailure = { slideRoutingError = $0 }
    }

    private func selectSlideDestination(_ destination: MacPortalSlideDestination) {
        if destination == preferences.slideDestination && (destination == .current || isSplit) { return }
        guard !slideRouter.hasOpenSlides else {
            slideRoutingError = "열린 슬라이드를 먼저 닫은 뒤 표시 위치를 변경해 주세요."
            return
        }
        if destination != .current, !isSplit { toggleSplit() }
        preferences.slideDestination = destination
        if remotePDFRequest != nil {
            remotePDFPane = destination.pane(source: remotePDFPane, isSplit: isSplit)
        }
        configureSlideRouting()
    }

    private func toggleSharedSidebar() {
        primary.toggleSidebar()
    }

    private func navigateFromSharedSidebar(to url: URL) {
        primary.dismissTransientSidebarAfterSelection()
        secondary.dismissTransientSidebarAfterSelection()
        let target = isSplit && activePane == .secondary ? secondary : primary
        target.navigate(to: url)
    }

    private var primaryToolbar: some View {
        MacPortalToolbar(
            model: primary,
            tabTransfer: tabTransfer,
            preferences: preferences,
            isSplit: isSplit,
            sidebarHidden: primary.sidebarHidden,
            showsSidebarButton: true,
            showsTrailingControls: !isSplit,
            onToggleSidebar: toggleSharedSidebar,
            onToggleSplit: toggleSplit,
            onActivate: { activePane = .primary },
            onSearch: { showGlobalSearch() },
            onSelectSlideDestination: selectSlideDestination
        )
    }

    private var secondaryToolbar: some View {
        MacPortalToolbar(
            model: secondary,
            tabTransfer: tabTransfer,
            preferences: preferences,
            isSplit: true,
            sidebarHidden: primary.sidebarHidden,
            showsSidebarButton: false,
            showsTrailingControls: true,
            onToggleSidebar: toggleSharedSidebar,
            onToggleSplit: toggleSplit,
            onActivate: { activePane = .secondary },
            onSearch: { showGlobalSearch() },
            onSelectSlideDestination: selectSlideDestination
        )
    }
}

struct MacResizableRemotePDFPanel: View {
    let request: MacPDFRemoteRequest
    let storesLocally: Bool
    let isClosing: Bool
    let onClose: () -> Void
    let onClosed: () -> Void
    var paneBounds: CGRect?
    var editorDirectory: URL?
    var containerBounds: CGRect?

    @State private var preferredWidth: CGFloat?
    @State private var resizeStartWidth: CGFloat?
    @State private var isResizing = false
    @State private var isPaneExpanded = false
    @StateObject private var presentation = MacPDFViewerWindowState()

    var body: some View {
        GeometryReader { geometry in
            let container = MacPDFSlidePanelLayout.containerFrame(paneBounds: containerBounds, availableSize: geometry.size)
            let panelWidth = MacPDFSlidePanelLayout.width(
                preferredWidth: preferredWidth,
                for: container.width
            )
            let expanded = isPaneExpanded && paneBounds != nil
            let bounds = MacPDFSlidePanelLayout.frame(preferredWidth: preferredWidth, availableSize: container.size,
                                                      expandedPane: expanded ? (containerBounds == nil ? paneBounds : CGRect(origin: .zero, size: container.size)) : nil)

            ZStack(alignment: .leading) {
                MacPDFMovableViewer(presentation: presentation, content: MacRemotePDFPreviewView(
                    request: request,
                    storesLocally: storesLocally,
                    isContainerResizing: isResizing,
                    onClose: onClose,
                    isFullscreen: presentation.isFullscreen,
                    onToggleFullscreen: {
                        isResizing = false; resizeStartWidth = nil
                        if presentation.isFullscreen { presentation.exit() }
                        else { presentation.enterEmbeddedFullscreen(title: request.url.lastPathComponent) }
                    },
                    isPaneExpanded: expanded,
                    onTogglePaneExpanded: paneBounds == nil ? nil : {
                        isResizing = false; resizeStartWidth = nil
                        withAnimation(.easeInOut(duration: 0.22)) { isPaneExpanded.toggle() }
                    },
                    editorDirectory: editorDirectory
                ).ignoresSafeArea(.container, edges: .top))

                if !presentation.isFullscreen && !expanded { MacPDFPanelResizeHandle()
                    .gesture(
                        // The handle moves as the panel width changes. Local
                        // translation feeds that movement back into the next
                        // drag update, making the boundary oscillate.
                        DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .onChanged { value in
                                let startWidth = resizeStartWidth ?? panelWidth
                                if resizeStartWidth == nil {
                                    resizeStartWidth = startWidth
                                    isResizing = true
                                }
                                let nextWidth = MacPDFSlidePanelLayout.width(
                                    preferredWidth: startWidth - value.translation.width,
                                    for: container.width
                                )
                                if abs((preferredWidth ?? panelWidth) - nextWidth) >= 0.5 {
                                    preferredWidth = nextWidth
                                }
                            }
                            .onEnded { _ in
                                resizeStartWidth = nil
                                isResizing = false
                            }
                    ) }
            }
            .frame(width: bounds.width, height: bounds.height)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipped()
            .overlay(alignment: .leading) {
                if !expanded {
                    Rectangle()
                        .fill(Color.primary.opacity(isResizing ? 0.38 : 0.22))
                        .frame(width: 1)
                        .allowsHitTesting(false)
                }
            }
            .modifier(PortalAttachmentVolumeSlide(width: bounds.width, isClosing: isClosing, onClosed: onClosed))
            .id(request.id)
            .position(x: bounds.midX, y: bounds.midY)
            .frame(width: container.width, height: container.height)
            .clipped()
            .position(x: container.midX, y: container.midY)
            .transaction { transaction in
                if isResizing {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
        }
        // Use the overlay's full-height workspace, not HSplitView's safe-area
        // inset pane origin. The layout reserves the title-bar tabs once.
        .ignoresSafeArea(.container, edges: .top)
        .onChange(of: paneBounds == nil) { _, unavailable in
            if unavailable { isPaneExpanded = false }
        }
    }
}

private struct MacPDFPanelResizeHandle: View {
    @State private var isHovering = false

    var body: some View {
        Color.clear
        .contentShape(Rectangle())
        .frame(width: MacPDFSlidePanelLayout.resizeHandleWidth)
        .onHover { hovering in
            guard hovering != isHovering else { return }
            isHovering = hovering
            if hovering {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .onDisappear {
            if isHovering {
                NSCursor.pop()
            }
        }
        .accessibilityLabel("PDF 보기 너비 조절")
        .accessibilityHint("가로로 드래그하여 PDF 보기 너비를 변경합니다.")
    }
}

private struct MacPortalPane: View {
    @EnvironmentObject private var preferences: MacPortalPreferences
    @ObservedObject var model: MacPortalBrowserModel
    let isActive: Bool
    let onActivate: () -> Void
    let onSidebarNavigate: (URL) -> Void

    @State private var isFindPresented = false
    @State private var findQuery = ""
    @State private var findMatchFound: Bool?
    @State private var findRequestSequence = 0
    @FocusState private var isFindFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            // The interactive toolbar is hosted by a native title-bar accessory.
            // Keep its exact layout height here so the web view never shifts.
            model.themeBackground
                .frame(height: 32)
                .allowsHitTesting(false)
            // Breadcrumbs live inside WKWebView so web slides/fullscreen calendars
            // can cover them without resizing either the breadcrumb or document.
            portalWebView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) { MacPDFLiveEditor(surface: model.livePDFSurface) }
        }
        .background(model.themeBackground)
        .overlay(alignment: .topTrailing) {
            if isFindPresented {
                MacPortalFindBar(
                    query: $findQuery,
                    matchFound: findMatchFound,
                    isFieldFocused: $isFindFieldFocused,
                    onPrevious: { performFind(backwards: true) },
                    onNext: { performFind(backwards: false) },
                    onClose: closeFind
                )
                .padding(.top, 40)
                .padding(.trailing, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: findQuery) { _, query in
            guard isFindPresented else { return }
            if query.isEmpty {
                findRequestSequence += 1
                findMatchFound = nil
                model.clearTextFind()
            } else {
                performFind(backwards: false)
            }
        }
        // NSSplitView applies the title-bar safe area to each arranged pane.
        // Ignore it per pane so both toolbars stay beside the traffic lights.
        .ignoresSafeArea(.container, edges: .top)
    }

    private var portalWebView: some View {
        MacPortalWebView(
            model: model,
            preferences: preferences,
            isActivePane: isActive,
            onFocus: onActivate,
            onSidebarNavigate: onSidebarNavigate,
            onFindCommand: presentFind,
            onFindNextCommand: { backwards in
                if isFindPresented, !findQuery.isEmpty {
                    performFind(backwards: backwards)
                } else {
                    presentFind()
                }
            }
        )
    }

    private func presentFind() {
        onActivate()
        withAnimation(.easeOut(duration: 0.16)) {
            isFindPresented = true
        }
        Task { @MainActor in
            isFindFieldFocused = true
        }
    }

    private func performFind(backwards: Bool) {
        guard !findQuery.isEmpty else {
            isFindFieldFocused = true
            return
        }
        findRequestSequence += 1
        let requestSequence = findRequestSequence
        model.findText(findQuery, backwards: backwards) { found in
            guard requestSequence == findRequestSequence else { return }
            findMatchFound = found
        }
    }

    private func closeFind() {
        findRequestSequence += 1
        model.clearTextFind()
        findMatchFound = nil
        withAnimation(.easeIn(duration: 0.12)) {
            isFindPresented = false
        }
    }
}

private struct MacPortalFindBar: View {
    @Binding var query: String
    let matchFound: Bool?
    let isFieldFocused: FocusState<Bool>.Binding
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("문구 검색", text: $query)
                .textFieldStyle(.plain)
                .focused(isFieldFocused)
                .onSubmit(onNext)
                .frame(width: 210)

            if let matchFound {
                Text(matchFound ? "찾음" : "일치 없음")
                    .font(.caption)
                    .foregroundStyle(matchFound ? Color.secondary : Color.red)
                    .frame(minWidth: 36)
            }

            Button(action: onPrevious) {
                Image(systemName: "chevron.up")
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])
            .help("이전 결과")
            .disabled(query.isEmpty)

            Button(action: onNext) {
                Image(systemName: "chevron.down")
            }
            .keyboardShortcut("g", modifiers: .command)
            .help("다음 결과")
            .disabled(query.isEmpty)

            Button(action: onClose) {
                Image(systemName: "xmark")
            }
            .help("검색 닫기")
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.16), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .onExitCommand(perform: onClose)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("현재 페이지 문구 검색")
    }
}

struct MacPortalToolbar: View {
    @ObservedObject var model: MacPortalBrowserModel
    @ObservedObject var tabTransfer: MacPortalTabTransfer
    @ObservedObject var preferences: MacPortalPreferences
    let isSplit: Bool
    let sidebarHidden: Bool
    let showsSidebarButton: Bool
    let showsTrailingControls: Bool
    let onToggleSidebar: () -> Void
    let onToggleSplit: () -> Void
    let onActivate: () -> Void
    let onSearch: () -> Void
    var onSelectSlideDestination: (MacPortalSlideDestination) -> Void = { _ in }

    private var slideDestinationSymbol: String {
        guard isSplit else { return "rectangle.split.2x1" }
        switch preferences.slideDestination {
        case .current: return "rectangle.split.2x1.fill"
        case .right: return "rectangle.righthalf.filled"
        case .left: return "rectangle.lefthalf.filled"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if showsSidebarButton {
                Button {
                    onActivate()
                    onToggleSidebar()
                } label: {
                    Image(systemName: sidebarHidden ? "line.3.horizontal" : "sidebar.left")
                        .frame(width: 20, height: 20)
                        .offset(y: -2)
                }
                .help(sidebarHidden ? "전체 메뉴 열기" : "전체 메뉴 닫기")
                .onHover { model.setToolbarSidebarHover($0) }
                Rectangle()
                    .fill(separatorColor)
                    .frame(width: 1, height: 20)
            }
            Button {
                onActivate()
                model.goBack()
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 20, height: 20, alignment: .center)
                    .offset(y: -2)
            }
                .disabled(!model.canGoBack).help("뒤로 가기")
            Button {
                onActivate()
                model.goForward()
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 20, height: 20, alignment: .center)
                    .offset(y: -2)
            }
                .disabled(!model.canGoForward).help("앞으로 가기")
            Button {
                onActivate()
                model.reloadCurrentPage()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .frame(width: 20, height: 20, alignment: .center)
                    .offset(y: -2)
            }
            .help("현재 페이지 새로고침")
            Button(action: onSearch) {
                Image(systemName: "magnifyingglass")
                    .frame(width: 20, height: 20, alignment: .center)
                    .offset(y: -2)
            }
            .help("전체 검색 (⌘K)")
            .accessibilityLabel("전체 검색")
            Rectangle()
                .fill(separatorColor)
                .frame(width: 1, height: 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(model.pages) { page in
                        MacPortalTabButton(
                            page: page,
                            pane: model.identifier,
                            tabTransfer: tabTransfer,
                            allowsTabMove: isSplit,
                            isSelected: page.id == model.activePageID,
                            selectedBackground: model.themeBackground,
                            selectedForeground: model.themeForeground,
                            canClose: model.pages.count > 1,
                            onSelect: {
                                onActivate()
                                model.open(page)
                            },
                            onClose: { model.close(page) }
                        )
                    }
                }
                .animation(.easeInOut(duration: 0.22), value: model.pages.map(\.id))
            }
            .background(MacPortalTabDropRegion(transfer: tabTransfer, pane: model.identifier, strip: true))
            .overlay(alignment: .leading) {
                if tabTransfer.targetPane == model.identifier {
                    RoundedRectangle(cornerRadius: 2).fill(MacPortalTitlebarPalette.foreground.opacity(0.5)).frame(width: 3, height: 24)
                        .padding(.leading, 2).allowsHitTesting(false).transition(.opacity)
                }
            }
            Spacer(minLength: 4)
            if showsTrailingControls {
                Menu {
                    Text("슬라이드 팝업 표시 위치")
                    Picker("슬라이드 팝업 표시 위치", selection: Binding(
                        get: { preferences.slideDestination },
                        set: onSelectSlideDestination
                    )) {
                        ForEach(MacPortalSlideDestination.allCases) { destination in
                            Text(destination.title)
                                .tag(destination)
                                .accessibilityIdentifier("portal.slideDestination.\(destination.rawValue)")
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Divider()
                    Button(isSplit ? "좌우 분할 닫기" : "좌우 분할 열기") { onToggleSplit() }
                    Text("고정 위치를 선택하면 반대쪽에서 연 문서도 해당 영역에 표시됩니다.")
                } label: {
                    Image(systemName: slideDestinationSymbol)
                        .frame(width: 20, height: 20, alignment: .center)
                        .offset(y: -2)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("슬라이드 표시 위치 · \(preferences.slideDestination.title)")
                .accessibilityLabel("슬라이드 표시 위치 및 좌우 분할 설정")
                .accessibilityValue(preferences.slideDestination.title)
                .accessibilityIdentifier("portal.slideDestination")
                Rectangle()
                    .fill(separatorColor)
                    .frame(width: 1, height: 20)
                Menu {
                    ForEach(Array(stride(from: 80, through: 200, by: 5)), id: \.self) { percent in
                        Button(percent == preferences.zoomPercent ? "✓ \(percent)%" : "\(percent)%") {
                            preferences.zoomPercent = percent
                        }
                    }
                } label: {
                    Label("\(preferences.zoomPercent)%", systemImage: "textformat.size")
                        .frame(height: 20, alignment: .center)
                        .offset(y: -2)
                        .foregroundStyle(MacPortalTitlebarPalette.foreground)
                }
                .tint(MacPortalTitlebarPalette.foreground)
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(MacPortalTitlebarPalette.foreground)
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .frame(height: 32, alignment: .center)
        .background(MacPortalTitlebarPalette.background)
    }

    private var separatorColor: Color {
        MacPortalTitlebarPalette.separator
    }
}

private struct MacPortalTabButton: View {
    let page: MacPortalPage
    let pane: String
    @ObservedObject var tabTransfer: MacPortalTabTransfer
    let allowsTabMove: Bool
    let isSelected: Bool
    let selectedBackground: Color
    let selectedForeground: Color
    let canClose: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 2) {
            MacPortalTabPressLabel(page: page, pane: pane, transfer: tabTransfer, enabled: allowsTabMove,
                                   foreground: NSColor(isSelected ? selectedForeground : MacPortalTitlebarPalette.foreground), onSelect: onSelect)
                .fixedSize(horizontal: true, vertical: false).frame(height: 28)
                .offset(x: showsCloseButton ? 0 : 11.5)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .help(canClose ? "탭 닫기" : "마지막 탭은 닫을 수 없습니다")
            .disabled(!canClose)
            .opacity(showsCloseButton ? 1 : 0)
            .scaleEffect(showsCloseButton ? 1 : 0.85)
            .accessibilityHidden(!showsCloseButton)
            .allowsHitTesting(showsCloseButton)
            .accessibilityIdentifier("portal.tab.close.\(pane).\(page.id)")
        }
        .offset(y: -2)
        .padding(.trailing, 3)
        .frame(height: 32, alignment: .center)
        .foregroundStyle(isSelected ? selectedForeground : MacPortalTitlebarPalette.foreground)
        .background(alignment: .bottom) {
            if isSelected {
                ZStack(alignment: .bottom) {
                    UnevenRoundedRectangle(
                        topLeadingRadius: 7,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 7,
                        style: .continuous
                    )
                    .fill(selectedBackground)
                    .frame(height: 32)

                    Rectangle()
                        .fill(selectedBackground)
                        .frame(height: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .opacity(tabTransfer.pageID == page.id && tabTransfer.sourcePane == pane ? 0.3 : 1)
        .transition(.opacity.combined(with: .scale(scale: 0.94)))
        .onHover { hovering in
            guard tabTransfer.pageID == nil else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                isHovering = hovering
            }
        }
    }

    private var showsCloseButton: Bool {
        isHovering && canClose
    }
}

struct MacPortalTabDropHighlight: View {
    var body: some View {
        ZStack(alignment: .top) {
            MacPortalTitlebarPalette.background.opacity(0.10)
            RoundedRectangle(cornerRadius: 8).stroke(MacPortalTitlebarPalette.foreground.opacity(0.35), lineWidth: 2).padding(3)
            Text("놓으면 이 화면으로 탭 이동").font(.system(size: 12, weight: .semibold))
                .foregroundStyle(MacPortalTitlebarPalette.foreground)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(MacPortalTitlebarPalette.background.opacity(0.85), in: Capsule()).padding(.top, 44)
        }.allowsHitTesting(false).transition(.opacity)
    }
}

struct MacPortalSettingsView: View {
    @EnvironmentObject private var preferences: MacPortalPreferences

    var body: some View {
        TabView {
            Form {
                LabeledContent("앱") { Text("NF Project Portal") }
                LabeledContent("버전") { Text(MacAppVersion.displayText) }
                LabeledContent("플랫폼") { Text("네이티브 macOS · AppKit WebKit") }
                Toggle("PDF 파일 로컬 저장", isOn: $preferences.pdfLocalStorageEnabled)
                Text("웹의 설정 > 기본 정보와 같은 값입니다. PDF를 기기에 저장해 문서 목록에서 다시 열 수 있습니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .tabItem { Label("기본", systemImage: "gearshape") }

            Form {
                Picker("화면 테마", selection: $preferences.appearance) {
                    ForEach(MacPortalAppearance.allCases) { Text($0.title).tag($0) }
                }
                HStack {
                    Text("화면 배율")
                    Slider(
                        value: Binding(
                            get: { Double(preferences.zoomPercent) },
                            set: { preferences.zoomPercent = Int($0) }
                        ),
                        in: 80...200,
                        step: 5
                    )
                    Text("\(preferences.zoomPercent)%").monospacedDigit().frame(width: 48, alignment: .trailing)
                }
                Text("Safari와 같은 WebKit 페이지 배율로 글자·아이콘·콘텐츠가 함께 확대됩니다. 설정은 앱 종료 후에도 유지됩니다.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .tabItem { Label("화면", systemImage: "display") }
        }
        .frame(width: 560, height: 310)
    }
}

private struct MacWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { WindowView() }
    func updateNSView(_ nsView: NSView, context: Context) { (nsView as? WindowView)?.configure() }

    private final class WindowView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configure()
        }

        func configure() {
            guard let window else { return }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.backgroundColor = MacPortalTitlebarPalette.backgroundNSColor
            window.styleMask.insert([.resizable, .fullSizeContentView])
            window.minSize = NSSize(width: 980, height: 680)
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.isMovableByWindowBackground = false
            applyMacPortalTitlebarBackground(to: window)
        }
    }
}

private struct MacTitlebarAccessory: NSViewRepresentable {
    let rootView: AnyView
    let onLeadingInsetChange: (CGFloat) -> Void

    init<Content: View>(
        onLeadingInsetChange: @escaping (CGFloat) -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.onLeadingInsetChange = onLeadingInsetChange
        rootView = AnyView(content())
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(rootView: rootView, onLeadingInsetChange: onLeadingInsetChange)
    }

    func makeNSView(context: Context) -> WindowAnchorView {
        let view = WindowAnchorView()
        view.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.install(in: window)
        }
        return view
    }

    func updateNSView(_ nsView: WindowAnchorView, context: Context) {
        context.coordinator.update(
            rootView: rootView,
            onLeadingInsetChange: onLeadingInsetChange
        )
        context.coordinator.install(in: nsView.window)
    }

    static func dismantleNSView(_ nsView: WindowAnchorView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator {
        private let hostingController: NSHostingController<AnyView>
        private let accessoryController = NSTitlebarAccessoryViewController()
        private weak var installedWindow: NSWindow?
        private var resizeObserver: NSObjectProtocol?
        private var onLeadingInsetChange: (CGFloat) -> Void
        private var reportedLeadingInset: CGFloat = -1

        init(rootView: AnyView, onLeadingInsetChange: @escaping (CGFloat) -> Void) {
            hostingController = NSHostingController(rootView: rootView)
            self.onLeadingInsetChange = onLeadingInsetChange
            hostingController.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 32)
            hostingController.view.autoresizingMask = [.width]
            hostingController.view.wantsLayer = true
            hostingController.view.layer?.backgroundColor = MacPortalTitlebarPalette.backgroundNSColor.cgColor
            accessoryController.view = hostingController.view
            accessoryController.layoutAttribute = .left
        }

        func update(
            rootView: AnyView,
            onLeadingInsetChange: @escaping (CGFloat) -> Void
        ) {
            hostingController.rootView = rootView
            self.onLeadingInsetChange = onLeadingInsetChange
            resizeToWindow()
        }

        func install(in window: NSWindow?) {
            guard let window else { return }
            applyMacPortalTitlebarBackground(to: window)
            if installedWindow !== window {
                uninstall()
                installedWindow = window
                window.addTitlebarAccessoryViewController(accessoryController)
                resizeObserver = NotificationCenter.default.addObserver(
                    forName: NSWindow.didResizeNotification,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.resizeToWindow()
                }
            }
            resizeToWindow()
        }

        func uninstall() {
            if let resizeObserver {
                NotificationCenter.default.removeObserver(resizeObserver)
                self.resizeObserver = nil
            }
            guard let installedWindow,
                  let index = installedWindow.titlebarAccessoryViewControllers.firstIndex(where: { $0 === accessoryController })
            else {
                self.installedWindow = nil
                return
            }
            installedWindow.removeTitlebarAccessoryViewController(at: index)
            self.installedWindow = nil
        }

        private func resizeToWindow() {
            guard let window = installedWindow else { return }
            applyMacPortalTitlebarBackground(to: window)
            let leadingInset: CGFloat
            if let zoomButton = window.standardWindowButton(.zoomButton) {
                leadingInset = zoomButton.convert(zoomButton.bounds, to: nil).maxX + 8
            } else {
                leadingInset = 0
            }
            hostingController.view.setFrameSize(
                NSSize(width: max(320, window.frame.width - leadingInset), height: 32)
            )

            if abs(reportedLeadingInset - leadingInset) > 0.5 {
                reportedLeadingInset = leadingInset
                let callback = onLeadingInsetChange
                DispatchQueue.main.async {
                    callback(leadingInset)
                }
            }
        }
    }

    final class WindowAnchorView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}
