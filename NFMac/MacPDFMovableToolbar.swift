import AppKit
import Combine
import SwiftUI

enum MacPDFToolbarLayout {
    static let topInset: CGFloat = 4
    static let sideInset: CGFloat = 8
    static let bottomInset: CGFloat = 14
    static let horizontalHeight: CGFloat = 71

    static func availableSize(in viewport: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: max(1, viewport.width - 2 * sideInset) / scale,
               height: max(1, viewport.height - topInset - bottomInset) / scale)
    }
    // Zero means the default length. Keep the preference intact on narrow panes.
    static func size(vertical: Bool, lengths: CGSize, available: CGSize, liveMarkup: Bool = false) -> CGSize {
        let length = vertical ? lengths.height : lengths.width
        // Live markup has two more tools and separate history, zoom and exit controls.
        let defaultWidth: CGFloat = liveMarkup ? 1160 : 736
        let preferred = length > 0 ? max(200, length) : (vertical ? 416 : defaultWidth)
        return vertical
            ? CGSize(width: 64, height: min(preferred, available.height))
            : CGSize(width: min(preferred, available.width), height: horizontalHeight)
    }

    static func clamp(_ offset: CGSize, toolbar: CGSize, viewport: CGSize, scale: CGFloat) -> CGSize {
        let x = max(0, (viewport.width - toolbar.width * scale) / 2 - sideInset)
        let y = max(0, viewport.height - bottomInset - topInset - toolbar.height * scale)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(0, max(-y, offset.height)))
    }

    static func optionsPanel(near toolbar: CGRect, in viewport: CGSize, vertical: Bool,
                             preferredHeight: CGFloat = 384) -> (frame: CGRect, alignment: Alignment) {
        let inset: CGFloat = 8, gap: CGFloat = 14
        let width = min(382, max(1, viewport.width - 2 * inset))
        let height = min(preferredHeight, max(1, viewport.height - 2 * inset))
        let left = toolbar.minX - gap - inset
        let right = viewport.width - inset - toolbar.maxX - gap
        if vertical && max(left, right) >= min(220, width) {
            let panelWidth = min(width, max(left, right))
            let x = left >= right ? toolbar.minX - gap - panelWidth : toolbar.maxX + gap
            let y = max(inset, min(toolbar.minY, viewport.height - inset - height))
            return (CGRect(x: x, y: y, width: panelWidth, height: height), .top)
        }

        let above = toolbar.minY - gap - inset
        let below = viewport.height - inset - toolbar.maxY - gap
        let x = max(inset, min(toolbar.midX - width / 2, viewport.width - inset - width))
        if max(above, below) < min(144, height) {
            // A tall toolbar can fill a very narrow split pane. In that case
            // place the settings at the edge with the most space.
            let y = above >= below ? inset : viewport.height - inset - height
            return (CGRect(x: x, y: max(inset, y), width: width, height: height), above >= below ? .top : .bottom)
        }
        let panelHeight = min(height, max(above, below))
        let y = above >= below ? toolbar.minY - gap - panelHeight : toolbar.maxY + gap
        return (CGRect(x: x, y: y, width: width, height: panelHeight), above >= below ? .bottom : .top)
    }
}

struct MacPDFToolbarBounds: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

private struct ToolbarScroller<Content: View>: View {
    let vertical: Bool
    @ViewBuilder var content: () -> Content
    @State private var tools = CGRect.zero
    private let arrowLength: CGFloat = 22

