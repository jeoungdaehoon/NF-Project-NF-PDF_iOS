import AppKit
import Combine
import PDFKit
import SwiftUI

/// The document body stays in WebKit. The PDF editor receives a scrollable
/// coordinate space and owns the same objects, gestures and settings as a PDF file.
@MainActor
final class MacPDFLiveSurface: ObservableObject {
    private(set) var viewport: LiveDetailPDF.NativeViewport?
    @Published private(set) var frame: CGRect?
    @Published private(set) var editor: MacPDFEditorState?
    let zoomPercent = CurrentValueSubject<Int, Never>(100)
    @Published var editsSource = false
    weak var bridge: LiveDetailPDF?
    var flushEditor: (() async -> Bool)?
    private var edits: AnyCancellable?
    private var lastExtent: CGSize?
    private var extentUpdateScheduled = false

    private static func restore(directory: URL, legacy: Data) throws -> MacPDFEditorState {
        let document = PDFDocument()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: -1, width: 1, height: 1), for: .mediaBox)
        document.insert(page, at: 0)
        let state = MacPDFEditorState(document: document, identifier: directory.lastPathComponent,
                                      fileName: "상세페이지 주석", directory: directory, guardsArchiveRevision: true)
        if !FileManager.default.fileExists(atPath: directory.appendingPathComponent("edits.plist").path) {
            state.objects = try LegacyLivePDFAnnotations.read(legacy)
        }
        if state.error != nil { throw CocoaError(.fileReadCorruptFile) }
        return state
    }

    // Only portable fields leave the device. Preserve the full native archive
    // (including rich text and original image data) for unchanged objects.
    static func syncData(directory: URL, legacy: Data) throws -> Data {
        let state = try restore(directory: directory, legacy: legacy)
        var value = try legacyDictionary(legacy)
        var items = (value["annotations"] as? [[String: Any]] ?? []).filter {
            ["link", "document"].contains($0["kind"] as? String ?? "")
        }
        func hex(_ c: MacPDFRGBA) -> String {
            let rgb = [c.r, c.g, c.b].map { Int((min(1,max(0,$0))*255).rounded()) }
            return String(format:"#%02x%02x%02x",rgb[0],rgb[1],rgb[2])
        }
        for o in state.objects where !o.isTransient {
            let b = o.bounds, s = o.style
            var item: [String:Any] = ["id":o.id.uuidString.lowercased(), "kind":o.kind.rawValue,
                "x":b.minX, "y": -b.maxY, "w":b.width, "h":b.height, "width":s.width,
                "color":hex(s.stroke), "rotation": -o.rotation * 180 / Double.pi, "round":s.roundCap]
            item["markupLayer"] = o.markupLayer?.rawValue
            if let link = o.link, link.hasPrefix("https://") || link.hasPrefix("http://") { item["href"] = link }
            switch o.kind {
            case .ink:
                item["kind"] = o.stickerVisible != nil ? "sticker" : s.stroke.a < 0.6 ? "highlighter" : "pen"
                item["points"] = o.points.map { [$0.x, -$0.y] }
                item["stickerVisible"] = o.stickerVisible
                item["roundness"] = s.stickerRoundness
                item["pattern"] = s.stickerPattern?.rawValue
            case .shape:
                let names = ["roundedRectangle":"rounded","circle":"ellipse","rightArrow":"arrow"]
                item["shape"] = names[o.shape.rawValue] ?? o.shape.rawValue
                item["fill"] = s.fill.a > 0
                item["background"] = hex(s.fill)
                item["opacity"] = s.fill.a
            case .text:
                item["text"] = o.text
                item["fontSize"] = s.fontSize
            case .image:
                guard let data = o.imageData, let bitmap = NSBitmapImageRep(data:data),
                      let png = bitmap.representation(using:.png,properties:[:]) else { throw CocoaError(.fileReadCorruptFile) }
                item["image"] = "data:image/png;base64," + png.base64EncodedString()
                item["flipped"] = o.flipped
            case .connector:
                item["source"] = o.sourceID?.uuidString.lowercased()
                item["target"] = o.targetID?.uuidString.lowercased()
            }
            items.append(item)
        }
        value["annotations"] = items
        return try JSONSerialization.data(withJSONObject:value)
    }

    private static func legacyDictionary(_ data: Data) throws -> [String:Any] {
        if data.isEmpty { return ["annotations":[]] }
        let value = try JSONSerialization.jsonObject(with:data)
        return value as? [String:Any] ?? ["annotations":value]
    }

    static func applySync(directory: URL, legacy: Data, response: Data) throws -> Data {
        let state = try restore(directory:directory,legacy:legacy)
        var result = try legacyDictionary(response)
        let keep = Set(result.removeValue(forKey:"keep") as? [String] ?? [])
        result.removeValue(forKey:"token")
        let items = result["annotations"] as? [[String:Any]] ?? []
        let links = items.filter { ["document","link"].contains($0["kind"] as? String ?? "") }
        let old = Dictionary(state.objects.map { ($0.id,$0) }, uniquingKeysWith: { first, _ in first })
        let merged = try LegacyLivePDFAnnotations.read(response).map { o in
            keep.contains(o.id.uuidString.lowercased()) ? (old[o.id] ?? o) : o
        }
        guard merged.count + links.count == items.count else { throw CocoaError(.fileReadCorruptFile) }
        if state.objects != merged {
            let archive = directory.appendingPathComponent("edits.plist")
            let backup = directory.appendingPathComponent("before-sync.plist")
            if FileManager.default.fileExists(atPath:archive.path) && !FileManager.default.fileExists(atPath:backup.path) {
                try FileManager.default.copyItem(at:archive,to:backup)
            }
            state.objects = merged
            guard state.persist() else { throw CocoaError(.fileWriteUnknown) }
        }
        result["annotations"] = links
        return try JSONSerialization.data(withJSONObject:result)
    }
    // Live PDF coordinates have a top-left origin and negative y below the origin.
    static func backgroundTiles(directory: URL, legacy: Data) throws -> [[String: Any]] {
        let state = try restore(directory: directory, legacy: legacy)
        let all = state.objects.filter { !$0.isTransient && $0.page == 0 }
        var tiles: [[String: Any]] = []
        var total = 0
        for layer in [MacPDFObject.MarkupLayer.back, .front] {
            let objects = all.filter { $0.markupLayer == layer }
            try appendTiles(objects.filter { $0.stickerVisible == nil }, layer: layer, all: all, tiles: &tiles, total: &total)
            for tape in objects {
                guard let visible = tape.stickerVisible, !tape.points.isEmpty else { continue }
                let color = tape.style.stroke
                let bytes = [color.r, color.g, color.b].map { Int((min(1, max(0, $0)) * 255).rounded()) }
                let stroke = String(format: "#%02x%02x%02x", bytes[0], bytes[1], bytes[2])
                let points = tape.points.map { [$0.x, -$0.y] }
                total += points.count * 40
                guard total < 24 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
                tiles.append(["layer": layer.rawValue, "sticker": ["points": points, "stroke": stroke,
                              "thickness": tape.style.width, "visible": visible,
                              "pattern": (tape.style.stickerPattern ?? .flower).rawValue,
                              "roundness": tape.style.stickerRoundness ?? PDFStickerTape.defaultRoundness] as [String: Any]])
            }
        }
        return tiles
    }

    private static func appendTiles(_ objects: [MacPDFObject], layer: MacPDFObject.MarkupLayer,
                                    all: [MacPDFObject], tiles: inout [[String: Any]], total: inout Int) throws {
        // Hidden shapes can still anchor a visible connector.
        let rects = objects.map { object -> CGRect in
            let rect = object.kind == .connector
                ? MacPDFObjectRenderer.connectorPath(object, objects: all)?.boundingBoxOfPath ?? .null
                : MacPDFObjectRenderer.corners(object).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
            return rect.insetBy(dx: -max(16, object.style.width * 4), dy: -max(16, object.style.width * 4))
        }
        let bounds = rects.reduce(CGRect.null) { $0.union($1) }
        guard !bounds.isNull else { return }
        guard bounds.width <= 32768, bounds.height <= 500000 else { throw CocoaError(.fileReadTooLarge) }
        for y in stride(from: max(0, floor(-bounds.maxY)), to: ceil(-bounds.minY), by: 1024) {
            for x in stride(from: max(0, floor(bounds.minX)), to: ceil(bounds.maxX), by: 1024) {
                let w = min(1024, ceil(bounds.maxX) - x), h = min(1024, ceil(-bounds.minY) - y)
                let tile = CGRect(x: x, y: -y - h, width: w, height: h)
                if !rects.contains(where: { $0.intersects(tile) }) { continue }
                let png: Data = try autoreleasepool {
                    guard let ctx = CGContext(data: nil, width: Int(w * 2), height: Int(h * 2), bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                        else { throw CocoaError(.fileReadUnknown) }
                    ctx.scaleBy(x: 2, y: 2)
                    ctx.translateBy(x: -x, y: y + h)
                    NSGraphicsContext.saveGraphicsState()
                    defer { NSGraphicsContext.restoreGraphicsState() }
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                    for object in objects { MacPDFObjectRenderer.draw(object, objects: all, context: ctx) }
                    guard let image = ctx.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                        else { throw CocoaError(.fileReadUnknown) }
                    return data
                }
                total += png.count
                guard total < 24 * 1024 * 1024, tiles.count < 128 else { throw CocoaError(.fileReadTooLarge) }
                tiles.append(["layer": layer.rawValue, "x": x, "y": y, "width": w, "height": h, "src": "data:image/png;base64," + png.base64EncodedString()])
            }
        }
    }

    func open(directory: URL, legacy: Data) throws {
        reset()
        let state = try Self.restore(directory: directory, legacy: legacy)
        editor = state
        state.didStoreMarkup = { [weak self] in self?.bridge?.scheduleUpload() }
        edits = state.$undoCount.combineLatest(state.$redoCount)
            .sink { [weak self] _, _ in self?.scheduleExtentUpdate() }
    }

    func update(_ viewport: LiveDetailPDF.NativeViewport) {
        let previous = self.viewport
        guard previous != viewport, let editor, let page = editor.document.page(at: 0) else { return }
        if previous?.scale != viewport.scale { editor.canvas?.finishTextEditing() }
        self.viewport = viewport

        // Scroll and scale update the AppKit coordinate space. SwiftUI only
        // needs to re-lay out the editor when the viewport frame changes.
        let frame = CGRect(x: viewport.x, y: viewport.y, width: viewport.width, height: viewport.height)
        if self.frame != frame { self.frame = frame }
        let bounds = CGRect(x: 0, y: -viewport.contentHeight, width: viewport.contentWidth, height: viewport.contentHeight)
        if page.bounds(for: .mediaBox) != bounds {
            page.setBounds(bounds, for: .mediaBox)
            page.setBounds(bounds, for: .cropBox)
        }
        let percent = Int((viewport.zoom * 100).rounded())
        if zoomPercent.value != percent { zoomPercent.send(percent) }
        editor.canvas?.updateInteractionOverlay()
        editor.canvas?.freeNotes?.viewportChanged()
        if previous == nil { scheduleExtentUpdate() }
    }

    private func scheduleExtentUpdate() {
        guard !extentUpdateScheduled else { return }
        extentUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.extentUpdateScheduled = false
            guard let editor = self.editor, let page = editor.document.page(at: 0), self.viewport != nil else { return }
            var extent = CGSize.zero
            for bounds in editor.objects.lazy.filter({ !$0.isTransient }).map(\.bounds) + page.annotations.map(\.bounds) {
                extent.width = max(extent.width, bounds.maxX + 16)
                extent.height = max(extent.height, -bounds.minY + 16)
            }
            guard extent != self.lastExtent else { return }
            self.lastExtent = extent
            self.bridge?.nativeCommand("extent", x: extent.width, y: extent.height)
        }
    }

    func prepareToClose() async -> Bool {
        guard let editor else { return true }
        if let flushEditor { return await flushEditor() }
        return editor.persistBeforeReturningToDetail()
    }

    func reset() {
        viewport = nil
        frame = nil
        zoomPercent.send(100)
        edits?.cancel()
        edits = nil
        editor = nil
        flushEditor = nil
        lastExtent = nil
        editsSource = false
    }

    var requestedZoom: Double { bridge?.requestedNativeZoom ?? viewport?.zoom ?? 1 }

    func zoom(to factor: Double) { bridge?.nativeCommand("zoom", x: factor) }
    func zoom(by multiplier: Double) { zoom(to: requestedZoom * multiplier) }
    func scroll(x: Double, y: Double) { bridge?.nativeCommand("scroll", x: x, y: y) }
    func close() { bridge?.nativeCommand("close") }

    func localPoint(_ point: CGPoint, in bounds: CGRect, flipped: Bool) -> CGPoint {
        guard let viewport else { return .zero }
        let x = point.x * viewport.scale - viewport.scrollX
        let y = -point.y * viewport.scale - viewport.scrollY
        return CGPoint(x: x, y: flipped ? y : bounds.height - y)
    }

    func pagePoint(_ point: CGPoint, in bounds: CGRect, flipped: Bool) -> CGPoint {
        guard let viewport else { return .zero }
        let y = flipped ? point.y : bounds.height - point.y
        return CGPoint(x: (point.x + viewport.scrollX) / viewport.scale, y: -(y + viewport.scrollY) / viewport.scale)
    }
}

