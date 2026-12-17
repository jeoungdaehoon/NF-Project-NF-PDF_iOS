import AppKit
import PDFKit

enum MarkupAlignment {
    static func targets(_ objects: [MacPDFObject], excluding selection: Set<UUID>) -> [CGRect] {
        objects.compactMap { object in
            guard !selection.contains(object.id), object.kind != .connector, !object.isTransient else { return nil }
            if object.kind == .ink { return object.bounds }
            return MacPDFObjectRenderer.corners(object).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        }
    }

    static func offset(_ rect: CGRect, targets: [CGRect], scale: CGFloat) -> CGPoint {
        let radius = 4 / max(0.01, scale)
        var dx = CGFloat.infinity, dy = CGFloat.infinity
        for b in targets {
            for x in [rect.minX, rect.midX, rect.maxX] {
                for goal in [b.minX, b.midX, b.maxX] where abs(goal - x) < abs(dx) { dx = goal - x }
            }
            for y in [rect.minY, rect.midY, rect.maxY] {
                for goal in [b.minY, b.midY, b.maxY] where abs(goal - y) < abs(dy) { dy = goal - y }
            }
        }
        if abs(dx) > radius { dx = 0 }
        let moved = rect.offsetBy(dx: dx, dy: 0)
        var above = CGFloat.infinity, below = CGFloat.infinity
        for b in targets where b.maxX >= moved.minX && b.minX <= moved.maxX {
            if b.minY >= moved.maxY { above = min(above, b.minY - moved.maxY) }
            if b.maxY <= moved.minY { below = min(below, moved.minY - b.maxY) }
        }
        let center = (above - below) / 2
        if abs(center) < abs(dy) { dy = center }
        return CGPoint(x: dx, y: abs(dy) <= radius ? dy : 0)
    }
}