    var body: some View {
        GeometryReader { area in
            let length = vertical ? area.size.height : area.size.width
            let extent = vertical ? tools.height : tools.width
            let overflow = extent > length + 0.5
            let visible = max(1, length - (overflow ? 2 * arrowLength : 0))
            let limit = max(0, extent - visible)
            let position = vertical ? -tools.minY : -tools.minX
            let stack = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
            let items = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
            ScrollViewReader { proxy in
                stack {
                    if overflow {
                        arrow(forward: false, enabled: position > 0.5) {
                            page(proxy, to: position - visible * 0.85, limit: limit)
                        }
                    }
                    ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                        items { content() }
                            .fixedSize()
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { tools = $0 }
                            .id("tools")
                    }
                    if overflow {
                        arrow(forward: true, enabled: position < limit - 0.5) {
                            page(proxy, to: position + visible * 0.85, limit: limit)
                        }
                    }
                }
                .frame(width: area.size.width, height: area.size.height)
            }
        }
    }

    // Align the same fraction of the tool strip and viewport. Leave overlap
    // between pages so a partially visible button is reachable in one click.
    private func page(_ proxy: ScrollViewProxy, to offset: CGFloat, limit: CGFloat) {
        guard limit > 0 else { return }
        let fraction = min(1, max(0, offset / limit))
        proxy.scrollTo("tools", anchor: vertical ? UnitPoint(x: 0.5, y: fraction) : UnitPoint(x: fraction, y: 0.5))
    }

    private func arrow(forward: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        let symbol = vertical ? (forward ? "chevron.down" : "chevron.up") : (forward ? "chevron.right" : "chevron.left")
        return MacPDFActionButton(title: "", symbol: symbol,
                                  identifier: forward ? "pdf.toolbar.next" : "pdf.toolbar.previous",
                                  accessibilityTitle: forward ? "다음 도구 보기" : "이전 도구 보기", action: action)
            .frame(width: vertical ? 32 : arrowLength, height: vertical ? arrowLength : 30)
            .background(Color.primary.opacity(enabled ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 5))
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.25)
    }
}

struct MacPDFToolPaletteButton: View {
    let toolID: String
    let title: String
    let symbol: String
    let isSelected: Bool
    var tooltip: String? = nil
    var onOffValue = false
    let action: () -> Void

    private var shortTitle: String {
        switch toolID {
        case "view": "이동"
        case "document": "문서"
        case "webLink": "링크"
        case "shareScreen": "공유"
        case "ruler": "자"
        case "editBody": "본문"
        default: title
        }
    }

    var body: some View {
        MacPDFActionButton(title: "", identifier: "pdf.tool." + toolID, accessibilityTitle: title, action: action)
            .frame(width: 46, height: 55)
            .background(isSelected ? PDFToolColors.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                VStack(spacing: 5) {
                    Image(systemName: symbol).font(.system(size: 17)).frame(height: 19)
                    Text(shortTitle).font(.system(size: 11, weight: isSelected ? .bold : .medium)).lineLimit(1)
                }
                .foregroundStyle(isSelected ? PDFToolColors.accent : PDFToolColors.soft)
                .allowsHitTesting(false).accessibilityHidden(true)
                if isSelected {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(PDFToolColors.accent.opacity(0.48))
                        .allowsHitTesting(false)
                }
            }
            .help(tooltip ?? title)
            .accessibilityLabel(title)
            .accessibilityValue(onOffValue ? (isSelected ? "켜짐" : "꺼짐") : (isSelected ? "선택됨" : ""))
    }
}

/// Own live movement here, not in the editor: dragging must not rebuild the
/// PDF canvas. Only the final, bounded position is published/persisted.
struct MacPDFMovableToolbar<Content: View>: View {
    @ObservedObject var state: MacPDFEditorState
    let viewport: CGSize
    var onExitMarkup: (() -> Void)?
    @ViewBuilder var content: () -> Content
    @State private var drag: DragSession?
    @State private var resize: ResizeSession?
    private struct DragSession { let origin: CGSize; var offset: CGSize }
    private struct ResizeSession {
        let size: CGSize
        let origin: CGSize
        var lengths: CGSize
        var offset: CGSize
    }
    private var scale: CGFloat { CGFloat(state.toolbarScale) }
    private var vertical: Bool { state.verticalToolbar }
    private func size(for lengths: CGSize) -> CGSize {
        MacPDFToolbarLayout.size(vertical: vertical, lengths: lengths,
                                 available: MacPDFToolbarLayout.availableSize(in: viewport, scale: scale),
                                 liveMarkup: onExitMarkup != nil)
    }
    private var toolbarSize: CGSize { size(for: resize?.lengths ?? state.toolbarLengths) }
    private func bounded(_ offset: CGSize) -> CGSize {
        MacPDFToolbarLayout.clamp(offset, toolbar: toolbarSize, viewport: viewport, scale: scale)
    }