struct MacPDFLiveEditor: View {
    @ObservedObject var surface: MacPDFLiveSurface

    var body: some View {
        if let frame = surface.frame, let editor = surface.editor {
            MacPDFEditorView(state: editor, registerDetailExit: { surface.flushEditor = $0 }, liveSurface: surface)
                .id(editor.identifier)
                .frame(width: frame.width, height: frame.height)
                .clipped()
                .offset(x: frame.minX, y: frame.minY)
        }
    }
}

private enum LegacyLivePDFAnnotations {
    private struct Layout: Decodable { let annotations: [Annotation] }
    private struct Annotation: Decodable {
        let id: String
        let rotation, opacity: Double?
        let flipped, round: Bool?
        let href: String?
        let kind: String
        let x, y, w, h, width, fontSize: Double?
        let color, background, shape, text, image, source, target: String?
        let points: [[Double]]?
        let fill: Bool?
        let markupLayer: String?
        let stickerVisible: Bool?
        let roundness: Double?
        let pattern: String?
    }

    static func read(_ data: Data) throws -> [MacPDFObject] {
        guard !data.isEmpty else { return [] }
        let decoder = JSONDecoder()
        let annotations = try (try? decoder.decode(Layout.self, from: data).annotations) ?? decoder.decode([Annotation].self, from: data)
        let identifiers = annotations.reduce(into: [String: UUID]()) { result, annotation in
            result[annotation.id] = UUID(uuidString: annotation.id) ?? UUID()
        }
        let objects = annotations.compactMap { annotation -> MacPDFObject? in
            guard let id = identifiers[annotation.id] else { return nil }
            var style = MacPDFStyle()
            style.stroke = color(annotation.color) ?? style.stroke
            style.width = max(0.1, annotation.width ?? style.width)
            var object = MacPDFObject(page: 0, kind: .shape, bounds: .zero, style: style)
            object.id = id
            object.rotation = -(annotation.rotation ?? 0) * Double.pi / 180
            object.flipped = annotation.flipped ?? false
            object.style.roundCap = annotation.round ?? true
            object.link = annotation.href
            object.markupLayer = annotation.markupLayer.flatMap(MacPDFObject.MarkupLayer.init(rawValue:))
            switch annotation.kind {
            case "pen", "highlighter", "handwriting", "sticker":
                guard let samples = annotation.points, !samples.isEmpty,
                      samples.allSatisfy({ $0.count >= 2 && $0.prefix(2).allSatisfy({ abs($0) < 10_000_000 }) }) else { return nil }
                object.kind = .ink
                if annotation.kind == "sticker" {
                    object.stickerVisible = annotation.stickerVisible ?? true
                    object.style.stickerRoundness = annotation.roundness
                    object.style.stickerPattern = annotation.pattern.flatMap(PDFStickerPattern.init(rawValue:)) ?? .flower
                    object.style.stroke.a = 1
                    object.style.roundCap = false
                }
                object.points = samples.map { MacPDFPoint(CGPoint(x:$0[0],y: -$0[1])) }
                object.bounds = object.points.reduce(CGRect.null) { $0.union(CGRect(origin: $1.cgPoint, size: CGSize(width: 0.1, height: 0.1))) }
                if annotation.kind == "highlighter" { object.style.stroke.a = 0.32 }
                return object
            case "connector":
                guard let source = annotation.source.flatMap({ identifiers[$0] }),
                      let target = annotation.target.flatMap({ identifiers[$0] }) else { return nil }
                object.kind = .connector
                object.sourceID = source
                object.targetID = target
                return object
            case "shape", "text", "image":
                guard let x = annotation.x, let y = annotation.y, let w = annotation.w, let h = annotation.h,
                      w > 0, h > 0 else { return nil }
                object.bounds = CGRect(x: x, y: -y - h, width: w, height: h)
                object.kind = MacPDFObject.Kind(rawValue: annotation.kind) ?? .shape
                switch annotation.shape {
                case "rounded": object.shape = .roundedRectangle
                case "ellipse": object.shape = .circle
                case "triangle": object.shape = .triangle
                case "arrow": object.shape = .rightArrow
                default: object.shape = MacPDFShape(rawValue: annotation.shape ?? "") ?? .rectangle
                }
                object.style.fill = .init(.clear)
                if annotation.fill == true {
                    object.style.fill = color(annotation.background) ?? style.stroke
                    object.style.fill.a = annotation.opacity ?? 0.2
                }
                if let fontSize = annotation.fontSize { object.style.fontSize = fontSize }
                object.text = annotation.text ?? ""
                if let image = annotation.image, let separator = image.firstIndex(of: ",") {
                    object.imageData = Data(base64Encoded: String(image[image.index(after: separator)...]))
                }
                return object
            default:
                return nil
            }
        }
        let available = Set(objects.map(\.id))
        return objects.filter { object in
            object.sourceID.map(available.contains) != false && object.targetID.map(available.contains) != false
        }
    }