/// PDFKit renders the original document. This transparent AppKit view renders
/// editable objects without mutating PDFKit annotation caches on every drag.
final class MacPDFDrawingOverlay: NSView {
    weak var canvas: MacPDFEditingView?
    override var isOpaque: Bool { false }
    override var isFlipped: Bool { canvas?.isFlipped ?? false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        guard let canvas, let editor = canvas.editor, let document = canvas.document, let context = NSGraphicsContext.current?.cgContext else { return }
        // AppKit clears the transparent backing surface. Clearing this context
        // ourselves also erases the underlying PDF during view-tree snapshots.
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index), canvas.convert(page.bounds(for: .cropBox), from: page).intersects(canvas.bounds) else { continue }
            let origin = canvas.convert(CGPoint.zero, from: page), x = canvas.convert(CGPoint(x: 1, y: 0), from: page), y = canvas.convert(CGPoint(x: 0, y: 1), from: page)
            context.saveGState()
            context.concatenate(CGAffineTransform(a: x.x - origin.x, b: x.y - origin.y, c: y.x - origin.x, d: y.y - origin.y, tx: origin.x, ty: origin.y))
            context.clip(to: page.bounds(for: .cropBox))
            let objects = canvas.renderingObjects
            for object in objects where object.page == index && object.id != canvas.editingObjectID { MacPDFObjectRenderer.draw(object, objects: objects, context: context) }
            if let draft = canvas.drawingDraft, draft.page == index { MacPDFObjectRenderer.draw(draft, objects: editor.objects, context: context) }
            context.restoreGState()
        }
        canvas.drawConnectionOverlay(in: context)
        if let viewport = canvas.liveSurface?.viewport, let rect = canvas.guideBounds {
            drawGuides(rect, canvas: canvas, viewport: viewport, context: context)
        }
    }

    private func drawGuides(_ rect: CGRect, canvas: MacPDFEditingView, viewport: LiveDetailPDF.NativeViewport, context: CGContext) {
        guard let editor = canvas.editor else { return }
        let scale = CGFloat(viewport.scale)
        let sx = CGFloat(viewport.scrollX), sy = CGFloat(viewport.scrollY)
        let width = bounds.width, height = bounds.height
        context.saveGState()
        defer { context.restoreGState() }
        if !isFlipped { context.translateBy(x: 0, y: height); context.scaleBy(x: 1, y: -1) }
        func line(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat, _ color: NSColor) {
            context.setStrokeColor(color.cgColor)
            context.setLineWidth(color == .white ? 1 : 0.5)
            context.move(to: CGPoint(x: x, y: y))
            context.addLine(to: CGPoint(x: u, y: v))
            context.strokePath()
        }
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ color: NSColor) {
            let point = CGPoint(x: x, y: isFlipped ? y : height - y - 12)
            context.saveGState()
            if !isFlipped { context.translateBy(x: 0, y: height); context.scaleBy(x: 1, y: -1) }
            (text as NSString).draw(at: point, withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: color, .backgroundColor: NSColor.black.withAlphaComponent(0.8)])
            context.restoreGState()
        }
        let x = rect.minX * scale - sx, y = -rect.maxY * scale - sy
        let accent = NSColor.systemCyan, match = NSColor.systemPink
        line(x, 0, x, height, accent)
        line(0, y, width, y, accent)
        var above: CGFloat?, below: CGFloat?
        var horizontal = Set<CGFloat>(), vertical = Set<CGFloat>()
        for b in MarkupAlignment.targets(canvas.renderingObjects, excluding: editor.selection) {
            for a in [rect.minY, rect.midY, rect.maxY] where [b.minY, b.midY, b.maxY].contains(where: { abs($0 - a) < 0.51 }) {
                horizontal.insert(a)
            }
            for a in [rect.minX, rect.midX, rect.maxX] where [b.minX, b.midX, b.maxX].contains(where: { abs($0 - a) < 0.51 }) {
                vertical.insert(a)
            }
            guard b.maxX >= rect.minX, b.minX <= rect.maxX else { continue }
            if b.minY >= rect.maxY { above = min(above ?? .infinity, b.minY - rect.maxY) }
            if b.maxY <= rect.minY { below = min(below ?? .infinity, rect.minY - b.maxY) }
        }
        for a in horizontal { line(0, -a * scale - sy, width, -a * scale - sy, match) }
        for a in vertical { line(a * scale - sx, 0, a * scale - sx, height, match) }
        if let a = above, let b = below, abs(a - b) < 0.51 {
            let mid = rect.midX * scale - sx, bottom = -rect.minY * scale - sy
            for (start, end) in [(y - a * scale, y), (bottom, bottom + b * scale)] {
                line(mid, start, mid, end, match)
                for edge in [start,end] { line(mid - 5, edge, mid + 5, edge, match) }
                label("\(Int(a.rounded())) px", mid + 6, (start + end) / 2 - 6, match)
            }
        }
        context.setFillColor(NSColor.black.withAlphaComponent(0.75).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: 20))
        context.fill(CGRect(x: 0, y: 20, width: 34, height: height))
        let interval: CGFloat = scale >= 1 ? 10 : scale >= 0.5 ? 20 : scale >= 0.2 ? 50 : 100
        for horizontal in [true, false] {
            let offset = horizontal ? sx : sy, end = horizontal ? width : height
            let first = Int(ceil(offset / scale / interval))
            for i in first...max(first, Int(ceil((offset + end) / scale / interval))) {
                let p = CGFloat(i) * interval * scale - offset, major = i % 5 == 0
                if horizontal { line(p, major ? 12 : 16, p, 20, .white) }
                else { line(major ? 26 : 30, p, 34, p, .white) }
                if major { label(String(Int(CGFloat(i) * interval)), horizontal ? p + 2 : 1, horizontal ? 0 : p + 1, .white) }
            }
        }
        label("\(Int(rect.minX.rounded())) px", max(35, min(x, width - 55)), 2, accent)
        label("\(Int(-rect.maxY.rounded())) px", 2, max(21, min(y, height - 14)), accent)
    }
}
