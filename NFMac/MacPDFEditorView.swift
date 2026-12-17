import AppKit
import Combine
import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MacPDFWorkspace: View {
    @StateObject private var state: MacPDFEditorState
    var isContainerResizing = false
    var isFullscreen = false
    var onToggleFullscreen: (() -> Void)?
    var onExitPaneExpansion: (() -> Void)?
    var isPaneExpanded = false
    var onTogglePaneExpanded: (() -> Void)?
    var initialFreeNote: String?
    var registerDetailExit: ((@escaping () async -> Bool) -> Void)?
    init(document: PDFDocument, identifier: String, fileName: String, sourceURL: URL? = nil, initialFreeNote: String? = nil, cookieHeader: String? = nil, sourceData: Data? = nil, isContainerResizing: Bool = false, exportOnSave: Bool = false, isFullscreen: Bool = false, onToggleFullscreen: (() -> Void)? = nil, onExitPaneExpansion: (() -> Void)? = nil, isPaneExpanded: Bool = false, onTogglePaneExpanded: (() -> Void)? = nil, editorDirectory: URL? = nil, detailWorkspace: DetailPDFWorkspace? = nil, registerDetailExit: ((@escaping () async -> Bool) -> Void)? = nil, onSave: ((Data) async throws -> Void)? = nil) {
        let directory = detailWorkspace?.directory.appendingPathComponent("editor", isDirectory: true) ?? editorDirectory
        let editor = MacPDFEditorState(document: document, identifier: identifier, fileName: fileName, sourceURL: sourceURL, cookieHeader: cookieHeader, sourceData: sourceData, directory: directory, detailWorkspace: detailWorkspace)
        editor.onSave = onSave; editor.exportOnSave = exportOnSave; _state = StateObject(wrappedValue: editor); self.isContainerResizing = isContainerResizing
        self.isFullscreen = isFullscreen; self.onToggleFullscreen = onToggleFullscreen
        self.onExitPaneExpansion = onExitPaneExpansion
        self.isPaneExpanded = isPaneExpanded; self.onTogglePaneExpanded = onTogglePaneExpanded
        self.initialFreeNote = initialFreeNote
        self.registerDetailExit = registerDetailExit
    }
    var body: some View { MacPDFEditorView(state: state, isContainerResizing: isContainerResizing, isFullscreen: isFullscreen, onToggleFullscreen: onToggleFullscreen, onExitPaneExpansion: onExitPaneExpansion, isPaneExpanded: isPaneExpanded, onTogglePaneExpanded: onTogglePaneExpanded, initialFreeNote: initialFreeNote, registerDetailExit: registerDetailExit) }
}