    private static func color(_ hex: String?) -> MacPDFRGBA? {
        guard let hex, hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return MacPDFRGBA(NSColor(srgbRed: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255,
                                  blue: Double(value & 255) / 255, alpha: 1))
    }
}

struct MacPDFLiveBodyEditButton: View {
    @ObservedObject var surface: MacPDFLiveSurface
    @ObservedObject var state: MacPDFEditorState
    @ObservedObject var freeNotes: PDFNoteWorkspaceState

    var body: some View {
        let active = surface.editsSource && state.tool == .view && !freeNotes.documentTool
        MacPDFToolPaletteButton(toolID: "editBody", title: "본문 편집", symbol: "square.and.pencil",
                               isSelected: active, onOffValue: true) {
            if !active {
                freeNotes.documentTool = false
                state.selectTool(.view)
            }
            surface.editsSource = !active
        }
    }
}

struct MacPDFLiveTools: View {
    let surface: MacPDFLiveSurface
    @ObservedObject var state: MacPDFEditorState

    var body: some View {
        control("실행 취소", symbol: "arrow.uturn.backward", id: "pdf.live.undo", action: state.undo).disabled(!state.canUndo)
        control("다시 실행", symbol: "arrow.uturn.forward", id: "pdf.live.redo", action: state.redo).disabled(!state.canRedo)
        control("축소", symbol: "minus.magnifyingglass", id: "pdf.live.zoomOut") { surface.zoom(by: 0.8) }
        control("확대", symbol: "plus.magnifyingglass", id: "pdf.live.zoomIn") { surface.zoom(by: 1.25) }
    }

    private func control(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        MacPDFActionButton(title: "", symbol: symbol, identifier: id, accessibilityTitle: title, action: action)
            .frame(width: 32, height: 30)
    }
}

struct MacPDFLiveZoomLabel: View {
    let percent: CurrentValueSubject<Int, Never>
    @State private var displayedPercent = 100

    var body: some View {
        Text("\(displayedPercent)%")
            .font(.caption)
            .monospacedDigit()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.primary)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.76), in: Capsule())
            .allowsHitTesting(false)
            .accessibilityLabel("마크업 배율 \(displayedPercent)%")
            .accessibilityIdentifier("pdf.live.zoomPercent")
            .onReceive(percent) { displayedPercent = $0 }
    }
}