    var body: some View {
        let stack = vertical ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        stack {
            MacPDFToolbarDragHandle(isLocked: state.paletteLocked, onBegan: beginDrag, onChanged: updateDrag, onEnded: endDrag)
                .frame(width: 32, height: 30)
            ToolbarScroller(vertical: vertical, content: content)
            if let onExitMarkup {
                MacPDFActionButton(title: "", symbol: "rectangle.portrait.and.arrow.right",
                                   identifier: "pdf.live.exit", accessibilityTitle: "마크업 비활성화", action: onExitMarkup)
                    .frame(width: 32, height: 30)
            }
            MacPDFToolbarDragHandle(isLocked: false, resizeAxis: vertical ? .vertical : .horizontal,
                                    onReset: resetLength, onBegan: beginResize, onChanged: updateResize, onEnded: endResize)
                .frame(width: vertical ? 32 : 18, height: vertical ? 18 : 30)
        }
        .padding(8)
        .frame(width: toolbarSize.width, height: toolbarSize.height)
        .foregroundStyle(PDFToolColors.soft)
        .tint(PDFToolColors.accent)
        .background(PDFToolColors.bar, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PDFToolColors.edge, lineWidth: 1).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
        .anchorPreference(key: MacPDFToolbarBounds.self, value: .bounds) { $0 }
        .scaleEffect(scale, anchor: .bottom)
        .offset(bounded(resize?.offset ?? drag?.offset ?? state.toolbarOffset))
        .padding(.bottom, MacPDFToolbarLayout.bottomInset)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
        .onChange(of: state.paletteLocked) { _, locked in if locked { drag = nil } }
        .onChange(of: vertical) { _, _ in drag = nil; resize = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { notification in
            if notification.object as? NSWindow === state.canvas?.window { drag = nil; resize = nil }
        }
        .onDisappear { drag = nil; resize = nil }
    }

    private func beginResize() {
        let origin = bounded(state.toolbarOffset)
        resize = ResizeSession(size: toolbarSize, origin: origin, lengths: state.toolbarLengths, offset: origin)
    }
    private func updateResize(_ translation: CGSize) {
        guard var session = resize else { return }
        var requested = state.toolbarLengths
        if vertical { requested.height = max(1, session.size.height + translation.height / scale) }
        else { requested.width = max(1, session.size.width + translation.width / scale) }
        let result = size(for: requested)
        // The toolbar is anchored at bottom center. Keep its leading edge
        // stationary until the opposite end reaches the viewport boundary.
        session.offset = session.origin
        session.lengths = state.toolbarLengths
        if vertical {
            if result.height != session.size.height { session.lengths.height = result.height }
            session.offset.height += (result.height - session.size.height) * scale
        } else {
            if result.width != session.size.width { session.lengths.width = result.width }
            session.offset.width += (result.width - session.size.width) * scale / 2
        }
        resize = session
    }
    private func endResize(_ translation: CGSize) {
        updateResize(translation)
        guard let session = resize else { return }
        let offset = bounded(session.offset)
        resize = nil
        guard session.lengths != state.toolbarLengths else { return }
        state.toolbarLengths = session.lengths
        state.toolbarOffset = offset
        state.rememberSettings()
    }
    private func resetLength() {
        if vertical { state.toolbarLengths.height = 0 } else { state.toolbarLengths.width = 0 }
        state.rememberSettings()
    }

    private func beginDrag() {
        guard !state.paletteLocked else { return }
        let origin = bounded(state.toolbarOffset)
        drag = DragSession(origin: origin, offset: origin)
    }
    private func updateDrag(_ translation: CGSize) {
        guard !state.paletteLocked, var session = drag else { return }
        session.offset = bounded(CGSize(width: session.origin.width + translation.width, height: session.origin.height + translation.height))
        drag = session
    }
    private func endDrag(_ translation: CGSize) {
        guard !state.paletteLocked, let session = drag else { drag = nil; return }
        let offset = bounded(CGSize(width: session.origin.width + translation.width, height: session.origin.height + translation.height))
        // Clear preview and commit together; never show saved + live movement.
        var transaction = Transaction(animation: nil); transaction.disablesAnimations = true
        withTransaction(transaction) { state.toolbarOffset = offset; drag = nil }
        state.rememberSettings()
    }
}

/// Window-space pointer deltas stay stable while the scaled toolbar moves.
/// This handle never takes keyboard focus away from the PDF/text editor.
struct MacPDFToolbarDragHandle: NSViewRepresentable {
    let isLocked: Bool
    var resizeAxis: Axis?
    var onReset: (() -> Void)?
    let onBegan: () -> Void
    let onChanged: (CGSize) -> Void
    let onEnded: (CGSize) -> Void
    func makeNSView(context: Context) -> HandleView {
        let view = HandleView()
        view.imageScaling = .scaleProportionallyDown
        let identifier = resizeAxis == nil ? "pdf.toolbar.move" : "pdf.toolbar.resize"
        view.identifier = NSUserInterfaceItemIdentifier(identifier)
        view.setAccessibilityElement(true); view.setAccessibilityRole(.image)
        view.setAccessibilityIdentifier(identifier)
        view.setAccessibilityLabel(resizeAxis == nil ? "도구창 이동" : "도구창 길이 조절")
        updateNSView(view, context: context); return view
    }
    func updateNSView(_ view: HandleView, context: Context) {
        view.isLocked = isLocked; view.onBegan = onBegan; view.onChanged = onChanged; view.onEnded = onEnded
        view.resizeAxis = resizeAxis
        view.onReset = onReset
        if let resizeAxis {
            view.image = NSImage(systemSymbolName: resizeAxis == .vertical ? "arrow.up.and.down" : "arrow.left.and.right",
                                 accessibilityDescription: "도구창 길이 조절")?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
            view.contentTintColor = .secondaryLabelColor
            view.toolTip = "드래그하여 도구창 길이 조절 · 두 번 클릭하면 기본 길이로 복원"
            return
        }
        view.image = NSImage(systemSymbolName: isLocked ? "lock" : "arrow.up.and.down.and.arrow.left.and.right", accessibilityDescription: "도구창 이동")?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        view.contentTintColor = .labelColor
        view.toolTip = isLocked ? "도구창 위치 잠금됨" : "드래그하여 도구창 이동"
    }
    final class HandleView: NSImageView {
        var isLocked = false
        var onReset: (() -> Void)?
        var resizeAxis: Axis? {
            didSet {
                guard oldValue != resizeAxis else { return }
                invalidateIntrinsicContentSize()
                window?.invalidateCursorRects(for: self)
            }
        }
        override func resetCursorRects() {
            super.resetCursorRects()
            if let resizeAxis {
                addCursorRect(bounds, cursor: resizeAxis == .vertical ? .resizeUpDown : .resizeLeftRight)
            }
        }
        var onBegan: (() -> Void)?, onChanged: ((CGSize) -> Void)?, onEnded: ((CGSize) -> Void)?
        private var origin: CGPoint?
        override var acceptsFirstResponder: Bool { false }
        override var mouseDownCanMoveWindow: Bool { false }
        override var intrinsicContentSize: NSSize {
            NSSize(width: resizeAxis == .horizontal ? 18 : 32, height: resizeAxis == .vertical ? 18 : 30)
        }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isHidden, bounds.contains(convert(point, from: superview)) else { return nil }
            return self
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard !isLocked else { return }
            if event.clickCount == 2, let onReset { onReset(); return }
            origin = event.locationInWindow; onBegan?()
        }
        override func mouseDragged(with event: NSEvent) {
            guard !isLocked, let origin else { return }
            onChanged?(CGSize(width: event.locationInWindow.x - origin.x, height: origin.y - event.locationInWindow.y))
        }
        override func mouseUp(with event: NSEvent) {
            guard let origin else { return }
            self.origin = nil
            guard !isLocked else { return }
            onEnded?(CGSize(width: event.locationInWindow.x - origin.x, height: origin.y - event.locationInWindow.y))
        }
    }
}
