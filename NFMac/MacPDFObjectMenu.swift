import AppKit
import SwiftUI

enum MacPDFSelectionAction {
    case delete, rotate

    var symbol: String {
        switch self { case .delete: "trash"; case .rotate: "rotate.right" }
    }
}

enum MacPDFImageAction: String, CaseIterable {
    case replace, resetSize, rotate, flip, crop, edit, systemEdit, front, back
    var title: String {
        switch self { case .replace: "변경"; case .resetSize: "원본 크기"; case .rotate: "회전"; case .flip: "좌우 반전"; case .crop: "자르기"; case .edit: "이미지 편집"; case .systemEdit: "시스템 편집"; case .front: "최상단"; case .back: "최하단" }
    }
    var symbol: String {
        switch self { case .replace: "photo.on.rectangle"; case .resetSize: "arrow.counterclockwise"; case .rotate: MacPDFSelectionAction.rotate.symbol; case .flip: "arrow.left.and.right"; case .crop: "crop"; case .edit: "pencil.and.outline"; case .systemEdit: "macwindow"; case .front: "square.3.layers.3d.top.filled"; case .back: "square.3.layers.3d.bottom.filled" }
    }
}

enum MacPDFMenuLayout {
    private static let cornerSize: CGFloat = 22
    private static let cornerOffset: CGFloat = 19

    static func cornerControls(object: CGRect, viewport: CGSize) -> (delete: CGRect, rotate: CGRect)? {
        let radius = cornerSize / 2
        guard viewport.width >= 2 * cornerSize, viewport.height >= cornerSize,
              CGRect(origin: .zero, size: viewport).intersects(object) else { return nil }
        let y = max(0, object.minY - cornerOffset - radius)
        let left = min(max(0, object.minX - cornerOffset - radius), viewport.width - 2 * cornerSize)
        let right = min(max(left + cornerSize, object.maxX + cornerOffset - radius), viewport.width - cornerSize)
        return (CGRect(x: left, y: y, width: cornerSize, height: cornerSize),
                CGRect(x: right, y: y, width: cornerSize, height: cornerSize))
    }

    static func frame(object: CGRect, viewport: CGSize, preferredWidth: CGFloat, height: CGFloat = 34, connectorHandles: Bool = false) -> CGRect {
        let width = max(1, min(preferredWidth, viewport.width - 16)), h = max(1, min(height, viewport.height - 16))
        let clearance = connectorHandles ? 58 : cornerOffset + cornerSize / 2 + 12
        let above = object.minY - h - clearance
        let below = max(object.maxY + (connectorHandles ? 54 : 16), cornerSize + 12)
        let proposedY = above >= 8 ? above : below
        return CGRect(x: min(max(8, object.midX - width / 2), max(8, viewport.width - width - 8)), y: min(max(8, proposedY), max(8, viewport.height - h - 8)), width: width, height: h)
    }
}

struct MacPDFObjectMenu: View {
    private enum AppearancePage { case style, background }

