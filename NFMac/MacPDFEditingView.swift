import AppKit
import PDFKit
import SwiftUI

struct MacPDFCanvas: NSViewRepresentable {
    @ObservedObject var state: MacPDFEditorState
    var isContainerResizing = false
    var onExitPaneExpansion: (() -> Void)?
    var freeNotes: PDFNoteWorkspaceState?
    var liveSurface: MacPDFLiveSurface?
    func makeNSView(context: Context) -> MacPDFEditingView {
        let view = MacPDFEditingView(); view.editor = state; state.canvas = view
        view.liveSurface = liveSurface
        view.onExitPaneExpansion = onExitPaneExpansion
        if liveSurface == nil {
            view.document = state.document; view.minScaleFactor = 0.1; view.maxScaleFactor = 10
        } else {
            view.backgroundColor = .clear
        }
        freeNotes?.attach(view)
        view.freeNotes = freeNotes
        freeNotes?.changeDocument = { [weak state] _, edit in state?.change(structure: true, edit) }
        if liveSurface == nil {
            view.displayMode = .singlePageContinuous; view.displaysPageBreaks = true; view.autoScales = true
        }
        view.installObservers(); view.refreshAnnotations(); return view
    }
    func updateNSView(_ view: MacPDFEditingView, context: Context) {
        view.onExitPaneExpansion = onExitPaneExpansion
        if view.document !== state.document { view.finishTextEditing(); view.document = state.document; view.refreshAnnotations() }
        if isContainerResizing { view.autoScales = false }
        if liveSurface == nil { state.configureView() }
        view.updateInteractionOverlay()
    }
    static func dismantleNSView(_ view: MacPDFEditingView, coordinator: ()) { view.onExitPaneExpansion = nil; view.finishTextEditing(); view.removeObservers() }
}