struct MacPDFEditorView: View {
    @AppStorage("nf.markup.guides") private var markupGuides = true
    @AppStorage("nf.markup.moveStep") private var moveStep = 2
    @StateObject private var freeNotes = PDFNoteWorkspaceState(origin: URL(string: MacPortalConfig.origin)!)
    @AppStorage(MacPortalPreferences.appearanceKey) private var appearance = MacPortalAppearance.system
    @ObservedObject var state: MacPDFEditorState
    var isContainerResizing = false
    var isFullscreen = false
    var onToggleFullscreen: (() -> Void)?
    var onExitPaneExpansion: (() -> Void)?
    var isPaneExpanded = false
    var onTogglePaneExpanded: (() -> Void)?
    var initialFreeNote: String?
    var registerDetailExit: ((@escaping () async -> Bool) -> Void)?
    var liveSurface: MacPDFLiveSurface?
    @StateObject private var sharing = MacPDFExportController()
    @State private var photo: PhotosPickerItem?
    @State private var modal: Modal?
    @State private var showReset = false
    private enum OptionsPage: String {
        case palette = "도구창 설정", pressure = "필압과 선 끝", border = "텍스트 박스 테두리"
        case selected = "선택 개체", connector = "연결선 설정", colors = "색상 편집"
    }
    private enum PaintTarget { case stroke, fill, connector, border }
    @State private var paintTarget = PaintTarget.stroke
    @State private var optionsPage: OptionsPage?
    @GestureState private var paletteDrag = CGSize.zero
    private var detachedPaletteVisible: Bool { (state.alwaysShowPalette || state.paletteDetached) && !state.presentation && !freeNotes.documentTool }
    enum Modal: String, Identifiable { case crop, board, imageEditor, systemImageEditor; var id: String { rawValue } }
    var body: some View {
        VStack(spacing: 0) {
            if !state.presentation && liveSurface == nil { header; Divider() }
            if state.keepsPreviousDetailPDF && !state.presentation {
                Text(DetailPDFWorkspace.retainedEditsMessage)
                    .font(.caption)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                Divider()
            }
            if liveSurface == nil { MacPDFFindBar(find: state.find) }
            HStack(spacing: 0) {
                if state.showPages && !state.presentation && liveSurface == nil { MacPDFPagesView(state: state).frame(width: 190); Divider() }
                PDFNoteWorkspace(state: freeNotes, enabled: !state.presentation) {
                    GeometryReader { geometry in
                    ZStack(alignment: .bottom) {
                        MacPDFCanvas(state: state, isContainerResizing: isContainerResizing, onExitPaneExpansion: onExitPaneExpansion, freeNotes: freeNotes, liveSurface: liveSurface)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .overlay(alignment: .bottomTrailing) {
                                if let liveSurface {
                                    MacPDFLiveZoomLabel(percent: liveSurface.zoomPercent)
                                        .padding(.trailing, 12)
                                        .padding(.bottom, liveZoomBottomInset)
                                }
                            }
                        if !state.presentation {
                            MacPDFMovableToolbar(state: state, viewport: geometry.size, onExitMarkup: liveSurface.map { surface in
                                { surface.close() }
                            }) {
                                toolbarUtilities
                                toolButtons
                            }
                        } else {
                            Button("프레젠테이션 종료") { state.presentation = false }
                                .padding(8).background(Color(nsColor: .windowBackgroundColor), in: Capsule()).padding(10)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topTrailing) {
                        if detachedPaletteVisible { detachedPalette(in: geometry.size) }
                    }
                    .overlay(alignment: .topLeading) {
                        if state.menuVisible && !state.isTextEditing && !state.selection.isEmpty && !state.presentation {
                            MacPDFObjectMenu(state: state, canvasSize: geometry.size, documentMarkup: liveSurface != nil, onImageAction: handleImageAction)
                        }
                    }
                    .overlay(alignment: .top) {
                        if state.isTextEditing { MacPDFTextAssistant(state: state).padding(8) }
                    }
                    .overlay(alignment: state.pageControlPosition == "left" ? .leading : .trailing) {
                        if !state.presentation && state.pageControlPosition != "bottom" && liveSurface == nil { sidePageControls }
                    }
                    .overlayPreferenceValue(MacPDFToolbarBounds.self) { anchor in
                        if (freeNotes.showsDocumentOptions || state.optionsTool != nil) && !detachedPaletteVisible && !state.presentation, let anchor {
                            GeometryReader { overlay in
                                toolOptionsPanel(near: overlay[anchor], in: overlay.size)
                            }
                        }
                    }
                    }
                }
                .task(id: state.identifier) {
                    freeNotes.activate(state.document, source: state.sourceURL, localID: registerDetailExit == nil ? state.identifier : nil,
                                       note: initialFreeNote, popupLayoutDirectory: state.notePopupLayoutDirectory)
                }
            }
            if !state.presentation && liveSurface == nil { footer }
        }
        .onAppear {
            registerDetailExit? {
                guard await freeNotes.flush() else { return false }
                return state.persistBeforeReturningToDetail()
            }
        }
        .onDisappear { Task { _ = await freeNotes.flush() } }
        .sheet(item: $modal, onDismiss: { state.menuVisible = !state.selection.isEmpty; state.canvas?.window?.makeFirstResponder(state.canvas) }) { item in
            switch item {
            case .crop: MacPDFCropView(state: state).frame(width: 620, height: 620)
            case .board: MacPDFBoardView().frame(minWidth: 1000, minHeight: 700)
            case .imageEditor: MacPDFImageEditView(parent: state).frame(minWidth: 850, minHeight: 650)
            case .systemImageEditor: MacPDFSystemImageEditView(parent: state).frame(width: 580, height: 420)
            }
        }
        .alert("PDF 편집", isPresented: Binding(get: { state.error != nil }, set: { if !$0 { state.error = nil } })) {
            Button("확인", role: .cancel) { state.error = nil }
        } message: { Text(state.error ?? "") }
        .confirmationDialog("도구 위치·크기·팔레트 설정을 초기화할까요? PDF 편집 내용은 유지됩니다.", isPresented: $showReset) {
            Button("설정 초기화") { state.resetSettings() }
        }
        .onChange(of: photo) { _, item in
            Task {
                do { if let data = try await item?.loadTransferable(type: Data.self), let image = NSImage(data: data) { state.insertImage(image) } }
                catch { state.error = "사진을 불러오지 못했습니다: \(error.localizedDescription)" }
                photo = nil
            }
        }
        .onDisappear { state.close() }
        .onChange(of: state.selection) { _, _ in state.canvas?.refreshAnnotations() }
        .onChange(of: state.tool) { _, tool in
            if tool != .view { liveSurface?.editsSource = false }
        }
        .onChange(of: freeNotes.documentTool) { _, active in
            if active { liveSurface?.editsSource = false }
        }
        .onChange(of: state.optionsTool) { _, tool in
            if tool == nil && !detachedPaletteVisible && state.editingPaletteIndex != nil { state.editingPaletteIndex = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pdf.editor")
        .preferredColorScheme(appearance.colorScheme)
    }
    private var header: some View {
        HStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                Button { state.showPages.toggle() } label: { Image(systemName: "sidebar.left") }.help("페이지 목록")
                MacPDFActionButton(title: "", symbol: "arrow.uturn.backward", identifier: "pdf.undo", accessibilityTitle: "실행 취소") { state.undo() }
                    .frame(width: 22, height: 22).disabled(!state.canUndo).help("실행 취소 ⌘Z")
                MacPDFActionButton(title: "", symbol: "arrow.uturn.forward", identifier: "pdf.redo", accessibilityTitle: "다시 실행") { state.redo() }
                    .frame(width: 22, height: 22).disabled(!state.canRedo).help("다시 실행 ⇧⌘Z")
                Menu("페이지") {
                    Button("빈 페이지 추가", systemImage: "doc.badge.plus") { state.pageOperation("add") }
                    Button("현재 페이지 복제", systemImage: "doc.on.doc") { state.pageOperation("duplicate") }
                    Divider()
                    Button(state.favorites.contains(state.currentPage) ? "즐겨찾기 해제" : "즐겨찾기 추가", systemImage: "star") { state.toggleFavorite() }
                    Button(role: .destructive) { state.pageOperation("delete") } label: { Label("현재 페이지 삭제", systemImage: "trash") }
                        .disabled(state.pageCount <= 1)
                }
                Menu("보기") {
                    Toggle("가로 보기", isOn: $state.horizontal)
                    Toggle("페이지 단위 보기", isOn: $state.paged)
                    Toggle("두 페이지 보기", isOn: $state.twoPages)
                    Divider()
                    Button("화면에 맞춤", systemImage: "viewfinder") { state.canvas?.autoScales = true }
                    Button(isFullscreen ? "전체화면 종료" : "전체화면 보기", systemImage: "arrow.up.left.and.arrow.down.right") { toggleFullscreen() }
                    Button("프레젠테이션", systemImage: "rectangle.on.rectangle") { state.presentation = true }
                    Divider()
                    Picker("페이지 이동 버튼 위치", selection: $state.pageControlPosition) { Text("아래").tag("bottom"); Text("왼쪽").tag("left"); Text("오른쪽").tag("right") }
                    .pickerStyle(.menu)
                }
                Button("저장") {
                    Task { if await freeNotes.flush() { await state.save() } }
                }
                .disabled(state.isSaving)
                .help(state.sourceURL == nil ? "이 Mac의 문서와 편집 정보를 저장합니다. 서버 첨부 파일은 변경하지 않습니다." : "편집 내용을 포함한 PDF로 기존 서버 첨부 파일을 교체하고 저장 결과를 확인합니다.")
                MacPDFActionButton(title: "PDF 다운로드", identifier: "pdf.download") {
                    Task { if await freeNotes.flush() { sharing.download(state) } }
                }.frame(width: 90, height: 22)
                Button {
                    Task { if await freeNotes.flush() { sharing.share(state) } }
                } label: { Image(systemName: "square.and.arrow.up") }.help("편집 PDF 외부 공유")
                Menu("더보기") {
                    Button(isFullscreen ? "전체화면 종료" : "전체화면 보기", systemImage: "arrow.up.left.and.arrow.down.right") { toggleFullscreen() }
                    Button("문서 연결 보드", systemImage: "point.3.connected.trianglepath.dotted") { modal = .board }
                    Section("Google Drive") {
                        Button("저장", systemImage: "icloud.and.arrow.up") { Task { await state.syncToGoogleDrive() } }
                        Button("연결 해제", systemImage: "link.badge.minus") { state.unlinkGoogleDrive() }
                    }
                    Menu("편집 도구", systemImage: "slider.horizontal.3") {
                        Toggle("도구창 세로 배치", isOn: $state.verticalToolbar)
                        Button("편집 도구 설정 초기화", systemImage: "arrow.counterclockwise") { showReset = true }
                    }
                }
            }.buttonStyle(.borderless).padding(10)
        }
        .frame(maxWidth: .infinity)
        HStack(spacing: 12) {
            if state.tool == .neon {
                MacPDFNeonTypePicker(selection: Binding(get: { state.neonType }, set: { state.selectNeonType($0) }))
                    .frame(width: 150, height: 22)
                    .help("네온 타입 선택: 라인은 자유롭게, 박스와 화살표는 시작점에서 끝점까지 드래그합니다.")
                MacPDFActionButton(title: "네온 전체 삭제", identifier: "pdf.clearNeon", accessibilityTitle: "네온 전체 삭제") { if state.tool == .neon { state.clearNeon() } }
                    .frame(width: 100, height: 22)
                    .help("이 PDF 뷰어의 임시 네온을 모두 지웁니다. 일반 펜·텍스트·도형·연결선은 유지합니다.")
            }
            MacPDFFindButton(find: state.find)
            if let onTogglePaneExpanded, !isFullscreen {
                // Keep these actions pinned right, even in a narrow pane.
                MacPDFActionButton(title: "", symbol: isPaneExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", identifier: "pdf.expandPane", accessibilityTitle: isPaneExpanded ? "분할 영역 전체보기 종료" : "분할 영역 전체보기", action: onTogglePaneExpanded)
                    .frame(width: 22, height: 22)
                    .help(isPaneExpanded ? "분할 영역 전체보기 종료" : "분할 영역 전체보기")
            }
        }
        .padding(.horizontal, 10)
        }
        .onChange(of: state.horizontal) { _, _ in state.configureView() }
        .onChange(of: state.paged) { _, _ in state.configureView() }
        .onChange(of: state.twoPages) { _, _ in state.configureView() }
    }
    private func toggleFullscreen() {
        if let onToggleFullscreen { onToggleFullscreen() }
        else { state.canvas?.window?.toggleFullScreen(nil) }
    }
    private var liveZoomBottomInset: CGFloat {
        if state.verticalToolbar { return 12 }
        return MacPDFToolbarLayout.bottomInset + MacPDFToolbarLayout.horizontalHeight * CGFloat(state.toolbarScale) + 8
    }

    // Keep the settings in the PDF canvas so AppKit does not have to negotiate
    // the size of a separate popover window while SwiftUI lays out the toolbar.
    private func toolOptionsPanel(near toolbar: CGRect, in viewport: CGSize) -> some View {
        let placement = MacPDFToolbarLayout.optionsPanel(near: toolbar, in: viewport, vertical: state.verticalToolbar,
                                                        preferredHeight: state.tool == .sticker ? 630 : 562)
        let rect = placement.frame
        return options(maxHeight: max(1, rect.height - 14), onClose: closeToolOptions)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, rect.width < 370 ? 13 : 16)
            .padding(.bottom, 14)
            .background(MacPDFPanelSurface(radius: 16, toolPalette: true)
                .shadow(color: .black.opacity(0.2), radius: 17, y: 12)
                .shadow(color: .black.opacity(0.13), radius: 4, y: 3))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pdf.toolOptions.panel")
            .onExitCommand(perform: closeToolOptions)
            .frame(width: rect.width, height: rect.height, alignment: placement.alignment)
            .offset(x: rect.minX, y: rect.minY)
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    private func closeToolOptions() {
        optionsPage = nil
        state.optionsTool = nil
        freeNotes.showsDocumentOptions = false
    }
    @ViewBuilder private var toolbarUtilities: some View {
                MacPDFActionButton(title: "", symbol: "slider.horizontal.3", identifier: "pdf.toolOptions.toggle", accessibilityTitle: "도구 상세 설정") {
                    if freeNotes.webLinkTool { return }
                    if freeNotes.documentTool { freeNotes.showsDocumentOptions.toggle() }
                    else { state.optionsTool = state.optionsTool == state.tool ? nil : state.tool }
                }.frame(width: 32, height: 30)
                Menu {
                    ForEach(MacPDFTool.allCases) { tool in
                        Button { selectTool(tool) } label: {
                            Label(tool.title, systemImage: toolSelected(tool) ? "checkmark" : tool.symbol)
                        }
                    }
                    Button(action: selectDocumentTool) {
                        Label("문서 도구", systemImage: freeNotes.documentTool && !freeNotes.webLinkTool ? "checkmark" : "doc.text")
                    }
                    Button(action: selectWebLinkTool) {
                        Label("웹 URL 추가", systemImage: freeNotes.webLinkTool ? "checkmark" : "link")
                    }
                    Button("현재 화면 공유", systemImage: "square.and.arrow.up", action: freeNotes.shareVisibleScreen)
                } label: { Image(systemName: "list.bullet") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 32, height: 30)
                .help("도구 지원")
                .accessibilityLabel("도구 지원")
                Button { state.paletteLocked.toggle() } label: { Image(systemName: state.paletteLocked ? "lock.fill" : "lock.open").frame(width: 32, height: 30) }.buttonStyle(.plain).help("도구창 위치 잠금")
                MacPDFActionButton(title: "", symbol: "rectangle.portrait.rotate", identifier: "pdf.toolbar.rotate", accessibilityTitle: "도구 회전") {
                    state.verticalToolbar.toggle()
                    state.rememberSettings()
                }.frame(width: 32, height: 30)
                if let liveSurface {
                    MacPDFLiveBodyEditButton(surface: liveSurface, state: state, freeNotes: freeNotes)
                    MacPDFToolPaletteButton(toolID: "ruler", title: "자 및 정렬 가이드", symbol: "ruler",
                                            isSelected: markupGuides, tooltip: "자 및 자동 정렬 켜기·끄기", onOffValue: true) {
                        markupGuides.toggle()
                        state.canvas?.refreshAnnotations(pageOnly: true)
                    }
                    MacPDFLiveTools(surface: liveSurface, state: state)
                }
    }
    @ViewBuilder private var toolButtons: some View {
        ForEach(MacPDFTool.allCases) { tool in
            MacPDFToolPaletteButton(toolID: tool.rawValue, title: tool.title, symbol: tool.symbol,
                                    isSelected: toolSelected(tool),
                                    tooltip: tool == .connector ? "연결점 표시 켜기·끄기 (다른 도구와 함께 사용)" : nil,
                                    onOffValue: tool == .connector) {
                selectTool(tool)
            }
        }
        MacPDFToolPaletteButton(toolID: "document", title: "문서 도구", symbol: "doc.text",
                                isSelected: freeNotes.documentTool && !freeNotes.webLinkTool, action: selectDocumentTool)
        MacPDFToolPaletteButton(toolID: "webLink", title: "웹 URL 추가", symbol: "link",
                                isSelected: freeNotes.webLinkTool, action: selectWebLinkTool)
        MacPDFToolPaletteButton(toolID: "shareScreen", title: "현재 화면 공유", symbol: "square.and.arrow.up",
                                isSelected: false, action: freeNotes.shareVisibleScreen)
    }
    private func toolSelected(_ tool: MacPDFTool) -> Bool {
        tool == .connector ? state.connectorEnabled : state.tool == tool && !freeNotes.documentTool
    }
    private func selectTool(_ tool: MacPDFTool) {
        liveSurface?.editsSource = false
        freeNotes.documentTool = false
        optionsPage = nil
        state.selectTool(tool)
        if tool == .connector && state.connectorEnabled {
            optionsPage = .connector
            state.optionsTool = state.tool
        }
    }
    private func selectDocumentTool() {
        optionsPage = nil
        if freeNotes.documentTool && !freeNotes.webLinkTool {
            freeNotes.showsDocumentOptions.toggle()
            return
        }
        freeNotes.documentTool = false
        state.selectTool(.view)
        state.optionsTool = nil
        state.menuVisible = false
        freeNotes.documentTool = true
        freeNotes.showsDocumentOptions = true
    }
    private func selectWebLinkTool() {
        state.selectTool(.view)
        state.optionsTool = nil
        state.menuVisible = false
        liveSurface?.editsSource = false
        freeNotes.selectWebLinkTool()
    }
    private func options(maxHeight: CGFloat = 360, onClose: (() -> Void)? = nil) -> some View {
        let title = freeNotes.documentTool ? "문서 설정" : "\(state.tool.title) 설정"
        let footer = optionsPage == nil && maxHeight >= 190
        return VStack(spacing: 0) {
            MacPDFToolOptionsHeader(title: optionsPage?.rawValue ?? title,
                symbol: freeNotes.documentTool ? "doc.text" : state.tool.symbol,
                onBack: optionsPage == nil ? nil : { returnFromOptions() },
                onSelection: !freeNotes.documentTool && optionsPage == nil && ![.view, .neon, .eraser].contains(state.tool)
                    ? { optionsPage = .selected } : nil, onClose: onClose)
            MacPDFCompactOptions(maxHeight: max(1, maxHeight - 54 - (footer ? 55 : 0))) {
                VStack(alignment: .leading, spacing: 10) {
                    switch optionsPage {
                    case .palette: paletteSettings
                    case .pressure: pressureSettings
                    case .border: textBorderSettings
                    case .selected:
                        if state.selection.isEmpty {
                            Text("문서에서 개체를 선택하세요.").foregroundStyle(PDFToolColors.soft)
                        }
                        selectedOptions.disabled(state.selection.isEmpty)
                    case .colors: colorOptions
                    case .connector: connectorOptions
                    case nil:
                        mainOptions
                        if !footer { toolbarSettingsLink }
                    }
                }
                .buttonStyle(.borderless)
                .toggleStyle(.switch)
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(optionsPage?.rawValue ?? title)
            if footer { toolbarSettingsLink }
        }
        .font(.system(size: 14, weight: .medium))
        .foregroundStyle(PDFToolColors.ink)
        .tint(PDFToolColors.accent)
        .onChange(of: state.selected?.kind) { _, kind in
            if kind == .connector { optionsPage = .connector }
            else if optionsPage == .selected || optionsPage == .connector { optionsPage = nil }
        }
        .onDisappear { optionsPage = nil; state.rememberSettings() }
    }

    private var toolbarSettingsLink: some View {
        VStack(spacing: 7) {
            PDFToolColors.edge.frame(height: 1)
            navigationRow(.palette, symbol: "slider.horizontal.3", detail: "\(Int(state.toolbarScale * 100))%")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(PDFToolColors.soft)
        }.padding(.top, 11)
    }

    private func navigationRow(_ page: OptionsPage, symbol: String, detail: String = "") -> some View {
        Button { optionsPage = page } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(PDFToolColors.soft)
                Text(page.rawValue)
                Spacer(minLength: 2)
                Text(detail).foregroundStyle(PDFToolColors.soft).font(.caption).lineLimit(1)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(PDFToolColors.soft)
            }
            .frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var mainOptions: some View {
        if freeNotes.documentTool {
            PDFDocumentToolOptions(style: Binding(get: { freeNotes.configuredMarkerStyle }, set: { freeNotes.configuredMarkerStyle = $0 }),
                                   recent: freeNotes.recentDocumentIcons, onChooseIcon: freeNotes.chooseDocumentIcon)
        } else {
            toolOptions
            if state.tool == .text || state.selected?.kind == .text { textOptions }
            if state.connectorEnabled || state.selected?.kind == .connector {
                navigationRow(.connector, symbol: "point.topleft.down.to.point.bottomright.curvepath")
            }
        }
        if liveSurface != nil {
            PDFToolColors.edge.frame(height: 1)
            MacPDFStepRow(title: "이동 간격", value: $moveStep, limits: 1...20, unit: "px")
                .accessibilityIdentifier("markup.moveStep")
        }
    }

    private var paletteSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            panelSlider("도구창 크기", value: $state.toolbarScale, in: 0.7...1.5, display: "\(Int(state.toolbarScale * 100))%")
            Toggle("세로 배치", isOn: $state.verticalToolbar)
            Toggle("위치 잠금", isOn: $state.paletteLocked)
            Toggle("필기 팔레트 항상 열기", isOn: $state.alwaysShowPalette)
            Toggle("상세 팔레트 분리", isOn: $state.paletteDetached)
            DisclosureGroup("팔레트 크기") {
                panelSlider("너비", value: Binding(get: { Double(state.paletteSize.width) }, set: { state.paletteSize.width = $0 }),
                            in: 280...600, display: "\(Int(state.paletteSize.width)) pt")
                panelSlider("높이", value: Binding(get: { Double(state.paletteSize.height) }, set: { state.paletteSize.height = $0 }),
                            in: 220...650, display: "\(Int(state.paletteSize.height)) pt")
            }
            Button("현재 색상·두께·필압 설정 저장") { state.rememberSettings() }
        }
    }