    @ObservedObject var state: MacPDFEditorState
    let canvasSize: CGSize
    var documentMarkup = false
    let onImageAction: (MacPDFImageAction) -> Void
    @State private var hover: String?
    @State private var showsMore = false
    @State private var appearancePage: AppearancePage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let image = state.selection.count == 1 && state.selected?.kind == .image
        let anchor = state.selectionViewRect
        let count: CGFloat = state.selection.count == 1 ? 5 : 4
        let width = count * (compact ? 40 : 76) + 8
        let rect = MacPDFMenuLayout.frame(object: anchor, viewport: canvasSize, preferredWidth: width, height: 42,
                                          connectorHandles: state.connectorEnabled && state.selection.count == 1)
        let below = rect.minY >= anchor.maxY
        let above = rect.maxY <= anchor.minY
        let pointerX = min(max(state.selectionViewRect.midX - rect.minX, 12), max(rect.width - 12, 12))
        Group {
            if state.selectionViewRect.intersects(CGRect(origin: .zero, size: canvasSize)) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        if image {
                            bubble("교체", MacPDFImageAction.replace.symbol, id: "replace") { onImageAction(.replace) }
                            bubble("자르기", MacPDFImageAction.crop.symbol, id: "crop") { onImageAction(.crop) }
                        } else if state.selection.count == 1 {
                            bubble("편집", "pencil", id: "edit") {
                                if let object = state.selected, object.kind == .text { state.canvas?.beginTextEditing(object) }
                                else { state.optionsTool = state.tool; state.menuVisible = false }
                            }
                        }
                        bubble("복사", "doc.on.doc", id: "copy") { state.copySelected() }
                        if !image {
                            bubble("복제", "plus.square.on.square", id: "duplicate") { state.duplicateSelected(); state.menuVisible = true }
                        }
                        bubble("삭제", MacPDFSelectionAction.delete.symbol, id: "delete") { state.deleteSelected() }
                        bubble("더보기", "ellipsis", id: "more") {
                            appearancePage = nil
                            showsMore.toggle()
                        }
                            .popover(isPresented: $showsMore) {
                                if let appearancePage, image, let object = state.selected {
                                    PDFImageAppearanceEditor(imageData: object.imageData, bounds: object.bounds, flipped: object.flipped,
                                                             appearance: object.imageAppearance, startsAtBackground: appearancePage == .background,
                                                                onBack: { self.appearancePage = nil }) { appearance in
                                        state.applyImageAppearance(appearance, to: object.id)
                                        showsMore = false
                                    }
                                    .id(object.id)
                                } else {
                                    moreActions(image: image)
                                }
                            }
                    }
                    .padding(.horizontal, 5)
                    .frame(height: rect.height, alignment: .center)
                }
                .frame(width: rect.width, height: rect.height)
                .background(MacPDFPanelSurface(radius: 9))
                .overlay(alignment: below ? .topLeading : .bottomLeading) {
                    if below || above {
                        ObjectMenuPointer(pointsUp: below)
                            .fill(Color(nsColor: .windowBackgroundColor))
                            .overlay { ObjectMenuPointer(pointsUp: below).stroke(Color(nsColor: .separatorColor), lineWidth: 1) }
                            .frame(width: 12, height: 7)
                            .offset(x: pointerX - 6, y: below ? -6 : 6)
                            .allowsHitTesting(false)
                    }
                }
                .shadow(color: .black.opacity(0.18), radius: 7, y: 3)
                .position(x: rect.midX, y: rect.midY)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: state.menuVisible)
        .onChange(of: state.selection) { _, _ in showsMore = false }
    }

    private var compact: Bool {
        canvasSize.width < (state.selection.count == 1 ? 404 : 328)
    }

    private func moreActions(image: Bool) -> some View {
        ViewThatFits(in: .vertical) {
            actionList(image: image).fixedSize(horizontal: false, vertical: true)
            ScrollView { actionList(image: image) }
        }
        .frame(width: 226)
        .frame(maxHeight: max(144, canvasSize.height - 36))
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func actionList(image: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if image {
                item("이미지 스타일", "slider.horizontal.3", id: "image-appearance", closesMenu: false) { appearancePage = .style }
                item("배경 투명화", "checkerboard.rectangle", id: "remove-background", closesMenu: false) { appearancePage = .background }
                imageActions("이미지", [.rotate, .flip, .resetSize])
                imageActions("편집", [.edit, .systemEdit])
                item("복제", "plus.square.on.square", id: "duplicate") { state.duplicateSelected() }
            }
            section("쌓는 순서", divider: image)
            item("최상단", "square.3.layers.3d.top.filled", id: "front") { state.reorderSelected(front: true) }
            item("최하단", "square.3.layers.3d.bottom.filled", id: "back") { state.reorderSelected(front: false) }
            if documentMarkup {
                section("마크업 활성화")
                placement("최상단", "square.on.square", .front)
                placement("최하단", "square.on.square.dashed", .back)
                let assigned = state.selectionIsAssigned
                item(assigned ? "미지정" : "지정", assigned ? "eye.slash" : "eye", id: "markup.assignment") {
                    state.toggleMarkupAssignment()
                }
            }
            Divider().padding(.vertical, 6)
            item("닫기", "xmark", id: "close") { state.menuVisible = false }
        }
        .padding(8)
    }

    private func placement(_ title: String, _ symbol: String, _ layer: MacPDFObject.MarkupLayer) -> some View {
        item(title, symbol, id: "markup.\(layer.rawValue)", checked: state.selectionUses(layer)) {
            state.setMarkupLayer(layer)
        }
    }

    private func bubble(_ title: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        let active = id == "more" && showsMore
        return MacPDFActionButton(title: "", identifier: "pdf.object.\(id)", accessibilityTitle: title, action: action)
            .frame(width: compact ? 38 : 74, height: 32)
            .overlay {
                HStack(spacing: 6) {
                    Image(systemName: symbol).frame(width: 15)
                    if !compact { Text(title).lineLimit(1) }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(id == "delete" ? Color.red : active ? Color.accentColor : Color.primary)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background(active || hover == id ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .onHover { hover = $0 ? id : nil }
    }

    private func section(_ title: String, divider: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if divider { Divider().padding(.vertical, 6) }
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).frame(height: 24)
        }
    }

    private func imageActions(_ title: String, _ actions: [MacPDFImageAction]) -> some View {
        Group {
            section(title)
            ForEach(actions, id: \.rawValue) { action in
                item(action.title, action.symbol, id: action.rawValue) { onImageAction(action) }
            }
        }
    }

    private func item(_ title: String, _ symbol: String, id: String, closesMenu: Bool = true,
                      checked: Bool? = nil, action: @escaping () -> Void) -> some View {
        let label = checked == nil ? title : "마크업 활성화 \(title)"
        return MacPDFActionButton(title: "", identifier: "pdf.object.\(id)", accessibilityTitle: label) {
            if closesMenu { showsMore = false }
            action()
        }
        .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36)
        .overlay {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 16)
                Text(title)
                Spacer()
                if checked == true { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .background(hover == id ? Color.primary.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .onHover { hover = $0 ? id : nil }
        .accessibilityAddTraits(checked == true ? .isSelected : [])
    }
}

private struct ObjectMenuPointer: Shape {
    let pointsUp: Bool
    func path(in rect: CGRect) -> Path {
        let base = pointsUp ? rect.maxY : rect.minY
        let tip = pointsUp ? rect.minY : rect.maxY
        return Path { path in
            path.move(to: CGPoint(x: rect.minX, y: base))
            path.addLine(to: CGPoint(x: rect.midX, y: tip))
            path.addLine(to: CGPoint(x: rect.maxX, y: base))
        }
    }
}

struct MacPDFPanelSurface: View {
    var radius: CGFloat = 10
    var toolPalette = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        let edge = toolPalette ? PDFToolColors.soft.opacity(0.29) : Color(nsColor: .separatorColor)
        shape.fill(toolPalette ? PDFToolColors.panel : Color(nsColor: .windowBackgroundColor))
            .overlay(shape.strokeBorder(edge, lineWidth: 1))
    }
}