/// Editing tools own object gestures. In selection mode, the unedited PDF
/// surface keeps PDFKit's native text selection, links, menus and drag behavior.
final class MacPDFEditingView: PDFView, NSTextViewDelegate {
    weak var editor: MacPDFEditorState?
    weak var liveSurface: MacPDFLiveSurface?
    weak var freeNotes: PDFNoteWorkspaceState?
    private var placingDocument = false
    var onExitPaneExpansion: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var historyKeyMonitor: Any?
    private var start: CGPoint?, dragPage: PDFPage?
    private var stickerTap: (id: UUID, origin: CGPoint)?
    private var straightInk = false
    private var beforeDrag: [MacPDFObject] = [], samples: [MacPDFPoint] = []
    // Live transforms stay in AppKit. Publish one document edit on mouse-up,
    // instead of invalidating the entire SwiftUI workspace for every property.
    private var transformPreview: [MacPDFObject]?
    var renderingObjects: [MacPDFObject] { transformPreview ?? editor?.objects ?? [] }
    private var draft: MacPDFObject?, resizeHandle: Int?
    struct ConnectionHandle { let anchor: MacPDFPoint; let center: CGPoint; let direction: CGVector }
    private struct ConnectionDrag {
        let source: UUID, page: Int, anchor: MacPDFPoint, style: MacPDFStyle
        var end: CGPoint
        var target: UUID?
        var targetAnchor = MacPDFPoint(CGPoint(x: 0, y: 0.5))
    }
    private var connectionDrag: ConnectionDrag?
    private struct RouteDrag {
        let id: UUID, page: Int, mouseOrigin: CGPoint, controlOrigin: CGPoint
        let before: [MacPDFObject]
    }
    private var routeDrag: RouteDrag?
    private var connectionGlyphsPath: CGPath?
    private var connectionTargetPath: CGPath?
    var connectionTargetID: UUID? { connectionDrag?.target }
    var hasConnectionPreview: Bool { connectionDrag != nil }
    var connectionPreviewObject: MacPDFObject? {
        guard let drag = connectionDrag, let target = drag.target else { return nil }
        var object = MacPDFObject(page: drag.page, kind: .connector, bounds: .zero, style: drag.style, sourceID: drag.source, targetID: target)
        object.sourceAnchor = drag.anchor; object.targetAnchor = drag.targetAnchor
        return object
    }
    var connectorRouteHandle: CGPoint? {
        guard let editor, !editor.isTextEditing, editor.selection.count == 1,
              let object = renderingObjects.first(where: { editor.selection.contains($0.id) }), object.kind == .connector,
              let p = MacPDFObjectRenderer.connectorControlPoint(object, objects: renderingObjects), let page = document?.page(at: object.page) else { return nil }
        return convert(p, from: page)
    }
    private var rotating = false, moving = false, activeTool = MacPDFTool.view
    private var activeNeonType = MacPDFNeonType.line
    private var panStart: CGPoint?, panOrigin: CGPoint?, commandStart: (CGFloat, CGFloat)?
    private var commandHeld = false
    private var nativePDFGesture = false
    private var textView: NSTextView?, editingTextID: UUID?
    private var textBeforeEditing: [MacPDFObject] = [], editingTextScale: CGFloat = 1
    private var textEditingBaseBounds: CGRect?
    private var sizingTextEditor = false
    private var initialFitPending = true, mouseTracking: NSTrackingArea?
    private let interactionLayer = CAShapeLayer()
    private let selectionLayer = CAShapeLayer()
    private let selectionHandlesLayer = CAShapeLayer()
    private let findLayer = CAShapeLayer()
    private let drawingOverlay = MacPDFDrawingOverlay()
    private lazy var deleteSelectionIcon = makeSelectionIcon(.delete)
    private lazy var rotateSelectionIcon = makeSelectionIcon(.rotate)
    private var lastMousePoint: CGPoint?
    var activeTextView: NSTextView? { textView }
    var editingObjectID: UUID? { editingTextID }
    var drawingDraft: MacPDFObject? { draft }
    override var document: PDFDocument? {
        get { liveSurface == nil ? super.document : editor?.document }
        set { if liveSurface == nil { super.document = newValue } }
    }
    override var currentPage: PDFPage? { liveSurface == nil ? super.currentPage : editor?.document.page(at: 0) }
    override var visiblePages: [PDFPage] { liveSurface == nil ? super.visiblePages : currentPage.map { [$0] } ?? [] }
    override var scaleFactor: CGFloat {
        get { liveSurface?.viewport.map { CGFloat($0.scale) } ?? super.scaleFactor }
        set {
            if let liveSurface, let viewport = liveSurface.viewport { liveSurface.zoom(to: newValue / viewport.pageZoom) }
            else { super.scaleFactor = newValue }
        }
    }
    override var isOpaque: Bool { liveSurface == nil && super.isOpaque }
    override func draw(_ dirtyRect: NSRect) {
        if liveSurface == nil { super.draw(dirtyRect) }
    }
    override func page(for point: CGPoint, nearest: Bool) -> PDFPage? {
        guard liveSurface != nil else { return super.page(for: point, nearest: nearest) }
        return nearest || bounds.contains(point) ? currentPage : nil
    }
    override func convert(_ point: CGPoint, to page: PDFPage) -> CGPoint {
        liveSurface?.pagePoint(point, in: bounds, flipped: isFlipped) ?? super.convert(point, to: page)
    }
    override func convert(_ point: CGPoint, from page: PDFPage) -> CGPoint {
        liveSurface?.localPoint(point, in: bounds, flipped: isFlipped) ?? super.convert(point, from: page)
    }
    override func convert(_ rect: CGRect, to page: PDFPage) -> CGRect {
        guard liveSurface != nil else { return super.convert(rect, to: page) }
        return Self.convertedRect(rect) { convert($0, to: page) }
    }
    override func convert(_ rect: CGRect, from page: PDFPage) -> CGRect {
        guard liveSurface != nil else { return super.convert(rect, from: page) }
        return Self.convertedRect(rect) { convert($0, from: page) }
    }
    override func go(to rect: CGRect, on page: PDFPage) {
        guard let liveSurface else { super.go(to: rect, on: page); return }
        let target = convert(rect, from: page)
        liveSurface.scroll(x: target.midX - bounds.midX, y: isFlipped ? target.midY - bounds.midY : bounds.midY - target.midY)
    }
    private static func convertedRect(_ rect: CGRect, point: (CGPoint) -> CGPoint) -> CGRect {
        let a = point(CGPoint(x: rect.minX, y: rect.minY)), b = point(CGPoint(x: rect.maxX, y: rect.maxY))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y).standardized
    }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, bounds.contains(convert(point, from: superview)) else { return nil }
        if liveSurface?.editsSource == true, editor?.tool == .view, freeNotes?.documentTool != true { return nil }
        if !commandHeld, let textView {
            let local = textView.convert(point, from: superview)
            if textView.bounds.contains(local) { return textView }
        }
        let local = convert(point, from: superview)
        // Keep left-button dispatch on this view (including the first click in
        // an inactive window). mouseDown/Dragged/Up explicitly hand native
        // gestures to PDFView; right-click retains PDFKit's native menus.
        if NSApp.currentEvent?.type == .rightMouseDown, routesNativePDFInteraction(at: local) { return super.hitTest(point) }
        return self
    }
    func routesNativePDFInteraction(at point: CGPoint) -> Bool {
        guard liveSurface == nil, editor?.tool == .select, !commandHeld, commandStart == nil,
              start == nil, routeDrag == nil, connectionDrag == nil, panStart == nil,
              let editor else { return false }
        if let handle = connectorRouteHandle, hypot(handle.x - point.x, handle.y - point.y) <= 12 { return false }
        if connectionHandles.contains(where: { hypot($0.center.x - point.x, $0.center.y - point.y) <= 13 }) { return false }
        if let actions = selectionActionFrames, actions.delete.contains(point) || actions.rotate.contains(point) { return false }
        guard let page = page(for: point, nearest: false), let document else { return true }
        let p = convert(point, to: page)
        if hit(p, page: document.index(for: page)) != nil { return false }
        if editor.selected?.page == document.index(for: page), let rect = selectionBounds() {
            let scale = max(scaleFactor, 0.1)
            if Self.resizeHandles(for: rect, image: selectedResizeImage).contains(where: { hypot($0.x - p.x, $0.y - p.y) < 10 / scale }) { return false }
            if editor.selection.count > 1 && rect.contains(p) { return false }
        }
        return true
    }
    override func updateTrackingAreas() {
        if let mouseTracking { removeTrackingArea(mouseTracking) }
        mouseTracking = NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(mouseTracking!); super.updateTrackingAreas()
    }
    var editingCursor: NSCursor {
        if commandHeld { return commandStart == nil ? .openHand : .closedHand }
        if panStart != nil { return .closedHand }
        if editor?.tool == .select { return .arrow }
        return editor?.tool == .view ? .openHand : .crosshair
    }
    private func updateCommandModifier(_ flags: NSEvent.ModifierFlags) {
        let pressed = flags.contains(.command)
        guard commandHeld != pressed else { return }
        commandHeld = pressed
        window?.invalidateCursorRects(for: self)
        updateInteractionOverlay()
    }
    private func updateHoveredCursor(at location: CGPoint? = nil) {
        guard let window, window.isKeyWindow, let content = window.contentView else { return }
        let point = location ?? window.mouseLocationOutsideOfEventStream
        guard content.hitTest(content.convert(point, from: nil)) === self else { return }
        editingCursor.set()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: editingCursor) }
    override func cursorUpdate(with event: NSEvent) {
        // Cursor-update events can carry stale modifier flags. Modifier/key
        // and pointer events own the temporary mode; cursor refreshes only draw it.
        editingCursor.set()
    }
    override func flagsChanged(with event: NSEvent) {
        updateCommandModifier(event.modifierFlags); updateHoveredCursor()
        super.flagsChanged(with: event)
    }
    private func hideLivePDFScrollView() {
        // In live mode WebKit draws the source and owns scrolling. PDFKit's
        // internal scroll view can still have an opaque backing layer even
        // when PDFView.backgroundColor is clear.
        for case let scrollView as NSScrollView in subviews where !scrollView.isHidden {
            scrollView.isHidden = true
        }
    }
    override func layout() {
        if liveSurface != nil {
            hideLivePDFScrollView()
            updateInteractionOverlay()
            return
        }
        super.layout(); updateInteractionOverlay()
        guard initialFitPending, bounds.width > 20, bounds.height > 20, document != nil else { return }
        initialFitPending = false
        DispatchQueue.main.async { [weak self] in
            guard let self, self.autoScales else { return }
            let fit = self.scaleFactorForSizeToFit
            if fit.isFinite && fit > 0 { self.scaleFactor = min(10, max(0.1, fit)) }
        }
    }
    static func corners(_ r: CGRect) -> [CGPoint] { [.init(x: r.minX, y: r.minY), .init(x: r.maxX, y: r.minY), .init(x: r.maxX, y: r.maxY), .init(x: r.minX, y: r.maxY)] }
    static func handles(_ r: CGRect) -> [CGPoint] {
        [.init(x: r.minX, y: r.minY), .init(x: r.midX, y: r.minY), .init(x: r.maxX, y: r.minY), .init(x: r.maxX, y: r.midY), .init(x: r.maxX, y: r.maxY), .init(x: r.midX, y: r.maxY), .init(x: r.minX, y: r.maxY), .init(x: r.minX, y: r.midY)]
    }
    private var selectedResizeImage: MacPDFObject? {
        guard let editor, editor.selection.count == 1, let id = editor.selection.first else { return nil }
        return renderingObjects.first { $0.id == id && $0.kind == .image }
    }

    private static func resizeHandles(for rect: CGRect, image: MacPDFObject?) -> [CGPoint] {
        guard let image else { return handles(rect) }
        return Self.handles(CGRect(x: 0, y: 0, width: 1, height: 1)).map {
            MacPDFObjectRenderer.anchor(image, MacPDFPoint($0))
        }
    }

    func installObservers() {
        if liveSurface != nil { hideLivePDFScrollView() }
        if historyKeyMonitor == nil {
            // App menus/WKWebView can consume key equivalents before PDFView
            // receives them. Intercept only while this canvas owns focus;
            // native text editors, other panes and windows keep their shortcuts.
            historyKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    if event.type == .flagsChanged {
                        if let self, let window = self.window, window.isKeyWindow, event.window === window {
                            self.updateCommandModifier(event.modifierFlags); self.updateHoveredCursor()
                            if let editor = self.editor, self.draft?.kind == .ink, self.samples.count > 1 {
                                self.straightInk = event.modifierFlags.contains(.shift)
                                self.updateInkDraft(editor, page: editor.currentPage)
                            }
                        }
                        return false
                    }
                    if let self, self.editor?.find.handleKey(event, canvas: self) == true { return true }
                    guard let self, let window = self.window, window.isKeyWindow,
                          event.window === window, window.firstResponder === self,
                          !self.isHiddenOrHasHiddenAncestor,
                          let redo = self.historyShortcut(event), let editor = self.editor else { return false }
                    redo ? editor.redo() : editor.undo()
                    return true
                }
                return handled ? nil : event
            }
        }
        drawingOverlay.canvas = self; drawingOverlay.frame = bounds; drawingOverlay.autoresizingMask = [.width, .height]
        drawingOverlay.wantsLayer = true; addSubview(drawingOverlay, positioned: .above, relativeTo: nil)
        wantsLayer = true; interactionLayer.fillColor = NSColor.clear.cgColor; interactionLayer.strokeColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor; interactionLayer.lineWidth = 0.75
        interactionLayer.zPosition = 10000; layer?.addSublayer(interactionLayer)
        selectionLayer.fillColor = NSColor.clear.cgColor; selectionLayer.strokeColor = NSColor.systemBlue.withAlphaComponent(0.75).cgColor
        selectionLayer.lineWidth = 0.75; selectionLayer.lineDashPattern = [3, 3]; selectionLayer.zPosition = 10000; layer?.addSublayer(selectionLayer)
        selectionHandlesLayer.fillColor = NSColor.windowBackgroundColor.withAlphaComponent(0.95).cgColor
        selectionHandlesLayer.strokeColor = selectionLayer.strokeColor; selectionHandlesLayer.lineWidth = 0.75
        selectionHandlesLayer.zPosition = 10001; layer?.addSublayer(selectionHandlesLayer)
        findLayer.fillColor = NSColor.systemYellow.withAlphaComponent(0.16).cgColor
        findLayer.strokeColor = NSColor.systemOrange.cgColor; findLayer.lineWidth = 2
        findLayer.zPosition = 9999; layer?.addSublayer(findLayer)
        let viewportEvents: [Notification.Name] = liveSurface == nil
            ? [.PDFViewPageChanged, .PDFViewScaleChanged, NSView.boundsDidChangeNotification] : []
        for name in viewportEvents {
            let observed: Any? = name == NSView.boundsDidChangeNotification ? documentView?.enclosingScrollView?.contentView : self
            documentView?.enclosingScrollView?.contentView.postsBoundsChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(forName: name, object: observed, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self, let editor = self.editor else { return }
                    if let page = self.currentPage, let doc = self.document, editor.currentPage != doc.index(for: page) {
                        self.finishTextEditing(); editor.selection = []; editor.menuVisible = false; editor.currentPage = doc.index(for: page)
                    }
                    editor.zoom = Int((self.scaleFactor * 100).rounded())
                    if name == NSView.boundsDidChangeNotification,
                       let clip = self.documentView?.enclosingScrollView?.contentView,
                       notification.object as? NSClipView === clip {
                        self.freeNotes?.viewportChanged()
                    }
                    if notification.name == .PDFViewScaleChanged { self.finishTextEditing(); self.refreshAnnotations() }
                    else { self.updateInteractionOverlay() }
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, notification.object as? NSWindow === self.window else { return }
                self.commandStart = nil; self.updateCommandModifier([])
            }
        })
    }
    func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if let historyKeyMonitor { NSEvent.removeMonitor(historyKeyMonitor); self.historyKeyMonitor = nil }
        commandStart = nil; commandHeld = false
    }
    func visibleInsertion() -> (Int, CGRect) {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        guard let document, let page = page(for: center, nearest: true) ?? currentPage else { return (0, .zero) }
        let visible = convert(bounds, to: page).intersection(page.bounds(for: .cropBox))
        return (document.index(for: page), visible.isNull || visible.isEmpty ? page.bounds(for: .cropBox) : visible)
    }
    func refreshAnnotations(pageOnly: Bool = false) {
        if drawingOverlay.superview == nil {
            drawingOverlay.canvas = self; drawingOverlay.frame = bounds; drawingOverlay.autoresizingMask = [.width, .height]; addSubview(drawingOverlay, positioned: .above, relativeTo: nil)
        }
        drawingOverlay.frame = bounds; drawingOverlay.needsDisplay = true
        if !pageOnly { needsDisplay = true }; updateInteractionOverlay()
    }
    func renderedEditsImage() -> NSBitmapImageRep? {
        guard let bitmap = drawingOverlay.bitmapImageRepForCachingDisplay(in: drawingOverlay.bounds) else { return nil }
        drawingOverlay.cacheDisplay(in: drawingOverlay.bounds, to: bitmap); return bitmap
    }
    func selectionBounds(in objects: [MacPDFObject]? = nil) -> CGRect? {
        guard let editor else { return nil }
        let picked = (objects ?? renderingObjects).filter { editor.selection.contains($0.id) && $0.kind != .connector }
        guard !picked.isEmpty else { return nil }
        return picked.reduce(CGRect.null) { rect, object in
            if object.kind == .ink { return rect.union(object.bounds) }
            return MacPDFObjectRenderer.corners(object).reduce(rect) { $0.union(CGRect(origin: $1, size: CGSize(width: 0.01, height: 0.01))) }
        }
    }
    private func makeSelectionIcon(_ action: MacPDFSelectionAction) -> NSImageView {
        let view = NSImageView()
        view.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        view.contentTintColor = .secondaryLabelColor
        view.imageScaling = .scaleNone
        view.isHidden = true
        drawingOverlay.addSubview(view)
        return view
    }

    var selectionActionFrames: (delete: CGRect, rotate: CGRect, page: PDFPage)? {
        guard let editor, !editor.isTextEditing, !editor.presentation, !commandHeld,
              editor.connectorEnabled || [.select, .text, .image, .shape, .lasso].contains(editor.tool),
              let rect = selectionBounds(), let page = document?.page(at: editor.selected?.page ?? editor.currentPage) else { return nil }
        let viewRect = convert(rect, from: page).standardized.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        let object = isFlipped ? viewRect
            : CGRect(x: viewRect.minX, y: bounds.height - viewRect.maxY, width: viewRect.width, height: viewRect.height)
        guard let actions = MacPDFMenuLayout.cornerControls(object: object, viewport: bounds.size) else { return nil }

        func canvasFrame(_ frame: CGRect) -> CGRect {
            CGRect(x: bounds.minX + frame.minX, y: bounds.minY + (isFlipped ? frame.minY : bounds.height - frame.maxY),
                   width: frame.width, height: frame.height)
        }
        return (canvasFrame(actions.delete), canvasFrame(actions.rotate), page)
    }

    func updateInteractionOverlay() {
        guard let editor else { return }
        drawingOverlay.frame = bounds; drawingOverlay.needsDisplay = true
        synchronizeTextLayout()
        let path = CGMutablePath(), selectionPath = CGMutablePath(), handlesPath = CGMutablePath()
        if !commandHeld, editor.tool == .eraser, editor.optionsTool == .eraser || lastMousePoint != nil {
            let p = lastMousePoint ?? CGPoint(x: bounds.midX, y: bounds.midY), size = editor.eraserSize
            path.addEllipse(in: CGRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size))
        }
        if activeTool == .lasso, !moving, start != nil, let page = dragPage, let first = samples.first {
            path.move(to: convert(first.cgPoint, from: page)); samples.dropFirst().forEach { path.addLine(to: convert($0.cgPoint, from: page)) }
        }
        if !editor.isTextEditing, let rect = selectionBounds(), let page = document?.page(at: editor.selected?.page ?? editor.currentPage) {
            let image = selectedResizeImage
            let handles = Self.resizeHandles(for: rect, image: image)
            if var outline = image {
                let padding = 3 / max(scaleFactor, 0.1)
                outline.bounds = outline.bounds.insetBy(dx: -padding, dy: -padding)
                selectionPath.addLines(between: MacPDFObjectRenderer.corners(outline).map { convert($0, from: page) })
                selectionPath.closeSubpath()
            } else {
                selectionPath.addRect(convert(rect, from: page).standardized.insetBy(dx: -3, dy: -3))
            }
            for handle in handles { let p = convert(handle, from: page); handlesPath.addRect(CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)) }
        }
        let actions = selectionActionFrames
        deleteSelectionIcon.isHidden = actions == nil
        rotateSelectionIcon.isHidden = actions == nil
        if let actions {
            deleteSelectionIcon.frame = drawingOverlay.convert(actions.delete, from: self)
            rotateSelectionIcon.frame = drawingOverlay.convert(actions.rotate, from: self)
        }
        CATransaction.begin(); CATransaction.setDisableActions(true); interactionLayer.frame = bounds; interactionLayer.path = path; CATransaction.commit()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        selectionLayer.frame = bounds; selectionLayer.path = selectionPath
        selectionHandlesLayer.frame = bounds; selectionHandlesLayer.path = handlesPath
        CATransaction.commit()
        CATransaction.begin(); CATransaction.setDisableActions(true); findLayer.frame = bounds
        if let object = editor.find.currentObject, let page = document?.page(at: object.page) {
            let rect = MacPDFObjectRenderer.corners(object).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: CGSize(width: 0.01, height: 0.01))) }
            findLayer.path = CGPath(rect: convert(rect, from: page).standardized.insetBy(dx: -3, dy: -3), transform: nil)
        } else { findLayer.path = nil }
        CATransaction.commit()
        updateConnectionOverlay()
        if !moving, routeDrag == nil, let object = editor.selected, let page = document?.page(at: object.page) {
            let objectBounds = object.kind == .connector ? (MacPDFObjectRenderer.connectorPath(object, objects: editor.objects)?.boundingBoxOfPath ?? object.bounds) : object.bounds
            var rect = convert(selectionBounds() ?? objectBounds, from: page).standardized
            // A straight connector can have zero area. Give its menu a visible anchor in view points.
            if rect.isEmpty && !rect.isNull {
                rect = rect.insetBy(dx: rect.width == 0 ? -1 : 0, dy: rect.height == 0 ? -1 : 0)
            }
            let swiftRect = isFlipped ? rect : CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
            if editor.selectionViewRect != swiftRect { DispatchQueue.main.async { [weak editor] in if editor?.selectionViewRect != swiftRect { editor?.selectionViewRect = swiftRect } } }
        }
    }
    override func mouseMoved(with event: NSEvent) {
        updateCommandModifier(event.modifierFlags); updateHoveredCursor(at: event.locationInWindow)
        guard editor?.tool == .eraser else { return }
        lastMousePoint = convert(event.locationInWindow, from: nil); updateInteractionOverlay()
    }
    private func location(_ event: NSEvent) -> (PDFPage, CGPoint)? {
        let point = convert(event.locationInWindow, from: nil)
        guard let page = page(for: point, nearest: false) else { return nil }
        return (page, convert(point, to: page))
    }
    private func hit(_ point: CGPoint, page: Int) -> MacPDFObject? {
        guard let editor else { return nil }
        return editor.pageObjects(page).reversed().first { object in
            if object.kind == .connector, let path = MacPDFObjectRenderer.connectorPath(object, objects: editor.objects) { return path.copy(strokingWithWidth: max(10 / scaleFactor, object.style.width + 6), lineCap: .round, lineJoin: .round, miterLimit: 10).contains(point) }
            if object.kind == .ink {
                let path = CGMutablePath(); if let first = object.points.first { path.move(to: first.cgPoint); object.points.dropFirst().forEach { path.addLine(to: $0.cgPoint) } }
                return path.copy(strokingWithWidth: max(10 / scaleFactor, object.style.width + 6), lineCap: .round, lineJoin: .round, miterLimit: 10).contains(point)
            }
            let x = point.x - object.bounds.midX, y = point.y - object.bounds.midY
            let p = CGPoint(x: object.bounds.midX + x * cos(-object.rotation) - y * sin(-object.rotation), y: object.bounds.midY + x * sin(-object.rotation) + y * cos(-object.rotation))
            return object.bounds.insetBy(dx: -4 / scaleFactor, dy: -4 / scaleFactor).contains(p)
        }
    }
    static let connectionAnchors = [CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)]
    private func isConnectable(_ object: MacPDFObject) -> Bool { [.shape, .text, .image].contains(object.kind) && !object.isTransient }
    var connectionHandles: [ConnectionHandle] {
        guard let editor, editor.connectorEnabled, !editor.isTextEditing, editor.selection.count == 1,
              let object = renderingObjects.first(where: { editor.selection.contains($0.id) }), isConnectable(object), let page = document?.page(at: object.page) else { return [] }
        let center = convert(CGPoint(x: object.bounds.midX, y: object.bounds.midY), from: page)
        return Self.connectionAnchors.map { anchor in
            let p = convert(MacPDFObjectRenderer.anchor(object, MacPDFPoint(anchor)), from: page)
            let length = max(0.001, hypot(p.x - center.x, p.y - center.y))
            let direction = CGVector(dx: (p.x - center.x) / length, dy: (p.y - center.y) / length)
            return ConnectionHandle(anchor: MacPDFPoint(anchor), center: CGPoint(x: p.x + direction.dx * 40, y: p.y + direction.dy * 40), direction: direction)
        }
    }
    private func updateConnectionOverlay() {
        let glyphs = CGMutablePath(), targetPath = CGMutablePath()
        for handle in connectionHandles {
            let p = handle.center, d = handle.direction
            let tip = CGPoint(x: p.x + d.dx * 6, y: p.y + d.dy * 6)
            glyphs.move(to: tip)
            glyphs.addLine(to: CGPoint(x: p.x - d.dx * 5 - d.dy * 5, y: p.y - d.dy * 5 + d.dx * 5))
            glyphs.addLine(to: CGPoint(x: p.x - d.dx * 5 + d.dy * 5, y: p.y - d.dy * 5 - d.dx * 5)); glyphs.closeSubpath()
        }
        if let drag = connectionDrag, let editor, let page = document?.page(at: drag.page) {
            if let target = editor.objects.first(where: { $0.id == drag.target }) {
                let corners = MacPDFObjectRenderer.corners(target).map { convert($0, from: page) }
                if let first = corners.first { targetPath.move(to: first); corners.dropFirst().forEach { targetPath.addLine(to: $0) }; targetPath.closeSubpath() }
            }
        }
        connectionGlyphsPath = glyphs
        connectionTargetPath = targetPath
        drawingOverlay.needsDisplay = true
    }
    // Draw through the same native overlay as editable objects, above PDFKit's
    // page layers, so the handles/hover feedback remain visible at every zoom.
    func drawConnectionOverlay(in context: CGContext) {
        context.saveGState(); defer { context.restoreGState() }
        context.setStrokeColor(NSColor.systemBlue.cgColor); context.setLineWidth(2); context.setLineJoin(.round); context.setLineCap(.round)
        if let path = connectionTargetPath, !path.isEmpty {
            context.saveGState()
            context.setFillColor(NSColor.systemBlue.withAlphaComponent(0.15).cgColor)
            context.setShadow(offset: .zero, blur: 6, color: NSColor.systemBlue.withAlphaComponent(0.65).cgColor)
            context.addPath(path); context.drawPath(using: .fillStroke); context.restoreGState()
        }
        if let drag = connectionDrag, let editor, let source = editor.objects.first(where: { $0.id == drag.source }), let page = document?.page(at: drag.page) {
            // Shared PDF-coordinate renderer keeps preview width, color and
            // filled head identical to the committed connection at every zoom.
            let origin = convert(CGPoint.zero, from: page), x = convert(CGPoint(x: 1, y: 0), from: page), y = convert(CGPoint(x: 0, y: 1), from: page)
            context.saveGState()
            context.concatenate(CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y, c: y.x - origin.x, d: y.y - origin.y, tx: origin.x, ty: origin.y))
            if let preview = connectionPreviewObject { MacPDFObjectRenderer.drawConnector(preview, objects: editor.objects, context: context) }
            else { MacPDFObjectRenderer.drawConnection(from: MacPDFObjectRenderer.anchor(source, drag.anchor), to: drag.end, style: drag.style, context: context) }
            context.restoreGState()
        }
        if let path = connectionGlyphsPath { context.setFillColor(NSColor.secondaryLabelColor.cgColor); context.addPath(path); context.fillPath() }
        if let p = connectorRouteHandle, let color = editor?.selected?.style.stroke.color {
            let circle = CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)
            context.setLineWidth(2); context.setStrokeColor(NSColor.white.cgColor)
            context.setFillColor(color.withAlphaComponent(1).cgColor)
            context.fillEllipse(in: circle); context.strokeEllipse(in: circle)
        }
    }
    private func updateRouteDrag(_ event: NSEvent) {
        guard let drag = routeDrag, let editor, let page = document?.page(at: drag.page),
              let index = editor.objects.firstIndex(where: { $0.id == drag.id }),
              let (a, b) = MacPDFObjectRenderer.endpoints(editor.objects[index], objects: editor.objects) else { return }
        let mouse = convert(convert(event.locationInWindow, from: nil), to: page), box = page.bounds(for: .cropBox)
        let point = CGPoint(x: min(box.maxX, max(box.minX, drag.controlOrigin.x + mouse.x - drag.mouseOrigin.x)),
                            y: min(box.maxY, max(box.minY, drag.controlOrigin.y + mouse.y - drag.mouseOrigin.y)))
        var preview = editor.objects
        preview[index].connectorOffset = MacPDFPoint(CGPoint(x: point.x - (a.x + b.x) / 2, y: point.y - (a.y + b.y) / 2))
        transformPreview = preview
        refreshAnnotations(pageOnly: true)
    }
    private func updateConnectionDrag(_ event: NSEvent) {
        guard var drag = connectionDrag, let editor, let page = document?.page(at: drag.page) else { return }
        let viewPoint = convert(event.locationInWindow, from: nil), point = convert(viewPoint, to: page)
        drag.end = point; drag.target = nil
        if bounds.contains(viewPoint), self.page(for: viewPoint, nearest: false) === page,
           let target = editor.pageObjects(drag.page).reversed().first(where: { $0.id != drag.source && isConnectable($0) && objectContains($0, point: point) }) {
            let anchor = Self.connectionAnchors.min { lhs, rhs in
                let a = MacPDFObjectRenderer.anchor(target, MacPDFPoint(lhs)), b = MacPDFObjectRenderer.anchor(target, MacPDFPoint(rhs))
                return hypot(a.x - point.x, a.y - point.y) < hypot(b.x - point.x, b.y - point.y)
            }!
            drag.target = target.id; drag.targetAnchor = MacPDFPoint(anchor)
            drag.end = MacPDFObjectRenderer.anchor(target, drag.targetAnchor)
        }
        connectionDrag = drag; updateConnectionOverlay()
    }
    private func objectContains(_ object: MacPDFObject, point: CGPoint) -> Bool {
        let dx = point.x - object.bounds.midX, dy = point.y - object.bounds.midY
        let local = CGPoint(x: object.bounds.midX + dx * cos(-object.rotation) - dy * sin(-object.rotation), y: object.bounds.midY + dx * sin(-object.rotation) + dy * cos(-object.rotation))
        return object.bounds.contains(local)
    }
    func cancelGesture() {
        nativePDFGesture = false
        stickerTap = nil; transformPreview = nil; routeDrag = nil; draft = nil; start = nil; dragPage = nil; samples = []; moving = false; rotating = false; resizeHandle = nil; connectionDrag = nil; panStart = nil; panOrigin = nil; commandStart = nil; refreshAnnotations()
    }
    func clearNeonDraft() {
        guard draft?.kind == .ink, draft?.isTransient == true else { return }
        draft = nil; start = nil; dragPage = nil; samples = []; beforeDrag = []
        refreshAnnotations()
    }
    override func mouseDown(with event: NSEvent) {
        stickerTap = nil
        straightInk = event.modifierFlags.contains(.shift)
        guard let editor else { super.mouseDown(with: event); return }
        if editor.optionsTool != nil { editor.optionsTool = nil }
        nativePDFGesture = false
        updateCommandModifier(event.modifierFlags)
        if commandHeld {
            finishTextEditing(); window?.makeFirstResponder(self); cancelGesture()
            let scale = liveSurface.map { CGFloat($0.requestedZoom * ($0.viewport?.pageZoom ?? 1)) } ?? scaleFactor
            commandStart = (event.locationInWindow.x, scale); editingCursor.set()
            return
        }
        let viewPoint = convert(event.locationInWindow, from: nil)
        if [.view, .select, .sticker].contains(editor.tool), !editor.connectorEnabled,
           event.modifierFlags.intersection([.shift, .option]).isEmpty,
           let (page, point) = location(event), let document,
           let picked = hit(point, page: document.index(for: page)), picked.stickerVisible != nil {
            stickerTap = (picked.id, viewPoint)
        }
        if freeNotes?.placeDocument(at: viewPoint) == true
            || ([MacPDFTool.view, .select].contains(editor.tool)
                && freeNotes?.openDocumentMarker(at: viewPoint) == true) {
            placingDocument = true
            return
        }
        if !event.modifierFlags.contains(.option), routesNativePDFInteraction(at: convert(event.locationInWindow, from: nil)) {
            finishTextEditing(); editor.selection = []; editor.menuVisible = false
            refreshAnnotations(); nativePDFGesture = true
            super.mouseDown(with: event)
            return
        }
        clearSelection()
        finishTextEditing(); window?.makeFirstResponder(self); activeTool = editor.tool; editor.menuVisible = false
        activeNeonType = editor.neonType
        if editor.tool == .view || event.modifierFlags.contains(.option) {
            // Let the hand tool drag the document even when it starts over an annotation.
            panStart = viewPoint
            panOrigin = documentView?.enclosingScrollView?.contentView.bounds.origin
            NSCursor.closedHand.set()
            return
        }
        if let handle = connectorRouteHandle,
           hypot(handle.x - viewPoint.x, handle.y - viewPoint.y) <= 12,
           let object = editor.selected, let control = MacPDFObjectRenderer.connectorControlPoint(object, objects: editor.objects), let page = document?.page(at: object.page) {
            routeDrag = RouteDrag(id: object.id, page: object.page, mouseOrigin: convert(viewPoint, to: page), controlOrigin: control, before: editor.objects)
            return
        }
        if let source = editor.selected,
           let handle = connectionHandles.first(where: { hypot($0.center.x - viewPoint.x, $0.center.y - viewPoint.y) <= 13 }) {
            connectionDrag = ConnectionDrag(source: source.id, page: source.page, anchor: handle.anchor, style: editor.connectionStyle, end: MacPDFObjectRenderer.anchor(source, handle.anchor))
            updateConnectionOverlay(); return
        }
        if let actions = selectionActionFrames {
            if actions.delete.contains(viewPoint) {
                start = nil
                editor.deleteSelected()
                return
            }
            if actions.rotate.contains(viewPoint) {
                start = convert(viewPoint, to: actions.page)
                dragPage = actions.page
                beforeDrag = editor.objects
                resizeHandle = nil
                rotating = true
                moving = true
                return
            }
        }
        let pickedLocation = location(event)
        let connectionPick = editor.connectorEnabled && pickedLocation.map { page, point in hit(point, page: document?.index(for: page) ?? -1) != nil } == true
        guard let (page, point) = pickedLocation, let document else { editor.selection = []; return }
        editor.currentPage = document.index(for: page); start = point; dragPage = page; beforeDrag = editor.objects
        resizeHandle = nil; rotating = false; moving = false; samples = [MacPDFPoint(point, pressure: pressure(event))]
        if editor.connectorEnabled || [.select, .text, .image, .shape, .lasso].contains(activeTool), let rect = selectionBounds(), editor.selected?.page == editor.currentPage {
            let scale = max(scaleFactor, 0.1)
            resizeHandle = Self.resizeHandles(for: rect, image: selectedResizeImage).firstIndex { hypot($0.x - point.x, $0.y - point.y) < 10 / scale }
            if resizeHandle != nil || (editor.selection.count > 1 && rect.contains(point)) { moving = true; return }
        }
        if activeTool == .lasso && !connectionPick { editor.selection = []; updateInteractionOverlay(); return }
        if connectionPick || [.select, .text, .image, .shape].contains(activeTool) {
            if let picked = hit(point, page: editor.currentPage) {
                if event.modifierFlags.contains(.shift) { if editor.selection.contains(picked.id) { editor.selection.remove(picked.id) } else { editor.selection.insert(picked.id) } }
                else if !editor.selection.contains(picked.id) { editor.selection = [picked.id] }
                moving = true
                if event.clickCount == 2, picked.kind == .text { editor.selectObjects([picked.id], showMenu: false); beginTextEditing(picked); start = nil }
                if event.clickCount == 2, let data = picked.attachmentPDF { editor.onOpenAttachment?(data, picked.attachmentName ?? "첨부 PDF"); start = nil }
            } else { editor.selection = [] }
            refreshAnnotations(); return
        }
        if activeTool == .eraser { erase(at: point, page: editor.currentPage) }
        else if [.pen, .highlighter, .sticker, .neon].contains(activeTool) { editor.selection = []; updateInkDraft(editor, page: editor.currentPage) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let tap = stickerTap {
            let here = convert(event.locationInWindow, from: nil)
            if hypot(here.x - tap.origin.x, here.y - tap.origin.y) < 4 { return }
            stickerTap = nil
        }
        if placingDocument { return }
        if nativePDFGesture { super.mouseDragged(with: event); return }
        if let (x, scale) = commandStart {
            updateCommandModifier(event.modifierFlags)
            // Keep ownership until mouse-up, even if Command is released, so
            // a zoom gesture can never fall through into ink/shape editing.
            guard commandHeld else { editingCursor.set(); return }
            if liveSurface == nil { autoScales = false }
            scaleFactor = min(10, max(0.1, scale * CGFloat(pow(2, Double((event.locationInWindow.x - x) / 240)))))
            editingCursor.set(); return
        }
        if routeDrag != nil { updateRouteDrag(event); return }
        if connectionDrag != nil { updateConnectionDrag(event); return }
        if let liveSurface, let initial = panStart {
            let p = convert(event.locationInWindow, from: nil)
            liveSurface.scroll(x: initial.x - p.x, y: isFlipped ? initial.y - p.y : p.y - initial.y)
            panStart = p
            return
        }
        if let origin = panOrigin, let initial = panStart, let scroll = documentView?.enclosingScrollView {
            let p = convert(event.locationInWindow, from: nil)
            let proposed = CGPoint(x: origin.x - (p.x - initial.x), y: origin.y - (p.y - initial.y) * (scroll.contentView.isFlipped == isFlipped ? 1 : -1))
            scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(CGRect(origin: proposed, size: scroll.contentView.bounds.size)).origin); scroll.reflectScrolledClipView(scroll.contentView); updateInteractionOverlay(); return
        }
        guard let editor, let start, let page = dragPage else { return }
        lastMousePoint = convert(event.locationInWindow, from: nil)
        let point = convert(convert(event.locationInWindow, from: nil), to: page); if editor.menuVisible { editor.menuVisible = false }
        if moving { transformSelection(to: point, from: start); refreshAnnotations(pageOnly: true); return }
        if activeTool == .neon, activeNeonType != .line {
            samples = [samples.first ?? MacPDFPoint(start), MacPDFPoint(point, pressure: pressure(event))]
        } else if [.pen, .highlighter, .sticker, .neon].contains(activeTool) {
            straightInk = event.modifierFlags.contains(.shift)
            MacPDFPoint.appendInterpolated(MacPDFPoint(point, pressure: pressure(event)), to: &samples)
        } else { samples.append(MacPDFPoint(point, pressure: pressure(event))) }
        switch activeTool {
        case .pen, .highlighter, .sticker, .neon: updateInkDraft(editor, page: editor.currentPage)
        case .shape: draft = MacPDFObject(page: editor.currentPage, kind: .shape, bounds: CGRect(x: start.x, y: start.y, width: point.x - start.x, height: point.y - start.y).standardized, style: editor.style, shape: editor.shape); refreshAnnotations(pageOnly: true)
        case .eraser: erase(at: point, page: editor.currentPage)
        case .lasso: updateInteractionOverlay()
        default: break
        }
    }
    private var moveStep: CGFloat {
        let value = UserDefaults.standard.integer(forKey: "nf.markup.moveStep")
        return (1...20).contains(value) ? CGFloat(value) : 2
    }

    private var guidesEnabled: Bool {
        UserDefaults.standard.object(forKey: "nf.markup.guides") as? Bool ?? true
    }

    var guideBounds: CGRect? {
        guard guidesEnabled else { return nil }
        if moving && resizeHandle == nil && !rotating && transformPreview != nil { return selectionBounds() }
        if draft?.kind == .shape { return draft?.bounds }
        return nil
    }

    private func transformSelection(to point: CGPoint, from start: CGPoint) {
        guard let editor, let rect = selectionBounds(in: beforeDrag) else { return }
        guard point != start else { transformPreview = nil; return }
        let originals = beforeDrag.filter { editor.selection.contains($0.id) }
        let single = originals.count == 1 ? originals.first : nil
        let image = single?.kind == .image ? single : nil
        let transformBounds = image?.bounds ?? (rotating ? single?.bounds : nil) ?? rect
        let center = CGPoint(x: transformBounds.midX, y: transformBounds.midY)
        var sx = 1.0, sy = 1.0, angle = 0.0, delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
        if rotating {
            let originalAngle = single?.rotation ?? 0
            let dragAngle = atan2(point.y - center.y, point.x - center.x) - atan2(start.y - center.y, start.x - center.x)
            angle = PDFImageAppearance.snappedRotation(originalAngle + dragAngle) - originalAngle
            delta = .zero
        } else if let handle = resizeHandle {
            let handles = Self.handles(transformBounds)
            let fixed = handles[(handle + 4) % 8], initial = handles[handle]
            let rotation = image?.rotation ?? 0
            let localDrag = delta.applying(CGAffineTransform(rotationAngle: -rotation))
            let width = initial.x - fixed.x, height = initial.y - fixed.y
            if handle.isMultiple(of: 2), originals.contains(where: { $0.kind == .image }) {
                // Project the pointer onto the original diagonal, keeping the opposite corner fixed.
                let scale = 1 + (localDrag.x * width + localDrag.y * height) / (width * width + height * height)
                sx = max(0.08, scale)
                sy = sx
            } else {
                sx = width == 0 ? 1 : max(0.08, 1 + localDrag.x / width)
                sy = height == 0 ? 1 : max(0.08, 1 + localDrag.y / height)
            }
            delta = CGPoint(x: (center.x - fixed.x) * (sx - 1), y: (center.y - fixed.y) * (sy - 1))
                .applying(CGAffineTransform(rotationAngle: rotation))
        }
        if liveSurface != nil && !rotating && resizeHandle == nil {
            let step = moveStep
            delta = CGPoint(x: (delta.x / step).rounded() * step, y: (delta.y / step).rounded() * step)
            if delta == .zero { transformPreview = nil; return }
            // Keep keyboard nudges exact. Drag from the original bounds so leaving a guide releases it.
            if moving, guidesEnabled, let viewport = liveSurface?.viewport {
                let correction = MarkupAlignment.offset(rect.offsetBy(dx: delta.x, dy: delta.y),
                    targets: MarkupAlignment.targets(beforeDrag, excluding: editor.selection), scale: CGFloat(viewport.scale))
                delta.x += correction.x
                delta.y += correction.y
            }
        }
        func transformed(_ p: CGPoint) -> CGPoint {
            let x = (p.x - center.x) * sx, y = (p.y - center.y) * sy
            return CGPoint(x: center.x + x * cos(angle) - y * sin(angle) + delta.x, y: center.y + x * sin(angle) + y * cos(angle) + delta.y)
        }
        var preview = beforeDrag
        for i in preview.indices where editor.selection.contains(preview[i].id) {
            let original = beforeDrag[i]; guard original.kind != .connector else { continue }
            let p = transformed(CGPoint(x: original.bounds.midX, y: original.bounds.midY))
            preview[i].bounds = CGRect(x: p.x - original.bounds.width * sx / 2, y: p.y - original.bounds.height * sy / 2, width: original.bounds.width * sx, height: original.bounds.height * sy)
            preview[i].points = original.points.map { MacPDFPoint(transformed($0.cgPoint), pressure: $0.pressure) }
            if original.kind == .ink { preview[i].style.width *= min(sx, sy) } else { preview[i].rotation += angle }
            if original.kind == .text, editor.selection.count > 1, resizeHandle != nil {
                let factor = min(sx, sy); preview[i].style.fontSize = original.style.fontSize * factor
                let text = scaledText(MacPDFTextFormatting.attributed(original), scale: factor)
                preview[i].textRTF = text.rtf(from: NSRange(location: 0, length: text.length), documentAttributes: [:])
            }
        }
        transformPreview = preview
    }
    override func mouseUp(with event: NSEvent) {
        if placingDocument { placingDocument = false; return }
        if nativePDFGesture { nativePDFGesture = false; super.mouseUp(with: event); return }
        if commandStart != nil {
            commandStart = nil; updateCommandModifier(event.modifierFlags); editingCursor.set(); return
        }
        if let drag = routeDrag, let editor {
            // A click without a drag must not create a bend/undo entry.
            let original = drag.before.first(where: { $0.id == drag.id })
            let edited = renderingObjects.first(where: { $0.id == drag.id })
            if original != edited {
                updateRouteDrag(event)
                if let preview = transformPreview, let object = preview.first(where: { $0.id == drag.id }), let index = editor.objects.firstIndex(where: { $0.id == drag.id }) { editor.objects[index] = object }
                transformPreview = nil; editor.commitObjects(from: drag.before)
            }
            transformPreview = nil; routeDrag = nil; editor.menuVisible = true; refreshAnnotations(); return
        }
        if connectionDrag != nil {
            updateConnectionDrag(event)
            if let drag = connectionDrag, let editor, editor.connectorEnabled,
               let target = drag.target, let page = document?.page(at: drag.page),
               editor.objects.contains(where: { $0.id == drag.source && $0.page == drag.page }) {
                var object = MacPDFObject(page: drag.page, kind: .connector, bounds: page.bounds(for: .cropBox), style: drag.style, sourceID: drag.source, targetID: target)
                object.sourceAnchor = drag.anchor; object.targetAnchor = drag.targetAnchor
                editor.add(object); editor.selectObjects([object.id], showMenu: true)
            }
            connectionDrag = nil; refreshAnnotations(); return
        }
        if let tap = stickerTap, let editor, panStart != nil || start != nil {
            stickerTap = nil
            cancelGesture()
            editor.selection = []; editor.menuVisible = false
            editor.toggleSticker(tap.id); editingCursor.set()
            return
        }
        if panStart != nil { panStart = nil; panOrigin = nil; updateCommandModifier(event.modifierFlags); editingCursor.set(); return }
        guard let editor, start != nil else { return }
        if draft?.kind == .ink, let page = dragPage, event.modifierFlags.contains(.shift),
           activeTool != .neon || activeNeonType == .line {
            straightInk = true
            let end = convert(convert(event.locationInWindow, from: nil), to: page)
            samples.append(MacPDFPoint(end, pressure: samples.last?.pressure ?? 1))
            updateInkDraft(editor, page: editor.currentPage)
        }
        if let draft, [.pen, .highlighter, .sticker, .neon, .shape].contains(activeTool) {
            self.draft = nil
            if draft.kind == .ink || (draft.bounds.width > 4 && draft.bounds.height > 4) {
                editor.add(draft)
                if draft.kind == .shape { editor.selectObjects([draft.id], showMenu: true) } else { editor.selection = [] }
            }
        }
        if activeTool == .lasso, !moving {
            let path = CGMutablePath(); if let first = samples.first { path.move(to: first.cgPoint); samples.dropFirst().forEach { path.addLine(to: $0.cgPoint) }; path.closeSubpath() }
            editor.selection = Set(editor.pageObjects(editor.currentPage).filter { object in
                guard !object.isTransient, object.kind != .connector else { return false }
                if object.kind == .ink { return object.points.contains { path.contains($0.cgPoint) } }
                return path.contains(CGPoint(x: object.bounds.midX, y: object.bounds.midY)) || MacPDFObjectRenderer.corners(object).contains { path.contains($0) }
            }.map(\.id)); editor.menuVisible = !editor.selection.isEmpty
        }
        if moving {
            if let initial = start, let page = dragPage { transformSelection(to: convert(convert(event.locationInWindow, from: nil), to: page), from: initial) }
            if let preview = transformPreview {
                let changed = Dictionary(uniqueKeysWithValues: preview.filter { editor.selection.contains($0.id) }.map { ($0.id, $0) })
                editor.objects = editor.objects.map { changed[$0.id] ?? $0 }; transformPreview = nil
            }
        }
        if moving || activeTool == .eraser { editor.commitObjects(from: beforeDrag) }
        if moving, !editor.selection.isEmpty {
            if activeTool == .lasso { editor.menuVisible = true } else { editor.selectObjects(editor.selection, showMenu: true) }
        }
        draft = nil; start = nil; dragPage = nil; samples = []; moving = false; rotating = false; resizeHandle = nil; refreshAnnotations()
    }
    private func pressure(_ event: NSEvent) -> Double { event.pressure > 0 ? Double(event.pressure) : 1 }
    private func updateInkDraft(_ editor: MacPDFEditorState, page: Int) {
        var style = editor.style
        if activeTool == .highlighter { style.width = max(12, style.width); style.stroke.a = 0.28; style.pressure = false }
        if activeTool == .sticker {
            style.width = min(80, max(12, style.width)); style.stroke.a = 1
            style.pressure = false; style.dashed = false; style.roundCap = false
        }
        var points = samples
        if straightInk, let first = samples.first, let last = samples.last, samples.count > 1 {
            points = [first, last]
        }
        if activeTool == .neon, activeNeonType == .box, let first = samples.first, let last = samples.last {
            let rect = CGRect(x: first.x, y: first.y, width: last.x - first.x, height: last.y - first.y).standardized
            points = (Self.corners(rect) + [CGPoint(x: rect.minX, y: rect.minY)]).map { MacPDFPoint($0) }
        }
        let padding = activeTool == .neon ? max(style.width * 6, activeNeonType == .arrow ? 12 : 0) : style.width
        let box = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1.cgPoint, size: CGSize(width: 0.1, height: 0.1))) }.insetBy(dx: -padding, dy: -padding)
        draft = MacPDFObject(page: page, kind: .ink, bounds: box, style: style, points: points, stickerVisible: activeTool == .sticker ? true : nil, isTransient: activeTool == .neon, neonType: activeTool == .neon ? activeNeonType : nil); refreshAnnotations(pageOnly: true)
    }
    private func erase(at point: CGPoint, page: Int) {
        guard let editor else { return }
        let radius = editor.eraserSize / max(scaleFactor, 0.1) / 2
        var result: [MacPDFObject] = [], removed: Set<UUID> = []
        for object in editor.objects {
            guard object.page == page else { result.append(object); continue }
            if object.kind == .ink {
                var fragments: [[MacPDFPoint]] = [], fragment: [MacPDFPoint] = [], touched = false
                for sample in object.points {
                    if hypot(sample.x - point.x, sample.y - point.y) <= radius + object.style.width / 2 { touched = true; if !fragment.isEmpty { fragments.append(fragment); fragment = [] } }
                    else { fragment.append(sample) }
                }
                if !fragment.isEmpty { fragments.append(fragment) }
                if touched { for points in fragments { var copy = object; copy.id = UUID(); copy.points = points; copy.bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1.cgPoint, size: CGSize(width: 1, height: 1))) }; result.append(copy) } }
                else { result.append(object) }
            } else if hit(point, page: page)?.id == object.id { removed.insert(object.id) }
            else { result.append(object) }
        }
        editor.objects = result.filter { !removed.contains($0.id) && $0.sourceID.map(removed.contains) != true && $0.targetID.map(removed.contains) != true }; refreshAnnotations(pageOnly: true)
    }
    func beginTextEditing(_ object: MacPDFObject, beforeInsertion: [MacPDFObject]? = nil) {
        guard let page = document?.page(at: object.page) else { return }
        finishTextEditing(); editingTextID = object.id; textBeforeEditing = beforeInsertion ?? editor?.objects ?? []; editingTextScale = max(scaleFactor, 0.1)
        textEditingBaseBounds = object.bounds
        let view = MacPDFTextInput(frame: convert(object.bounds, from: page)); view.isRichText = true; view.isEditable = true; view.isSelectable = true; view.allowsUndo = true
        view.drawsBackground = false; view.isVerticallyResizable = false; view.isHorizontallyResizable = false
        view.textContainer?.lineFragmentPadding = 0; view.textContainer?.widthTracksTextView = true; view.textContainer?.heightTracksTextView = false
        view.boxStyle = object.style; view.pdfScale = editingTextScale
        view.textStorage?.setAttributedString(scaledText(MacPDFTextFormatting.attributed(object), scale: editingTextScale))
        view.delegate = self; addSubview(view); textView = view; editor?.isTextEditing = true; editor?.menuVisible = false
        refreshAnnotations(); window?.makeFirstResponder(view); view.selectAll(nil)
    }
    func finishTextEditing() {
        guard let id = editingTextID, let view = textView, let editor else { return }
        synchronizeTextLayout()
        let normalized = scaledText(view.attributedString(), scale: 1 / editingTextScale)
        let rtf = normalized.rtf(from: NSRange(location: 0, length: normalized.length), documentAttributes: [:])
        editingTextID = nil; textView = nil; textEditingBaseBounds = nil; view.delegate = nil; view.removeFromSuperview(); editor.isTextEditing = false
        if let index = editor.objects.firstIndex(where: { $0.id == id }) {
            let isNew = !textBeforeEditing.contains { $0.id == id }
            if isNew && normalized.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                editor.objects.remove(at: index)
                editor.selectObjects([], showMenu: false)
            } else {
                editor.objects[index].text = normalized.string
                editor.objects[index].textRTF = rtf
            }
        }
        editor.commitObjects(from: textBeforeEditing); textBeforeEditing = []; refreshAnnotations()
    }
    func textDidChange(_ notification: Notification) {
        guard let view = textView, notification.object as AnyObject? === view else { return }
        synchronizeTextLayout(); updateInteractionOverlay()
    }
    private func synchronizeTextLayout() {
        guard !sizingTextEditor, let view = textView, let id = editingTextID, let editor,
              let index = editor.objects.firstIndex(where: { $0.id == id }), let minimum = textEditingBaseBounds,
              let page = document?.page(at: editor.objects[index].page) else { return }
        sizingTextEditor = true; defer { sizingTextEditor = false }
        let style = editor.objects[index].style, text = scaledText(view.attributedString(), scale: 1 / editingTextScale)
        let fitted = MacPDFTextLayout.fittedBounds(text, minimum: minimum, style: style, page: page.bounds(for: .cropBox))
        if editor.objects[index].bounds != fitted { editor.objects[index].bounds = fitted }
        let inset = MacPDFTextLayout.inset(style) * editingTextScale
        let insets = CGSize(width: inset, height: inset), frame = convert(fitted, from: page)
        if view.textContainerInset != insets { view.textContainerInset = insets }
        if view.frame != frame { view.frame = frame }
        let containerSize = CGSize(width: max(1, view.bounds.width - inset * 2), height: 1e7)
        if view.textContainer?.containerSize != containerSize { view.textContainer?.containerSize = containerSize }
        if let input = view as? MacPDFTextInput, input.boxStyle != style || input.pdfScale != editingTextScale { input.boxStyle = style; input.pdfScale = editingTextScale; input.needsDisplay = true }
        if MacPDFTextLayout.requiredHeight(text, width: fitted.width, style: style) > fitted.height + 0.5 {
            editor.status = "문구가 한 페이지보다 큽니다. 글자 크기를 줄이거나 텍스트 박스를 나눠 주세요."
        }
        drawingOverlay.needsDisplay = true
    }
    private func scaledText(_ text: NSAttributedString, scale: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: text)
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in if let font = value as? NSFont { result.addAttribute(.font, value: NSFontManager.shared.convert(font, toSize: font.pointSize * scale), range: range) } }
        return result
    }
    func restoreTextFocus() { if let textView { window?.makeFirstResponder(textView) } }
    func applyTextFormat(field: String, style: MacPDFStyle) {
        guard let view = textView else { return }
        let selected = view.selectedRange(), text = view.attributedString()
        let boxField = ["fill", "textBorder", "width", "dashed", "textCornerRadius"].contains(field)
        if !boxField, selected.length > 0 { replaceEditorText(MacPDFTextFormatting.apply(field: field, style: style, to: text, range: selected, scale: editingTextScale), selection: selected) }
        else if !boxField {
            let sample = NSAttributedString(string: " ", attributes: view.typingAttributes)
            view.typingAttributes = MacPDFTextFormatting.apply(field: field, style: style, to: sample, range: NSRange(location: 0, length: 1), scale: editingTextScale).attributes(at: 0, effectiveRange: nil)
        }
        if let id = editingTextID, let editor, let index = editor.objects.firstIndex(where: { $0.id == id }) { editor.objects[index].style = style }
        synchronizeTextLayout(); updateInteractionOverlay(); restoreTextFocus()
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        guard let view = textView, notification.object as AnyObject? === view, let editor else { return }
        let range = view.selectedRange(), text = view.attributedString()
        let attributes = range.location < text.length ? text.attributes(at: range.location, effectiveRange: nil) : view.typingAttributes
        var style = editor.style
        if let font = attributes[.font] as? NSFont {
            style.fontName = font.fontName; style.fontSize = font.pointSize / editingTextScale
            let traits = NSFontManager.shared.traits(of: font); style.bold = traits.contains(.boldFontMask); style.italic = traits.contains(.italicFontMask)
        }
        if let color = attributes[.foregroundColor] as? NSColor { style.stroke = .init(color) }
        style.underline = (attributes[.underlineStyle] as? NSNumber)?.intValue != nil && (attributes[.underlineStyle] as? NSNumber)?.intValue != 0
        style.strike = (attributes[.strikethroughStyle] as? NSNumber)?.intValue != nil && (attributes[.strikethroughStyle] as? NSNumber)?.intValue != 0
        if editor.style != style { editor.style = style }
    }
    private func replaceEditorText(_ text: NSAttributedString, selection: NSRange) {
        guard let view = textView else { return }
        let before = NSAttributedString(attributedString: view.attributedString()), priorSelection = view.selectedRange()
        view.undoManager?.registerUndo(withTarget: self) { target in MainActor.assumeIsolated { target.replaceEditorText(before, selection: priorSelection) } }
        view.textStorage?.setAttributedString(text); view.setSelectedRange(selection); view.didChangeText()
    }
    func textUndo(redo: Bool) { if redo { textView?.undoManager?.redo() } else { textView?.undoManager?.undo() }; synchronizeTextLayout(); updateInteractionOverlay(); restoreTextFocus() }
    func showFontPicker() {
        guard let view = textView else { return }
        NSFontManager.shared.target = self
        let range = view.selectedRange(), text = view.attributedString()
        let font = range.location < text.length ? text.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont : view.typingAttributes[.font] as? NSFont
        NSFontManager.shared.setSelectedFont(font ?? .systemFont(ofSize: 18 * editingTextScale), isMultiple: false); NSFontManager.shared.orderFrontFontPanel(self)
    }
    @objc func changeFont(_ sender: Any?) {
        guard let view = textView, let editor else { return }
        let sample = (view.typingAttributes[.font] as? NSFont) ?? .systemFont(ofSize: editor.style.fontSize * editingTextScale)
        let font = NSFontManager.shared.convert(sample)
        var style = editor.style; style.fontName = font.fontName; style.fontSize = font.pointSize / editingTextScale
        editor.setStyle(style, field: "fontName"); editor.setStyle(style, field: "fontSize")
    }
    func toggleTextLink() {
        guard let editor, let object = editor.selected, object.kind == .text else { return }
        if object.link != nil { if let index = editor.objects.firstIndex(where: { $0.id == object.id }) { editor.objects[index].link = nil }; return }
        let range = textView?.selectedRange() ?? NSRange(location: 0, length: 0), text = textView?.string ?? object.text
        let candidate = range.length > 0 && NSMaxRange(range) <= (text as NSString).length ? (text as NSString).substring(with: range) : text
        guard let url = URL(string: candidate.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { editor.error = "연결할 http 또는 https URL 문구를 선택해 주세요."; return }
        if let index = editor.objects.firstIndex(where: { $0.id == object.id }) { editor.objects[index].link = url.absoluteString }
        var style = editor.style; style.stroke = .init(.systemBlue); style.underline = true
        editor.setStyle(style, field: "stroke"); editor.setStyle(style, field: "underline")
    }
    override func scrollWheel(with event: NSEvent) {
        if let liveSurface {
            let multiplier = event.hasPreciseScrollingDeltas ? 1.0 : 16.0
            liveSurface.scroll(x: -event.scrollingDeltaX * multiplier, y: -event.scrollingDeltaY * multiplier)
            return
        }
        documentView?.enclosingScrollView?.scrollWheel(with: event)
        updateInteractionOverlay()
    }
    override func magnify(with event: NSEvent) {
        finishTextEditing()
        if let liveSurface {
            liveSurface.zoom(by: 1 + event.magnification)
            return
        }
        autoScales = false
        scaleFactor = min(10, max(0.1, scaleFactor * (1 + event.magnification)))
        updateInteractionOverlay()
    }
    private func historyShortcut(_ event: NSEvent) -> Bool? {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), !flags.contains(.control), !flags.contains(.option) else { return nil }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        // Korean input sources can report "ㅋ" instead of "z" even for ⌘Z.
        // Keep character-based equivalents for alternate Latin layouts, and
        // use the physical Z key only when the input source emits non-ASCII.
        let nonLatinZ = event.keyCode == 6 && key.unicodeScalars.contains { !$0.isASCII }
        guard key == "z" || nonLatinZ else { return nil }
        return flags.contains(.shift)
    }
    override func keyDown(with event: NSEvent) {
        if editor?.find.handleKey(event, canvas: self) == true { return }
        guard let editor else { super.keyDown(with: event); return }
        if routeDrag != nil, event.keyCode == 53 { cancelGesture(); return }
        if let redo = historyShortcut(event) { redo ? editor.redo() : editor.undo(); return }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.modifierFlags.contains(.command) {
            switch key {
            case "c": copy(nil)
            case "x": copy(nil); if !editor.selection.isEmpty { editor.deleteSelected() }
            case "v": editor.paste()
            case "d": editor.duplicateSelected()
            case "a": selectAll(nil)
            default: super.keyDown(with: event)
            }; return
        }
        if liveSurface != nil, !editor.selection.isEmpty, !editor.isTextEditing,
           !moving, !rotating, let direction = [123: CGPoint(x: -1, y: 0), 124: CGPoint(x: 1, y: 0),
               125: CGPoint(x: 0, y: -1), 126: CGPoint(x: 0, y: 1)][Int(event.keyCode)] {
            beforeDrag = editor.objects
            transformSelection(to: CGPoint(x: direction.x * moveStep, y: direction.y * moveStep), from: .zero)
            if let preview = transformPreview {
                editor.objects = preview
                transformPreview = nil
                editor.commitObjects(from: beforeDrag)
                refreshAnnotations()
            }
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { editor.deleteSelected(); return }
        if event.keyCode == 53 {
            if freeNotes?.showsDocumentOptions == true {
                freeNotes?.showsDocumentOptions = false
                return
            }
            if freeNotes?.documentTool == true {
                freeNotes?.documentTool = false
                return
            }
            if editor.optionsTool != nil && !editor.paletteDetached && !editor.alwaysShowPalette {
                editor.optionsTool = nil
                return
            }
            cancelGesture(); editor.selection = []; editor.menuVisible = false; editor.optionsTool = nil; editor.tool = .view
            finishTextEditing(); refreshAnnotations()
            if let exit = onExitPaneExpansion { DispatchQueue.main.async(execute: exit) }
            return
        }
        super.keyDown(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if editor?.find.handleKey(event, canvas: self) == true { return true }
        if window?.firstResponder === self, let redo = historyShortcut(event), let editor {
            redo ? editor.redo() : editor.undo(); return true
        }
        guard window?.firstResponder === self, event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(), ["z", "c", "x", "v", "d", "a"].contains(key) else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event); return true
    }
    override func copy(_ sender: Any?) { if let editor, !editor.selection.isEmpty { editor.copySelected() } else { super.copy(sender) } }
    override func selectAll(_ sender: Any?) {
        guard let editor else { super.selectAll(sender); return }
        if editor.tool == .select && editor.selection.isEmpty { super.selectAll(sender) }
        else {
            clearSelection()
            editor.selection = Set(editor.pageObjects(editor.currentPage).filter { !$0.isTransient }.map(\.id))
            editor.menuVisible = !editor.selection.isEmpty; refreshAnnotations()
        }
    }
}