    private var pressureSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolPreview
            Toggle("필압 사용 (지원 입력 장치)", isOn: styleBinding(\.pressure, field: "pressure"))
            panelSlider("필압 강도", value: styleBinding(\.pressureStrength, field: "pressureStrength"), in: 0...2,
                        display: String(format: "%.1f", state.style.pressureStrength))
                .disabled(!state.style.pressure)
            Toggle("선 끝 둥글게", isOn: styleBinding(\.roundCap, field: "roundCap"))
        }
    }

    private var textBorderSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            MacPDFTextPreview(style: state.style).frame(maxWidth: .infinity, minHeight: 72).pdfPreviewSurface()
            colorWell("테두리 색상", .border)
            MacPDFTextBoxControls(state: state)
        }
    }

    @ViewBuilder
    private var toolOptions: some View {
        switch state.tool {
        case .view, .select, .lasso:
            Image(systemName: state.tool.symbol).font(.system(size: 28))
                .foregroundStyle(PDFToolColors.accent)
                .frame(maxWidth: .infinity, minHeight: 82).pdfPreviewSurface()
        case .image:
            if let object = state.selected, object.kind == .image {
                if let data = object.imageData, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 116)
                        .padding(8).pdfPreviewSurface()
                }
                HStack {
                    Button("교체", systemImage: "photo.on.rectangle") { chooseImage(replacing: true) }
                    Spacer()
                    Button("자르기", systemImage: "crop") { modal = .crop }
                    Spacer()
                    Button("이미지 편집", systemImage: "pencil") { modal = .imageEditor }
                }.frame(minHeight: 32)
                PDFToolColors.edge.frame(height: 1)
            }
            Button(action: chooseImage) {
                imageAction("이미지 파일 가져오기", symbol: "folder")
            }.buttonStyle(.plain)
            PhotosPicker(selection: $photo, matching: .images) {
                imageAction("사진 보관함에서 추가", symbol: "photo.on.rectangle")
            }.buttonStyle(.plain)
            PDFToolColors.edge.frame(height: 1)
            DisclosureGroup("최근 사진") {
                MacPDFPhotoGallery { image in state.insertImage(image) }.padding(.top, 8)
            }.disclosureGroupStyle(MacPDFDisclosureStyle())
        case .eraser:
            toolPreview
            panelSlider("지우개 크기", value: $state.eraserSize, in: 6...100, display: "\(Int(state.eraserSize)) pt")
        default:
            toolPreview
            if state.tool == .neon {
                HStack(spacing: 2) {
                    ForEach(MacPDFNeonType.allCases, id: \.self) { type in
                        let active = state.neonType == type
                        Button { state.selectNeonType(type, keepsOptionsOpen: true) } label: {
                            Text(type.title).font(.system(size: 13, weight: .medium))
                                .foregroundStyle(active ? PDFToolColors.accent : PDFToolColors.soft)
                                .frame(maxWidth: .infinity, minHeight: 32)
                                .background(active ? PDFToolColors.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                    }
                }.padding(3).background(PDFToolColors.preview, in: RoundedRectangle(cornerRadius: 9))
            }
            if state.tool == .shape { shapeChoices; PDFToolColors.edge.frame(height: 1) }
            if state.tool == .sticker {
                let printStyle = styleBinding(\.stickerPattern, field: "stickerPattern")
                PDFStickerPatternPicker(selection: Binding(get: { printStyle.wrappedValue ?? .flower },
                                                          set: { printStyle.wrappedValue = $0 }),
                                        color: Color(nsColor: state.style.stroke.color))
                colorWell("스티커 색상", .stroke)
                Text("가린 곳을 누르면 내용이 보이고, 다시 누르면 가려집니다.")
                    .font(.caption).foregroundStyle(PDFToolColors.soft)
            } else if state.tool != .text { colorControls }
            if state.tool == .neon || state.tool == .sticker { quickInkColors }
            else if [.pen, .highlighter].contains(state.tool) { inkPalette }
            if state.tool != .text {
                panelSlider("두께", value: styleBinding(\.width, field: "width"), in: state.tool == .sticker ? 12...80 : 0...48, display: String(format: "%.1f pt", state.style.width))
            }
            if state.tool == .sticker {
                let radius = styleBinding(\.stickerRoundness, field: "stickerRoundness")
                let value = Binding(get: { radius.wrappedValue ?? PDFStickerTape.defaultRoundness },
                                    set: { radius.wrappedValue = $0.rounded() })
                panelSlider("모서리 둥글기", value: value, in: 0...100, display: "\(Int(value.wrappedValue))%")
            }
            if [.pen, .highlighter, .neon].contains(state.tool) {
                PDFToolColors.edge.frame(height: 1)
                navigationRow(.pressure, symbol: "pencil.tip", detail: (state.style.pressure ? "켜짐" : "꺼짐") + " · " + (state.style.roundCap ? "둥글게" : "직각"))
            }
            if state.tool == .neon {
                Button { state.clearNeon() } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "trash").frame(width: 18)
                        Text("네온 전체 삭제")
                        Spacer()
                    }.frame(minHeight: 38).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var colorControls: some View {
        HStack(spacing: 8) {
            colorWell(state.tool == .text || state.selected?.kind == .text ? "문자" : "선", .stroke)
            colorWell("배경", .fill)
        }
    }

    private func returnFromOptions() {
        guard optionsPage == .colors else { optionsPage = nil; return }
        switch paintTarget {
        case .connector: optionsPage = .connector
        case .border: optionsPage = .border
        default: optionsPage = nil
        }
    }

    private func paintBinding(_ target: PaintTarget) -> Binding<Color> {
        switch target {
        case .stroke: return colorBinding(\.stroke, field: "stroke")
        case .fill: return colorBinding(\.fill, field: "fill")
        case .connector:
            return Binding(get: { Color(nsColor: state.connectionStyle.stroke.color) }, set: {
                connectionStyleBinding(\.stroke, field: "stroke").wrappedValue = MacPDFRGBA(NSColor($0))
            })
        case .border:
            return Binding(
                get: { Color(nsColor: state.style.textBorder?.color ?? .clear) },
                set: {
                    var style = state.style
                    style.textBorder = MacPDFRGBA(NSColor($0))
                    if style.width == 0 { style.width = 0.5 }
                    state.setStyle(style, field: "textBorder")
                }
            )
        }
    }

    private func imageAction(_ title: String, symbol: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).foregroundStyle(PDFToolColors.soft).frame(width: 18)
            Text(title)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(PDFToolColors.soft)
        }.frame(minHeight: 38).contentShape(Rectangle())
    }

    private func colorWell(_ label: String, _ target: PaintTarget) -> some View {
        PDFToolColorLabel(title: label, color: paintBinding(target).wrappedValue)
            .accessibilityHidden(true)
            .overlay {
                MacPDFActionButton(title: "", identifier: "pdf.color.\(target)", accessibilityTitle: label + " 색상 편집") {
                    paintTarget = target
                    optionsPage = .colors
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
    }

    @ViewBuilder private var colorOptions: some View {
        let binding = paintBinding(paintTarget)
        let label = switch paintTarget {
        case .stroke: state.tool == .text ? "문자" : "선"
        case .fill: "배경"
        case .connector: "연결선"
        case .border: "테두리"
        }
        if paintTarget == .connector { connectorPreview } else { toolPreview }
        MacPDFColorEditor(label: label, color: binding, opaque: state.tool == .sticker)
        if paintTarget == .stroke && [.pen, .highlighter, .neon].contains(state.tool) {
            panelSlider("두께", value: styleBinding(\.width, field: "width"), in: 0...48,
                        display: String(format: "%.1f pt", state.style.width))
            Button("팔레트에 추가", systemImage: "plus") {
                if !state.palette.contains(state.style.stroke) { state.palette.append(state.style.stroke); state.rememberSettings() }
            }
        }
        Button(action: returnFromOptions) {
            Label("완료", systemImage: "checkmark").frame(maxWidth: .infinity, minHeight: 38)
                .foregroundStyle(PDFToolColors.accent).background(PDFToolColors.selected, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
    }

    private var shapeChoices: some View {
        VStack(spacing: 4) {
            HStack {
                Text("도형 종류")
                Spacer()
                Text(state.shape.title).font(.system(size: 13)).foregroundStyle(PDFToolColors.accent)
            }.frame(minHeight: 38)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 24), spacing: 5), count: 5), spacing: 5) {
                ForEach(MacPDFShape.allCases) { shape in
                    let selected = shape == state.shape
                    let tint = selected ? PDFToolColors.accent : PDFToolColors.soft
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(selected ? PDFToolColors.selected : PDFToolColors.field)
                        if selected { RoundedRectangle(cornerRadius: 7).strokeBorder(tint, lineWidth: 1) }
                        Path(MacPDFObjectRenderer.shapePath(shape, bounds: CGRect(x: 1, y: 2, width: 18, height: 16)))
                            .stroke(tint, style: StrokeStyle(lineWidth: 1.45, lineJoin: .round)).frame(width: 20, height: 20)
                            .scaleEffect(x: 1, y: -1)
                        MacPDFActionButton(title: "", identifier: "pdf.add.shape.\(shape.rawValue)", accessibilityTitle: shape.title) {
                            state.shape = shape
                            state.addVisibleObject(.shape, shape: shape)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }.frame(height: 37).help(shape.title)
                }
            }
        }
    }

    private var quickInkColors: some View {
        HStack(spacing: 4) {
            ForEach(state.tool == .sticker ? PDFStickerTape.palette : Array(MacPDFColorEditor.palette.dropFirst()), id: \.self) { rgb in
                let shade = Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
                Button { paintBinding(.stroke).wrappedValue = shade } label: {
                    Circle().fill(shade).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(.gray.opacity(0.35)))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .overlay {
                            if PDFDocumentMarkerStyle.rgb(paintBinding(.stroke).wrappedValue) == rgb {
                                Circle().strokeBorder(shade, lineWidth: 2).frame(width: 30, height: 30)
                            }
                        }
                }.buttonStyle(.plain).accessibilityLabel(String(format: "색상 #%06X", rgb))
            }
            Button { paintTarget = .stroke; optionsPage = .colors } label: {
                Image(systemName: "plus").frame(maxWidth: .infinity, minHeight: 32)
            }.buttonStyle(.plain).accessibilityLabel("색상 추가")
        }
    }

    private var inkPalette: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Array(state.palette.enumerated()), id: \.offset) { index, color in
                            Button { state.selectPalette(color) } label: {
                                Circle().fill(Color(nsColor: color.color)).frame(width: 22, height: 22)
                                    .overlay(Circle().strokeBorder(state.style.stroke == color ? PDFToolColors.accent : Color(nsColor: .separatorColor), lineWidth: state.style.stroke == color ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("pdf.palette.color.\(index)")
                            .accessibilityLabel("팔레트 색상 \(index + 1)")
                            .help("선택한 색상을 다시 누르면 색상·두께 편집")
                        }
                    }
                    .padding(1)
                }
                Button { state.palette.append(state.style.stroke); state.rememberSettings() } label: { Image(systemName: "plus") }
                    .help("현재 색상을 팔레트에 추가")
            }
            if state.editingPaletteIndex != nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("색상·두께 편집", systemImage: "paintpalette").font(.headline)
                        Spacer()
                        Button { state.editingPaletteIndex = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("색상 편집 닫기")
                    }
                    ColorPicker("색상", selection: colorBinding(\.stroke, field: "stroke"), supportsOpacity: true)
                    panelSlider("두께", value: styleBinding(\.width, field: "width"),
                                in: state.tool == .highlighter ? 18...48 : 0.3...8,
                                display: String(format: "%.1f pt", state.style.width))
                    DisclosureGroup(state.tool == .highlighter ? "선 끝" : "필압") {
                        if state.tool == .highlighter {
                            Toggle("끝모양 둥글게", isOn: styleBinding(\.roundCap, field: "roundCap"))
                        } else {
                            Toggle("필압", isOn: styleBinding(\.pressure, field: "pressure"))
                            panelSlider("필압 강도", value: styleBinding(\.pressureStrength, field: "pressureStrength"),
                                        in: 0...2, display: String(format: "%.1f", state.style.pressureStrength))
                                .disabled(!state.style.pressure)
                        }
                    }
                }
                .padding(8).background(PDFToolColors.preview, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var toolPreview: some View {
        ZStack {
            Color.clear
            switch state.tool {
            case .eraser:
                Path { path in
                    path.move(to: CGPoint(x: 57, y: 49))
                    path.addQuadCurve(to: CGPoint(x: 146, y: 40), control: CGPoint(x: 103, y: 11))
                    path.addQuadCurve(to: CGPoint(x: 243, y: 30), control: CGPoint(x: 189, y: 69))
                }.stroke(Color(red: 0.34, green: 0.62, blue: 1), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .frame(width: 300, height: 80)
                Circle().fill(PDFToolColors.preview)
                    .overlay(Circle().strokeBorder(PDFToolColors.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                    .frame(width: min(66, state.eraserSize), height: min(66, state.eraserSize))
            case .shape:
                let width: CGFloat = [.rectangle, .roundedRectangle, .speechBubble, .rightArrow].contains(state.shape) ? 94 : 44
                let shape = Path(MacPDFObjectRenderer.shapePath(state.shape, bounds: CGRect(x: 0, y: 0, width: width, height: 44)))
                shape.fill(Color(nsColor: state.style.fill.color))
                    .overlay(shape.stroke(Color(nsColor: state.style.stroke.color), lineWidth: min(8, state.style.width)))
                    .frame(width: width, height: 44).scaleEffect(x: 1, y: -1)
            case .text:
                MacPDFTextPreview(style: state.style)
            case .sticker:
                PDFStickerSample(color: Color(nsColor: state.style.stroke.color), width: state.style.width,
                                 roundness: state.style.stickerRoundness ?? PDFStickerTape.defaultRoundness,
                                 pattern: state.style.stickerPattern ?? .flower)
            case .neon:
                neonPreview
            default:
                Canvas { context, size in
                    let w = size.width, y = size.height / 2
                    var path = Path()
                    path.move(to: CGPoint(x: 28, y: y + 10))
                    path.addCurve(to: CGPoint(x: w - 28, y: y - 8), control1: CGPoint(x: w * 0.44, y: -30), control2: CGPoint(x: w * 0.54, y: 100))
                    context.stroke(path, with: .color(Color(nsColor: state.style.stroke.color)),
                                   style: StrokeStyle(lineWidth: min(36, state.style.width), lineCap: state.style.roundCap ? .round : .butt))
                }
            }
        }
        .frame(height: 82)
        .pdfPreviewSurface()
        .accessibilityHidden(true)
    }

    private var neonPreview: some View {
        PDFNeonSample(kind: state.neonType.rawValue, color: Color(nsColor: state.style.stroke.color),
                      width: state.style.width, rounded: state.style.roundCap)
    }

    private func panelSlider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, display: String) -> some View {
        MacPDFOptionSlider(title: title, value: value, range: range, display: display)
    }

    private var textOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("글꼴").fixedSize()
                Spacer(minLength: 0)
                Text(state.style.fontName).lineLimit(1).foregroundStyle(PDFToolColors.soft)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(PDFToolColors.soft)
            }
            .frame(minHeight: 38)
            .accessibilityHidden(true)
            .overlay {
                MacPDFFontPicker(selection: styleBinding(\.fontName, field: "fontName"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            MacPDFStepRow(title: "글자 크기", value: Binding(get: { Int(state.style.fontSize) }, set: { styleBinding(\.fontSize, field: "fontSize").wrappedValue = Double($0) }), limits: 6...144, unit: "pt")
            HStack(spacing: 3) {
                textStyleButton("굵게", "bold", \.bold, "bold")
                textStyleButton("기울임", "italic", \.italic, "italic")
                textStyleButton("밑줄", "underline", \.underline, "underline")
                textStyleButton("취소선", "strikethrough", \.strike, "strike")
                PDFToolColors.edge.frame(width: 1, height: 17)
                ForEach([0, 2, 1], id: \.self) { index in
                    let symbol = ["text.alignleft", "text.alignright", "text.aligncenter"][index]
                    MacPDFActionButton(title: "", symbol: symbol, identifier: "pdf.options.\(symbol)", accessibilityTitle: ["왼쪽", "오른쪽", "가운데"][index]) {
                        styleBinding(\.alignment, field: "alignment").wrappedValue = index
                    }
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(state.style.alignment == index ? PDFToolColors.field : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                }
            }.padding(3).background(PDFToolColors.preview, in: RoundedRectangle(cornerRadius: 9))
            colorControls
            navigationRow(.border, symbol: "rectangle.dashed")
            MacPDFActionButton(title: "+  텍스트 박스 추가", identifier: "pdf.add.text") { state.addVisibleObject(.text) }
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(PDFToolColors.selected, in: RoundedRectangle(cornerRadius: 8))
            if state.selected?.kind == .text {
                TextField("연결 URL", text: Binding(get: { state.selected?.link ?? "" }, set: { value in state.updateSelected { $0.link = value.isEmpty ? nil : value } }))
                    .textFieldStyle(.plain)
                    .padding(8).background(PDFToolColors.field, in: RoundedRectangle(cornerRadius: 8))
                Button("문구 편집") { if let object = state.selected { state.canvas?.beginTextEditing(object) } }
            }
        }
    }
    private func textStyleButton(_ label: String, _ symbol: String, _ key: WritableKeyPath<MacPDFStyle, Bool>, _ field: String) -> some View {
        let value = styleBinding(key, field: field)
        return MacPDFActionButton(title: "", symbol: symbol, identifier: "pdf.options.\(field)", accessibilityTitle: label) {
            value.wrappedValue.toggle()
        }
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(value.wrappedValue ? PDFToolColors.field : Color.clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private var connectorPreview: some View {
        Canvas { context, size in
            context.withCGContext { graphics in
                let style = state.connectionStyle
                graphics.setStrokeColor(style.stroke.color.cgColor)
                graphics.setFillColor(style.stroke.color.cgColor)
                graphics.setLineWidth(style.width)
                MacPDFObjectRenderer.drawConnection(
                    from: CGPoint(x: 24, y: size.height * 0.25),
                    to: CGPoint(x: size.width - 24, y: size.height * 0.75),
                    style: style, context: graphics
                )
            }
        }
        .frame(height: 82)
        .pdfPreviewSurface()
        .accessibilityHidden(true)
    }

    private var connectorOptions: some View {
        VStack(alignment: .leading, spacing: 8) {
            connectorPreview
            Picker("연결선", selection: connectionStyleBinding(\.connectorRoute, field: "connectorRoute")) {
                Text("직선").tag("straight"); Text("꺾인선").tag("elbow"); Text("곡선").tag("curve")
            }
            .pickerStyle(.segmented)
            colorWell("선", .connector)
            HStack {
                Toggle("화살표", isOn: connectionStyleBinding(\.arrow, field: "arrow"))
                Toggle("점선", isOn: connectionStyleBinding(\.dashed, field: "dashed"))
                Spacer()
            }
            panelSlider("두께", value: connectionStyleBinding(\.width, field: "width"), in: 0.5...12,
                        display: String(format: "%.1f pt", state.connectionStyle.width))
            Text("연결점을 켠 뒤 아이템을 선택하세요. 상하좌우 화살표를 다른 아이템으로 드래그하고, 대상이 강조되면 놓아 연결합니다. 다른 도구를 선택해도 연결점은 켜진 상태로 유지됩니다.").font(.caption)
            if state.selected?.kind == .connector {
                DisclosureGroup("연결점과 경로") {
                    VStack(alignment: .leading, spacing: 6) {
                Text("선 중간의 원형 점을 드래그하면 양 끝 연결을 유지하면서 경로를 조정합니다.").font(.caption)
                Button("중간 경로 초기화") { state.updateSelected { $0.connectorOffset = nil } }
                Picker("시작 연결점", selection: Binding(get: { state.selected.map { anchorIndex($0.sourceAnchor) } ?? 0 }, set: { index in state.updateSelected { $0.sourceAnchor = anchor(index) } })) { anchorLabels }
                Picker("끝 연결점", selection: Binding(get: { state.selected.map { anchorIndex($0.targetAnchor) } ?? 1 }, set: { index in state.updateSelected { $0.targetAnchor = anchor(index) } })) { anchorLabels }
                        Button("연결 해제", role: .destructive) { state.deleteSelected() }
                    }.padding(.top, 8)
                }
            }
        }
    }
    private var anchorLabels: some View { Group { Text("왼쪽").tag(0); Text("오른쪽").tag(1); Text("위").tag(2); Text("아래").tag(3) } }
    private func connectionStyleBinding<T>(_ key: WritableKeyPath<MacPDFStyle, T>, field: String) -> Binding<T> {
        Binding(get: { state.connectionStyle[keyPath: key] }, set: { value in var next = state.connectionStyle; next[keyPath: key] = value; state.setConnectionStyle(next, field: field) })
    }
    private func anchor(_ index: Int) -> MacPDFPoint { MacPDFPoint([CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)][index]) }
    private func anchorIndex(_ p: MacPDFPoint) -> Int { p.x == 0 ? 0 : p.x == 1 ? 1 : p.y == 1 ? 2 : 3 }
    private var selectedOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("복사", systemImage: "doc.on.doc") { state.copySelected() }
                Spacer()
                Button("복제", systemImage: "plus.square.on.square") { state.duplicateSelected() }
                Spacer()
                Button("삭제", systemImage: "trash", role: .destructive) { state.deleteSelected() }
            }.frame(minHeight: 32)
            Divider()
            Button("최상단", systemImage: "square.3.layers.3d.top.filled") { state.reorderSelected(front: true) }
            Button("최하단", systemImage: "square.3.layers.3d.bottom.filled") { state.reorderSelected(front: false) }
            if state.selected?.kind == .image {
                Divider()
                Button("90° 회전", systemImage: "rotate.right") { state.rotateSelectedImageContent() }
                Button("좌우 반전", systemImage: "arrow.left.and.right") { state.updateSelected { $0.flipped.toggle() } }
                Button("자르기", systemImage: "crop") { modal = .crop }
                Button("교체", systemImage: "photo.on.rectangle") { chooseImage(replacing: true) }
                Button("이미지 편집", systemImage: "pencil") { modal = .imageEditor }
                Divider()
                Button("원본 이미지 복원", systemImage: "arrow.uturn.backward") {
                    state.updateSelected { if let data = $0.originalImageData { $0.imageData = data }; $0.rotation = 0; $0.flipped = false }
                }
                Button("원본 크기", systemImage: "arrow.up.left.and.arrow.down.right") { state.resetSelectedImageSize() }
            } else if state.selected?.kind != .ink && state.selected?.kind != .connector {
                Button("90° 회전", systemImage: "rotate.right") { state.updateSelected { $0.rotation += .pi / 2 } }
            }
        }
        .buttonStyle(.plain)
    }
    private var footer: some View {
        HStack {
            if state.pageControlPosition == "bottom" {
                Button { state.goToPage(max(0, state.currentPage - 1)) } label: { Image(systemName: "chevron.left") }
                Text("\(state.currentPage + 1) / \(state.pageCount)")
                Button { state.goToPage(min(state.pageCount - 1, state.currentPage + 1)) } label: { Image(systemName: "chevron.right") }
            }
            Spacer(); Text(state.status).font(.caption).foregroundStyle(.secondary)
            Button("−") { state.setZoom(state.zoom - 10) }; Text("\(state.zoom)%"); Button("+") { state.setZoom(state.zoom + 10) }
        }.buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 30)
    }
    private var sidePageControls: some View {
        VStack(spacing: 12) {
            Button { state.goToPage(max(0, state.currentPage - 1)) } label: { Image(systemName: "chevron.up") }
            Text("\(state.currentPage + 1)/\(state.pageCount)").font(.caption)
            Button { state.goToPage(min(state.pageCount - 1, state.currentPage + 1)) } label: { Image(systemName: "chevron.down") }
            Button { state.showPages.toggle() } label: { Image(systemName: "rectangle.grid.1x2") }
        }.buttonStyle(.borderless).padding(10).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 12)).padding(8)
    }
    private func detachedPalette(in size: CGSize) -> some View {
        let width = max(220, min(state.paletteSize.width, size.width - 20)), height = max(140, min(state.paletteSize.height, size.height - 70))
        let offset = CGSize(width: min(0, max(-max(0, size.width - width - 20), state.paletteOffset.width + paletteDrag.width)), height: max(0, min(max(0, size.height - height - 70), state.paletteOffset.height + paletteDrag.height)))
        return VStack(spacing: 8) {
            HStack { Image(systemName: "arrow.up.and.down.and.arrow.left.and.right"); Text("상세 팔레트").font(.headline); Spacer(); Button { state.paletteDetached = false; state.alwaysShowPalette = false; state.rememberSettings() } label: { Image(systemName: "xmark") } }
                .contentShape(Rectangle()).gesture(DragGesture().updating($paletteDrag) { value, drag, _ in if !state.paletteLocked { drag = value.translation } }.onEnded { value in if !state.paletteLocked { state.paletteOffset.width += value.translation.width; state.paletteOffset.height += value.translation.height; state.rememberSettings() } })
            options(maxHeight: max(1, height - 54))
        }.padding(12).frame(width: width, height: height, alignment: .top)
            .background(MacPDFPanelSurface(radius: 12, toolPalette: true)).shadow(radius: 4).offset(offset).padding(10)
    }
    private func chooseImage() { chooseImage(replacing: false) }
    private func styleBinding<T>(_ key: WritableKeyPath<MacPDFStyle, T>, field: String) -> Binding<T> {
        Binding(get: { state.style[keyPath: key] }, set: { value in var style = state.style; style[keyPath: key] = value; state.setStyle(style, field: field) })
    }
    private func colorBinding(_ key: WritableKeyPath<MacPDFStyle, MacPDFRGBA>, field: String) -> Binding<Color> {
        Binding(get: { Color(nsColor: state.style[keyPath: key].color) }, set: { value in var style = state.style; style[keyPath: key] = MacPDFRGBA(NSColor(value)); state.setStyle(style, field: field) })
    }
    private func handleImageAction(_ action: MacPDFImageAction) {
        state.menuVisible = false
        switch action {
        case .replace: chooseImage(replacing: true)
        case .resetSize: state.resetSelectedImageSize()
        case .rotate: state.rotateSelectedImageContent()
        case .flip: state.updateSelected { $0.flipped.toggle() }
        case .crop: modal = .crop
        case .edit: modal = .imageEditor
        case .systemEdit: modal = .systemImageEditor
        case .front: state.reorderSelected(front: true)
        case .back: state.reorderSelected(front: false)
        }
        if [.resetSize, .rotate, .flip, .front, .back].contains(action) { state.menuVisible = true }
    }
    private func chooseImage(replacing: Bool) {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.image]; panel.allowsMultipleSelection = !replacing
        panel.begin { response in
            guard response == .OK else { return }
            for url in panel.urls {
                let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                guard let image = NSImage(contentsOf: url) else { state.error = "이미지 파일을 열지 못했습니다."; continue }
                if replacing, let data = image.tiffRepresentation { state.updateSelected { $0.imageData = data; $0.originalImageData = data } }
                else { state.insertImage(image) }
            }
        }
    }
}

