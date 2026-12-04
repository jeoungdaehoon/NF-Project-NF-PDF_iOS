//
//  PortalRouteView.swift
//  NF
//
//  Created by hanwha on 7/29/26.
//

import AuthenticationServices
import SwiftUI
import UniformTypeIdentifiers

/**
 Intro, OnBoarding, Login, WebView 화면 전환을 담당하는 Root Route View 입니다. ( J.D.H )
 - Version: 1.0.0
 - Date: 2026.07.29
 - SeeAlso: ``PortalRouteViewModel``, ``PortalRouteState``
 */
struct PortalRouteView: View {
    /// 현재 웹 테마의 네이티브 색상 팔레트입니다.
    @Environment(\.scenePhase) private var scenePhase
    @State private var importingShared = false
    @Environment(\.portalAppTheme) private var portalTheme
    /// Route 화면 상태와 UI 기능을 처리하는 ViewModel 입니다.
    @StateObject private var viewModel = PortalRouteViewModel()
    /// Intro 로고와 Login 카드 로고 사이의 이동 애니메이션을 관리하는 Namespace 입니다.
    @Namespace private var introLoginAnimation
    /// Google OAuth 외부 인증 세션을 관리하는 Coordinator 입니다.
    @StateObject private var oauthCoordinator = PortalOAuthSessionCoordinator()
    /// iOS 안내 Alert 메시지 입니다.
    @State private var routeMessage: String?
    /// 현재 앱 내부 PDF 미리보기로 표시할 첨부 파일 정보입니다.
    @State private var attachmentPreviewItem: PortalAttachmentPreviewItem?
    @State private var isAttachmentClosing = false
    @State private var attachmentPanelFraction: CGFloat?
    @State private var attachmentPanelDragStartWidth: CGFloat?
    @AppStorage("nf.pdf.editor.fullscreen.mode.enabled") private var isAttachmentFullscreen = false
    /// 웹 탭바에서 진입한 네이티브 PDF 문서 페이지 표시 여부입니다.
    @State private var isPDFDocumentsPresented = false
    /// Mac 메뉴의 PDF 가져오기 명령이 표시하는 시스템 파일 선택기입니다.
    @State private var isDesktopPDFImporterPresented = false
    /// 현재 로컬에 보관 중인 활성·휴지통 PDF 문서 수입니다.
    @State private var localPDFDocumentCount = 0
    /// 탭바 표시 조건과 네이티브 문서 페이지가 공유하는 로컬 저장소입니다.
    private let pdfLocalStorageRepository = PortalPDFLocalStorageRepository()
    /// 현재 Sign in with Apple 요청과 서버 검증을 연결하는 원본 nonce 입니다.
    @State private var appleRawNonce: String?