struct MacPDFTextAssistant: View {
    @ObservedObject var state: MacPDFEditorState
    @State private var boxOptionsVisible = false
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                Button { state.canvas?.textUndo(redo: false) } label: { Image(systemName: "arrow.uturn.backward") }.help("텍스트 실행 취소")
                Button { state.canvas?.textUndo(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }.help("텍스트 다시 실행")
                Button("서체") { state.canvas?.showFontPicker() }.accessibilityIdentifier("pdf.text.font")
                Button("−") { set(\.fontSize, max(6, state.style.fontSize - 1), "fontSize") }
                Text("\(Int(state.style.fontSize))").monospacedDigit()
                Button("+") { set(\.fontSize, min(144, state.style.fontSize + 1), "fontSize") }
                format("B", \MacPDFStyle.bold, "bold"); format("I", \MacPDFStyle.italic, "italic")
                format("U", \MacPDFStyle.underline, "underline"); format("S", \MacPDFStyle.strike, "strike")
                ColorPicker("문자", selection: color(\.stroke, "stroke"), supportsOpacity: true).fixedSize()
                ColorPicker("배경", selection: color(\.fill, "fill"), supportsOpacity: true).fixedSize()
                ColorPicker("테두리", selection: Binding(get: { Color(nsColor: state.style.textBorder?.color ?? .clear) }, set: { value in var style = state.style; style.textBorder = .init(NSColor(value)); if style.width == 0 { style.width = 0.5 }; state.setStyle(style, field: "textBorder") }), supportsOpacity: true).fixedSize()
                MacPDFActionButton(title: "테두리 설정", identifier: "pdf.text.box") { boxOptionsVisible.toggle() }.frame(width: 80, height: 28)
                Picker("정렬", selection: Binding(get: { state.style.alignment }, set: { set(\.alignment, $0, "alignment") })) {
                    Text("왼쪽").tag(0); Text("가운데").tag(2); Text("오른쪽").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Button { state.canvas?.toggleTextLink() } label: { Image(systemName: "link") }.help("선택 URL 링크 적용·해제")
                MacPDFActionButton(title: "완료", identifier: "pdf.text.done") { state.canvas?.finishTextEditing(); state.menuVisible = true }.frame(width: 42, height: 28)
            }.buttonStyle(.borderless).padding(10)
        }.frame(height: 48).background(MacPDFPanelSurface(radius: 12)).shadow(radius: 3)
            .overlay(alignment: .topTrailing) {
                if boxOptionsVisible {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { Text("테두리 설정").font(.headline); Spacer(); MacPDFActionButton(title: "닫기", identifier: "pdf.text.box.close") {
                            boxOptionsVisible = false
                            DispatchQueue.main.async { if let input = state.canvas?.activeTextView { input.window?.makeFirstResponder(input) } }
                        }.frame(width: 42, height: 24) }
                        MacPDFTextPreview(style: state.style)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                        MacPDFTextBoxControls(state: state)
                    }.padding(12).frame(width: 260).background(MacPDFPanelSurface(radius: 12)).shadow(color: .black.opacity(0.18), radius: 7, y: 3).offset(y: 56)
                }
            }
    }
    private func set<T>(_ key: WritableKeyPath<MacPDFStyle, T>, _ value: T, _ field: String) { var style = state.style; style[keyPath: key] = value; state.setStyle(style, field: field) }
    private func color(_ key: WritableKeyPath<MacPDFStyle, MacPDFRGBA>, _ field: String) -> Binding<Color> { Binding(get: { Color(nsColor: state.style[keyPath: key].color) }, set: { set(key, .init(NSColor($0)), field) }) }
    private func format(_ title: String, _ key: WritableKeyPath<MacPDFStyle, Bool>, _ field: String) -> some View {
        MacPDFActionButton(title: title, identifier: "pdf.text.\(field)") { set(key, !state.style[keyPath: key], field) }.frame(width: 24, height: 26).background(state.style[keyPath: key] ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

/// Shared by the input assistant and the text tool's detail palette.
struct MacPDFTextBoxControls: View {
    @ObservedObject var state: MacPDFEditorState
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("두께 \(state.style.width, specifier: "%.1f") pt", value: value(\.width, field: "width"), in: 0...12, step: 0.5)
                .accessibilityIdentifier("pdf.text.border.width")
            MacPDFActionButton(title: "점선", identifier: "pdf.text.border.dashed", checked: state.style.dashed) {
                value(\.dashed, field: "dashed").wrappedValue.toggle()
            }
            .frame(height: 22)
            HStack {
                Text("모서리 라운드")
                Slider(value: Binding(get: { state.style.textCornerRadius ?? 0 }, set: { radius in var style = state.style; style.textCornerRadius = radius; state.setStyle(style, field: "textCornerRadius") }), in: 0...48, step: 1)
                    .accessibilityLabel("텍스트 박스 모서리 라운드").accessibilityIdentifier("pdf.text.border.radius")
                Text("\(state.style.textCornerRadius ?? 0, specifier: "%.0f") pt")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Text("두께 0은 테두리 없음, 라운드 0은 직각입니다.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private func value<T>(_ key: WritableKeyPath<MacPDFStyle, T>, field: String) -> Binding<T> {
        Binding(get: { state.style[keyPath: key] }, set: { value in var style = state.style; style[keyPath: key] = value; state.setStyle(style, field: field) })
    }
}

struct MacPDFTextPreview: View {
    let style: MacPDFStyle

    var body: some View {
        Text("텍스트 박스")
            .font(.custom(style.fontName, size: min(28, max(11, style.fontSize))))
            .bold(style.bold).italic(style.italic).underline(style.underline).strikethrough(style.strike)
            .foregroundStyle(Color(nsColor: style.stroke.color))
            .frame(maxWidth: 190, alignment: style.alignment == 2 ? .center : style.alignment == 1 ? .trailing : .leading)
            .padding(6)
            .background(Color(nsColor: style.fill.color), in: RoundedRectangle(cornerRadius: style.textCornerRadius ?? 0))
            .overlay {
                RoundedRectangle(cornerRadius: style.textCornerRadius ?? 0)
                    .strokeBorder(Color(nsColor: style.textBorder?.color ?? .clear),
                                  style: StrokeStyle(lineWidth: min(6, style.width), dash: style.dashed ? [4, 3] : []))
            }
            .accessibilityHidden(true)
    }
}