/// Coalesce measurements for the next run-loop turn and keep the scroll
/// viewport stable when the measured size rounds to the same point.
@MainActor
private final class MacPDFOptionsSizing: ObservableObject {
    @Published private(set) var height: CGFloat = 360
    private var pendingHeight: CGFloat?
    private var updateScheduled = false

    func measure(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        pendingHeight = max(1, value.rounded(.up))
        guard !updateScheduled else { return }
        updateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateScheduled = false
            guard let next = self.pendingHeight else { return }
            self.pendingHeight = nil
            guard self.height != next else { return }
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) { self.height = next }
        }
    }
}

/// Short palettes hug their contents; longer palettes remain fully scrollable.
struct MacPDFCompactOptions<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: () -> Content
    @StateObject private var sizing = MacPDFOptionsSizing()
    var body: some View {
        ScrollView {
            content().fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sizing.measure($0) }
        }
        .frame(height: min(maxHeight, sizing.height))
    }
}

struct MacPDFToolOptionsHeader: View {
    let title: String
    let symbol: String
    var onBack: (() -> Void)? = nil
    var onSelection: (() -> Void)? = nil
    let onClose: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                MacPDFActionButton(title: "", symbol: "chevron.left", identifier: "pdf.options.back", accessibilityTitle: "이전 설정", action: onBack)
                    .frame(width: 24, height: 26)
            } else {
                Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(PDFToolColors.accent).frame(width: 20)
            }
            Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 0)
            if let onSelection {
                Button(action: onSelection) { Label("선택 개체", systemImage: "ellipsis").lineLimit(1) }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(PDFToolColors.soft)
            }
            if let onClose {
                MacPDFActionButton(title: "", symbol: "xmark", identifier: "pdf.toolOptions.close",
                                   accessibilityTitle: "도구 설정 닫기", action: onClose)
                    .frame(width: 32, height: 32).padding(.trailing, -6)
            }
        }
        .frame(height: 54)
    }
}