    /**
     현재 Route 목적지에 맞는 화면을 표시합니다.
     - Version: 1.0.0
     - Date: 2026.07.29
     - Returns: `some View`
     */
    var body: some View {
        ZStack {
            /// 현재 목적지 기준으로 화면을 전환합니다.
            switch viewModel.state.destination {
            case .intro:
                IntroView(
                    onFinished: {
                        /// Intro가 Login으로 직접 연결되는 경우 카드와 로고가 함께 자연스럽게 나타나도록 애니메이션을 적용합니다.
                        withAnimation(.easeInOut(duration: 0.72)) {
                            viewModel.onIntroFinished()
                        }
                    },
                    animationNamespace: introLoginAnimation
                )
                .transition(.opacity)
            case .onBoarding:
                OnBoardingView(onStartLogin: viewModel.onStartLogin)
            case .login:
                LoginView(
                    isProcessing: viewModel.state.authExchangeStatus == .exchanging,
                    onGoogleLogin: openGoogleLogin,
                    onAppleRequest: prepareAppleLogin,
                    onAppleCompletion: completeAppleLogin,
                    animationNamespace: introLoginAnimation
                )
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .center)),
                    removal: .opacity
                ))
            case .webView:
                PortalWebView(
                    portalURL: viewModel.state.portalDashboardURL,
                    loginInfo: viewModel.state.loginInfo,
                    onLoginInfo: viewModel.onLoginInfoReceived,
                    onOpenExternal: openExternalURL,
                    onPreviewAttachment: presentAttachmentPreview,
                    onLogout: viewModel.onPortalLogout,
                    onAccountAccessIssue: viewModel.onPortalAccountAccessIssue,
                    onAccountDeleted: viewModel.onAccountDeleted,
                    onNetworkUnavailable: viewModel.onPortalNetworkUnavailable,
                    onAutoLoginChanged: viewModel.onAutoLoginChanged,
                    autoLoginEnabled: viewModel.state.isAutoLoginEnabled,
                    onPDFLocalStorageChanged: viewModel.onPDFLocalStorageChanged,
                    pdfLocalStorageEnabled: viewModel.state.isPDFLocalStorageEnabled,
                    onOpenPDFDocuments: openPDFDocuments,
                    localPDFDocumentCount: localPDFDocumentCount
                )
            case .setup:
                LoginView(
                    isProcessing: false,
                    onGoogleLogin: openGoogleLogin,
                    onAppleRequest: prepareAppleLogin,
                    onAppleCompletion: completeAppleLogin,
                    animationNamespace: introLoginAnimation
                )
            }
        }
        .animation(.easeInOut(duration: 0.72), value: viewModel.state.destination)
        .background(portalTheme.backgroundColor.ignoresSafeArea())
        .onOpenURL { url in
            if url.isFileURL {
                importExternalPDF(url)
                return
            }
            /// 앱 외부 Deep Link로 인증 결과가 들어온 경우 LoginInfo로 변환합니다.
            if let loginInfo = LoginInfo(url: url) {
                viewModel.onLoginInfoReceived(loginInfo)
            }
        }
        .onChange(of: viewModel.state.authExchangeMessage) { _, message in
            /// ViewModel의 일회성 메시지를 Alert로 표시합니다.
            routeMessage = message
        }
        .overlay(alignment: .trailing) {
            GeometryReader { geometry in
                if let item = attachmentPreviewItem {
                    let availableWidth = geometry.size.width
                    let panelWidth = PortalAttachmentPanelLayout.width(
                        for: availableWidth, fraction: attachmentPanelFraction, fullscreen: isAttachmentFullscreen
                    )
                    PortalPDFPreviewView(
                        item: item,
                        onPDFLocalStorageEnabled: {
                            viewModel.onPDFLocalStorageChanged(true)
                        },
                        onClose: {
                            if attachmentPreviewItem?.id == item.id { isAttachmentClosing = true }
                        },
                        usesCompactTitleBar: true
                    )
                    .frame(width: panelWidth)
                    .frame(maxHeight: .infinity)
                    .background(portalTheme.backgroundColor)
                    .clipped()
                    .overlay(alignment: .leading) {
                        if !isAttachmentFullscreen {
                            attachmentPanelResizeHandle(availableWidth: availableWidth, panelWidth: panelWidth)
                                // gesture/contentShape 바깥의 여백: 타이틀바 X 버튼으로 터치를 통과시킵니다.
                                .padding(.top, PortalAttachmentPanelLayout.titleBarHeight)
                        }
                    }
                    .shadow(color: .black.opacity(0.2), radius: 16, x: -6)
                    .modifier(PortalAttachmentVolumeSlide(width: panelWidth, isClosing: isAttachmentClosing) {
                        if attachmentPreviewItem?.id == item.id { attachmentPreviewItem = nil }
                    })
                    .id(item.id)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .fullScreenCover(isPresented: $isPDFDocumentsPresented) {
            PortalPDFDocumentsView()
        }
        .task {
            refreshLocalPDFDocumentCount()
            await importSharedDocuments()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await importSharedDocuments() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: IncomingDocuments.sessionDidChange)) { _ in
            Task { await importSharedDocuments() }
        }
        .onReceive(NotificationCenter.default.publisher(for: PortalPDFLocalStorageRepository.didChangeNotification)) { _ in
            refreshLocalPDFDocumentCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: .nfDesktopOpenPDFLibrary)) { _ in
            openPDFDocuments()
        }
        .onReceive(NotificationCenter.default.publisher(for: .nfDesktopImportPDF)) { _ in
            isDesktopPDFImporterPresented = true
        }
        .fileImporter(
            isPresented: $isDesktopPDFImporterPresented,
            allowedContentTypes: [.pdf, .image, .plainText] + ["ppt", "pptx", "md"].compactMap { UTType(filenameExtension: $0) },
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                importExternalPDF(url)
            case .failure:
                routeMessage = "PDF 파일을 선택하지 못했습니다."
            }
        }
        .alert("안내", isPresented: routeMessageBinding) {
            if !IncomingDocuments.pending().isEmpty {
                Button("문서 다시 가져오기") { Task { await importSharedDocuments() } }
            }
            Button("확인") {
                viewModel.onRouteMessageConsumed()
            }
        } message: {
            Text(routeMessage ?? "")
        }
    }

    /**
     Google OAuth 외부 인증을 시작합니다.
     - Version: 1.0.0
     - Date: 2026.07.29
     */
    private func openGoogleLogin() {
        oauthCoordinator.start(url: viewModel.state.portalLoginURL) { result in
            switch result {
            case .success(let loginInfo):
                /// 외부 인증이 성공한 경우 서버 세션 교환을 시작합니다.
                viewModel.onLoginInfoReceived(loginInfo)
            case .failure:
                /// 사용자가 인증을 취소하거나 Callback이 유효하지 않으면 Login 화면에 머무릅니다.
                routeMessage = "Google 로그인을 완료하지 못했습니다. 다시 시도해 주세요."
            }
        }
    }

    /** Apple 인증 요청에 사용자 정보 scope와 재전송 방지 nonce를 설정합니다. */
    private func prepareAppleLogin(_ request: ASAuthorizationAppleIDRequest) {
        do {
            let rawNonce = try AppleSignInNonce.random()
            appleRawNonce = rawNonce
            request.requestedScopes = [.fullName, .email]
            request.nonce = AppleSignInNonce.sha256(rawNonce)
        } catch {
            appleRawNonce = nil
            routeMessage = "Apple 로그인을 준비하지 못했습니다. 다시 시도해 주세요."
        }
    }

    /** Apple 인증 결과를 NF 서버 검증 및 Portal 세션 교환 흐름으로 전달합니다. */
    private func completeAppleLogin(_ result: Result<ASAuthorization, Error>) {
        defer { appleRawNonce = nil }
        guard case .success(let authorization) = result,
              let appleCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let rawNonce = appleRawNonce,
              let tokenData = appleCredential.identityToken,
              let identityToken = String(data: tokenData, encoding: .utf8) else {
            if case .failure(let error) = result,
               (error as? ASAuthorizationError)?.code == .canceled {
                return
            }
            routeMessage = "Apple 로그인을 완료하지 못했습니다. 다시 시도해 주세요."
            return
        }

        let authorizationCode = appleCredential.authorizationCode
            .flatMap { String(data: $0, encoding: .utf8) }
        let fullName = AppleLoginFullName(
            givenName: appleCredential.fullName?.givenName,
            familyName: appleCredential.fullName?.familyName
        )
        viewModel.onAppleCredentialReceived(AppleLoginCredential(
            identityToken: identityToken,
            authorizationCode: authorizationCode,
            rawNonce: rawNonce,
            fullName: fullName
        ))
    }

    /**
     Portal 첨부 파일을 앱 내부 PDF 미리보기 전체 화면으로 표시합니다.
     - Version: 1.0.0
     - Date: 2026.07.30
     - Parameters:
        - item: PDF 미리보기 화면에 전달할 첨부 파일 정보입니다.
     */
    private func presentAttachmentPreview(_ item: PortalAttachmentPreviewItem) {
        // 웹 페이지/스크롤 위치는 유지하고 네이티브 PDFView만 오른쪽에 표시합니다.
        isAttachmentClosing = false
        isAttachmentFullscreen = false
        attachmentPreviewItem = item
    }

    private func attachmentPanelResizeHandle(availableWidth: CGFloat, panelWidth: CGFloat) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 32)
            .contentShape(Rectangle())
            .overlay {
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 15))
                    .frame(width: 30, height: 38)
                    .background(portalTheme.backgroundColor, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(portalTheme.mutedColor.opacity(0.4)))
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    guard availableWidth > 0 else { return }
                    let start = attachmentPanelDragStartWidth ?? panelWidth
                    attachmentPanelDragStartWidth = start
                    let width = PortalAttachmentPanelLayout.resizedWidth(
                        startWidth: start, translation: value.translation.width, availableWidth: availableWidth
                    )
                    attachmentPanelFraction = width / availableWidth
                }
                .onEnded { _ in attachmentPanelDragStartWidth = nil })
            .accessibilityLabel("PDF 패널 너비 조절")
            .accessibilityValue("\(Int(panelWidth)) 포인트")
            .accessibilityAdjustableAction { direction in
                guard availableWidth > 0 else { return }
                let delta: CGFloat = direction == .increment ? -40 : 40
                attachmentPanelFraction = PortalAttachmentPanelLayout.resizedWidth(
                    startWidth: panelWidth, translation: delta, availableWidth: availableWidth
                ) / availableWidth
            }
    }

    /** 웹 탭바의 PDF 문서 메뉴에서 네이티브 문서 페이지로 전환합니다. */
    private func openPDFDocuments() {
        refreshLocalPDFDocumentCount()
        isPDFDocumentsPresented = true
    }

    /** Files 앱이나 공유 화면에서 전달한 PDF를 네이티브 문서 라이브러리에 저장합니다. */
    private func importExternalPDF(_ url: URL) {
        Task {
            do {
                _ = try IncomingDocuments.enqueue(url)
                await importSharedDocuments()
            } catch { routeMessage = error.localizedDescription }
        }
    }

    @MainActor private func importSharedDocuments() async {
        guard !importingShared else { return }
        importingShared = true
        defer { importingShared = false }
        var first: PortalLocalPDFDocument?
        var importError: String?
        for var entry in IncomingDocuments.pending() {
            do {
                let existing = pdfLocalStorageRepository.documents().first { $0.sourceURL == entry.librarySourceURL }
                let document: PortalLocalPDFDocument
                if let existing { document = existing }
                else {
                    let data = try await IncomingDocuments.prepare(entry)
                    document = try pdfLocalStorageRepository.createDocument(data: data, fileName: IncomingDocuments.pdfName(entry.name), sourceURL: entry.librarySourceURL)
                }
                entry.imported = true
                try IncomingDocuments.save(entry)
                if first == nil { first = document }
            } catch { if importError == nil { importError = error.localizedDescription } }
        }
        refreshLocalPDFDocumentCount()
        if first == nil, let importError { routeMessage = importError }
        if let first {
            isPDFDocumentsPresented = false
            isAttachmentClosing = false
            isAttachmentFullscreen = true
            attachmentPreviewItem = PortalAttachmentPreviewItem(localDocument: first)
        }
    }

    /** 로컬 PDF 수를 다시 계산해 WebView 탭바 표시 조건에 전달합니다. */
    private func refreshLocalPDFDocumentCount() {
        localPDFDocumentCount = pdfLocalStorageRepository.documents().count
            + pdfLocalStorageRepository.folders().count
    }

    /**
     Portal 외부 URL을 외부 브라우저 흐름으로 엽니다.
     - Version: 1.0.0
     - Date: 2026.07.29
     - Parameters:
        - url: 외부로 열 URL 입니다.
     */
    private func openExternalURL(_ url: URL) {
        /// Portal Login URL은 OAuth 세션으로 열고, 그 외 URL은 시스템 브라우저로 전달합니다.
        if url == PortalConfig.portalLoginURL {
            openGoogleLogin()
        } else {
            UIApplication.shared.open(url)
        }
    }

    /**
     Alert 표시 여부를 Route 메시지 상태와 연결합니다.
     - Version: 1.0.0
     - Date: 2026.07.29
     - Returns: `Binding<Bool>`
     */
    private var routeMessageBinding: Binding<Bool> {
        Binding(
            get: { routeMessage != nil },
            set: { isPresented in
                if !isPresented {
                    routeMessage = nil
                    viewModel.onRouteMessageConsumed()
                }
            }
        )
    }
}

#Preview {
    PortalRouteView()
        .environmentObject(PortalAppThemeController())
}