private struct MacPDFStepRow: View {
    let title: String
    @Binding var value: Int
    let limits: ClosedRange<Int>
    let unit: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            HStack(spacing: 2) {
                Button { value -= 1 } label: { Image(systemName: "minus").frame(width: 28, height: 28) }
                    .disabled(value <= limits.lowerBound).accessibilityLabel(title + " 줄이기")
                Text("\(value) \(unit)").monospacedDigit().frame(minWidth: 54)
                Button { value += 1 } label: { Image(systemName: "plus").frame(width: 28, height: 28) }
                    .disabled(value >= limits.upperBound).accessibilityLabel(title + " 늘리기")
            }
            .font(.system(size: 13)).padding(2).buttonStyle(.plain).background(PDFToolColors.preview, in: RoundedRectangle(cornerRadius: 9))
        }
    }
}

struct MacPDFOptionSlider: View {
    let title: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let display: String

    var body: some View {
        HStack(spacing: 12) {
            Text(title).fixedSize()
            Slider(value: value, in: range).accessibilityLabel(title)
                .tint(PDFToolColors.accent)
            Text(display).font(.system(size: 13, weight: .medium)).monospacedDigit().frame(minWidth: 54, alignment: .trailing).fixedSize()
        }
        .font(.system(size: 14, weight: .medium)).frame(minHeight: 42)
    }
}

struct MacPDFPagesView: View {
    @ObservedObject var state: MacPDFEditorState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("페이지 목록", systemImage: "sidebar.left")
                .font(.headline)
            Picker("페이지 목록", selection: $state.favoritesOnly) {
                Text("전체").tag(false)
                Text("즐겨찾기").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)

            if state.favoritesOnly && state.favorites.isEmpty {
                Text("즐겨찾기 페이지가 없습니다.")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach((0..<state.pageCount).filter { !state.favoritesOnly || state.favorites.contains($0) }, id: \.self) { index in
                            if let page = state.document.page(at: index) { row(page, index: index) }
                        }
                    }
                }
            }
            Divider()
            Text("\(state.currentPage + 1)페이지 선택")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("위로", systemImage: "arrow.up") { state.movePage(from: state.currentPage, to: state.currentPage - 1) }
                    .disabled(state.currentPage <= 0 || !visibleCurrentPage)
                Button("아래로", systemImage: "arrow.down") { state.movePage(from: state.currentPage, to: state.currentPage + 1) }
                    .disabled(state.currentPage >= state.pageCount - 1 || !visibleCurrentPage)
            }
            .buttonStyle(.bordered)
        }
        .padding(10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var visibleCurrentPage: Bool {
        !state.favoritesOnly || state.favorites.contains(state.currentPage)
    }

    private func row(_ page: PDFPage, index: Int) -> some View {
        HStack(spacing: 6) {
            Button {
                state.goToPage(index)
            } label: {
                HStack(spacing: 8) {
                    MacPDFThumbnail(page: page)
                        .id(ObjectIdentifier(page))
                        .frame(width: 40, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(index + 1)페이지").font(.caption)
                        if state.currentPage == index {
                            Text("현재").font(.caption2).foregroundStyle(Color.accentColor)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                state.goToPage(index)
                state.toggleFavorite()
            } label: {
                Image(systemName: state.favorites.contains(index) ? "star.fill" : "star")
                    .foregroundStyle(state.favorites.contains(index) ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.favorites.contains(index) ? "즐겨찾기 해제" : "즐겨찾기 추가")
        }
        .padding(5)
        .background(state.currentPage == index ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct MacPDFThumbnail: View {
    let page: PDFPage
    @State private var image: NSImage?
    var body: some View {
        Group { if let image { Image(nsImage: image).resizable().scaledToFit() } else { ProgressView() } }
            .frame(width: 130, height: 150)
            .task(id: ObjectIdentifier(page)) { image = page.thumbnail(of: CGSize(width: 150, height: 180), for: .cropBox) }
    }
}

struct MacPDFCropView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var state: MacPDFEditorState
    @State private var x = 0.0
    @State private var y = 0.0
    @State private var width = 1.0
    @State private var height = 1.0
    @State private var keepOriginal = true
    var body: some View {
        VStack(spacing: 12) {
            Text("이미지 자르기").font(.headline)
            if let data = state.selected?.imageData, let image = NSImage(data: data) {
                GeometryReader { geometry in
                    let ratio = min(geometry.size.width / max(1, image.size.width), geometry.size.height / max(1, image.size.height))
                    let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
                    Image(nsImage: image).resizable().frame(width: size.width, height: size.height)
                        .overlay(alignment: .topLeading) { Rectangle().stroke(Color.accentColor, lineWidth: 2).background(Color.accentColor.opacity(0.12)).frame(width: size.width * min(width, 1 - x), height: size.height * min(height, 1 - y)).offset(x: size.width * x, y: size.height * y) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }.frame(height: 280)
            }
            cropSlider("너비", value: $width, in: 0.05...1)
            cropSlider("높이", value: $height, in: 0.05...1)
            DisclosureGroup("자르기 위치") {
                cropSlider("왼쪽", value: $x, in: 0...0.95)
                cropSlider("위", value: $y, in: 0...0.95)
            }
            Toggle("원본 이미지 보관", isOn: $keepOriginal)
            HStack { Button("취소") { dismiss() }; Spacer(); Button("자르기 적용") { crop(); dismiss() }.keyboardShortcut(.defaultAction) }
        }.padding(20).background(Color(nsColor: .windowBackgroundColor))
    }

    private func cropSlider(_ label: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        HStack {
            Text(label).frame(width: 36, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(label)
            Text("\(Int(value.wrappedValue * 100))%").monospacedDigit().frame(width: 42, alignment: .trailing)
        }
    }

    private func crop() {
        guard let data = state.selected?.imageData, let image = NSImage(data: data), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let rect = CGRect(x: Double(cg.width) * x, y: Double(cg.height) * y, width: Double(cg.width) * min(width, 1 - x), height: Double(cg.height) * min(height, 1 - y)).integral
        guard let cropped = cg.cropping(to: rect), let output = NSImage(cgImage: cropped, size: .zero).tiffRepresentation else { state.error = "이미지를 자르지 못했습니다."; return }
        state.updateSelected { $0.imageData = output; if !keepOriginal { $0.originalImageData = output }; $0.bounds.size.height = $0.bounds.width * Double(cropped.height) / Double(cropped.width) }
    }
}

@MainActor
final class MacPDFExportController: NSObject, ObservableObject {
    private var picker: NSSharingServicePicker?
    func download(_ state: MacPDFEditorState) {
        guard let data = state.exportPDF() else { state.error = "공유 PDF를 만들지 못했습니다."; return }
        let panel = NSSavePanel(); panel.allowedContentTypes = [.pdf]; panel.nameFieldStringValue = state.fileName; panel.title = "편집 PDF 다운로드"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try data.write(to: url, options: .atomic); state.status = "PDF 파일 저장됨" } catch { state.error = error.localizedDescription }
        }
    }
    func share(_ state: MacPDFEditorState) {
        guard let data = state.exportPDF(), let view = state.canvas else { state.error = "공유 PDF를 만들지 못했습니다."; return }
        do {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NF-PDF-Share-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let name = state.fileName.replacingOccurrences(of: "/", with: "-")
            let url = directory.appendingPathComponent(name.lowercased().hasSuffix(".pdf") ? name : name + ".pdf")
            try data.write(to: url, options: .atomic)
            picker = NSSharingServicePicker(items: [url]); picker?.show(relativeTo: CGRect(x: view.bounds.maxX - 30, y: view.bounds.maxY - 30, width: 1, height: 1), of: view, preferredEdge: .minY)
        } catch { state.error = error.localizedDescription }
    }
}

private struct MacPDFDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack {
                    configuration.label
                    Spacer(minLength: 0)
                    Image(systemName: configuration.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption).foregroundStyle(PDFToolColors.soft)
                }.frame(minHeight: 38).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if configuration.isExpanded { configuration.content }
        }
    }
}

private struct MacPDFColorEditor: View {
    let label: String
    @Binding var color: Color
    let opaque: Bool
    static let palette: [UInt32] = [0xf2f4fc, 0x232731, 0x4c9cff, 0xff625d, 0xffa649, 0xf6d34b, 0x51cc93, 0xb18aff]
    private var alpha: Double { NSColor(color).alphaComponent }
    var body: some View {
        let current = PDFDocumentMarkerStyle.rgb(color)
        HStack {
            Text(label + " 색상")
            Spacer()
            Text(String(format: "#%06X", current ?? 0)).font(.system(size: 12)).foregroundStyle(PDFToolColors.soft)
        }.frame(minHeight: 38)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 32), spacing: 4)], spacing: 4) {
            ForEach(Self.palette, id: \.self) { rgb in
                let shade = Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
                let selected = current == rgb && alpha > 0
                Button { color = shade.opacity(alpha == 0 ? 1 : alpha) } label: {
                    Circle().fill(shade).frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(.gray.opacity(0.35)))
                        .overlay { if selected { Circle().fill(.white).frame(width: 6, height: 6) } }
                        .frame(width: 32, height: 32)
                        .overlay { if selected { Circle().strokeBorder(shade, lineWidth: 2) } }
                }.buttonStyle(.plain).accessibilityLabel(String(format: "색상 #%06X", rgb))
            }
        }
        PDFToolColors.edge.frame(height: 1)
        HStack {
            Text("직접 선택")
            Spacer()
            ColorPicker("사용자 지정 색상", selection: $color, supportsOpacity: !opaque)
                .labelsHidden().controlSize(.regular).frame(width: 48, height: 32)
        }.frame(minHeight: 38)
        if !opaque {
            MacPDFOptionSlider(title: "불투명도", value: Binding(get: { alpha * 100 }, set: {
                color = Color(nsColor: NSColor(color).withAlphaComponent($0.rounded() / 100))
            }), range: 0...100, display: "\(Int((alpha * 100).rounded()))%")
        }
    }
}
