import AppKit
import Combine
import PDFKit
import SwiftUI
#if canImport(NF_macOS)
@testable import NF_macOS
#endif

/// Check the production canvas over an isolated stand-in for the portal body.
@main struct LiveDetailPDFSurfaceRegression {
    @MainActor static func main() throws {
        try testZoomQueue()
        let rect = CGRect(x: 103, y: -130, width: 50, height: 30)
        let targets = [CGRect(x: 100, y: -77, width: 50, height: 30), CGRect(x: 100, y: -180, width: 50, height: 30)]
        guard MarkupAlignment.offset(rect, targets: targets, scale: 1) == CGPoint(x: -3, y: 1.5),
              MarkupAlignment.offset(rect, targets: [targets[0]], scale: 2) == .zero,
              MarkupAlignment.offset(rect, targets: [CGRect(x: 155, y: -102, width: 60, height: 40)], scale: 1) == CGPoint(x: 2, y: -2)
        else { throw failure("Incorrect edge, spacing, or zoom snap") }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("nf-live-pdf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let surface = MacPDFLiveSurface()
        try surface.open(directory: directory, legacy: Data())
        surface.editor?.verticalToolbar = false
        surface.editor?.toolbarOffset = .zero
        surface.editor?.toolbarLengths = .zero
        surface.editor?.toolbarScale = 1
        let source = Color(red: 0.9, green: 0.18, blue: 0.12)
        let host = NSHostingView(rootView: source.overlay(alignment: .topLeading) { MacPDFLiveEditor(surface: surface) })
        let window = NSWindow(contentRect: CGRect(x: -10000, y: -10000, width: 720, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }

        for size in [CGSize(width: 720, height: 420), CGSize(width: 500, height: 340)] {
            surface.update(.init(x: 0, y: 0, width: size.width, height: size.height, scrollX: 0, scrollY: 0,
                                 scale: 1, zoom: 1, pageZoom: 1, contentWidth: size.width, contentHeight: size.height))
            window.setContentSize(size)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            host.layoutSubtreeIfNeeded()
            guard let canvas = surface.editor?.canvas, canvas.bounds.width >= size.width - 1,
                  canvas.subviews.compactMap({ $0 as? NSScrollView }).allSatisfy(\.isHidden),
                  canvas.subviews.contains(where: { $0 is MacPDFDrawingOverlay && !$0.isHidden }),
                  let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                throw failure("Live PDF canvas or drawing layer is missing.")
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            guard let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB),
                  color.redComponent > 0.7, color.greenComponent < 0.45, color.blueComponent < 0.4 else {
                throw failure("The live PDF canvas obscures the portal body.")
            }
            try checkToolbar(in: host, surface: surface)
        }
        guard let editor = surface.editor else { throw failure("Missing live editor") }
        let marks = [50, 150, 250].map { x in
            MacPDFObject(page: 0, kind: .shape, bounds: CGRect(x: x, y: -230, width: 60, height: 30))
        }
        guard marks.allSatisfy({ $0.markupLayer == .front }) else { throw failure("Missing front default") }
        editor.objects = marks
        editor.selectObjects([marks[0].id], showMenu: true)
        editor.selectionViewRect = CGRect(x: 50, y: 200, width: 60, height: 30)
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        guard let more = button("pdf.object.more", in: host) else { throw failure("Missing selection bubble") }
        more.performClick(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let popups = NSApp.windows.compactMap { $0.contentView }
        guard let assignment = popups.compactMap({ button("pdf.object.markup.assignment", in: $0) }).first,
              popups.contains(where: { button("pdf.object.markup.front", in: $0) != nil }),
              popups.contains(where: { button("pdf.object.markup.back", in: $0) != nil }),
              popups.contains(where: { button("pdf.object.front", in: $0) != nil }) else {
            throw failure("Missing object order or activation actions")
        }
        assignment.performClick(nil)
        guard !editor.selectionIsAssigned else { throw failure("Bubble did not unassign") }
        editor.selectObjects([marks[1].id], showMenu: false)
        editor.setMarkupLayer(.back)
        editor.selectObjects([marks[0].id, marks[1].id], showMenu: false)
        editor.toggleMarkupAssignment()
        guard editor.selectionIsAssigned, editor.objects[0].markupLayer == .front,
              editor.objects[1].markupLayer == .back else { throw failure("Mixed assignment changed an existing layer") }
        editor.selectObjects([marks[2].id], showMenu: false)
        editor.toggleMarkupAssignment()
        editor.duplicateSelected()
        guard editor.selectionUses(.front) else { throw failure("Duplicate must default to front") }
        editor.undo()
        editor.selectObjects([marks[1].id], showMenu: false)
        editor.toggleMarkupAssignment()
        guard editor.selected?.markupLayer == nil else { throw failure("Failed to clear activation") }
        editor.undo()
        guard editor.objects[1].markupLayer == .back, editor.objects[2].markupLayer == nil, editor.persist() else {
            throw failure("Selection, undo or save failed")
        }
        let tiles = try MacPDFLiveSurface.backgroundTiles(directory: directory, legacy: Data())
        guard tiles.compactMap({ $0["layer"] as? String }) == ["back", "front"],
              tiles.allSatisfy({ ($0["width"] as? CGFloat ?? 1000) < 150 }) else {
            throw failure("Unassigned shapes or wrong layer in preview")
        }
        var layoutUpdates = 0
        let observation = surface.$frame.dropFirst().sink { _ in layoutUpdates += 1 }
        guard let fixedFrame = surface.viewport else { throw failure("Live viewport missing.") }
        surface.update(.init(x: fixedFrame.x, y: fixedFrame.y, width: fixedFrame.width, height: fixedFrame.height,
                             scrollX: 42, scrollY: 96, scale: 1.5, zoom: 1.5, pageZoom: 1, contentWidth: 900, contentHeight: 750))
        guard layoutUpdates == 0, surface.zoomPercent.value == 150,
              surface.pagePoint(CGPoint(x: 108, y: 54), in: .zero, flipped: true) == CGPoint(x: 100, y: -100) else {
            throw failure("Zoom must update the overlay coordinates and percentage without re-laying out the editor.")
        }
        observation.cancel()
        let attachment = MacPDFEditingView(frame: CGRect(x: 0, y: 0, width: 500, height: 340))
        let attachmentPDF = PDFDocument()
        attachmentPDF.insert(PDFPage(), at: 0)
        attachment.document = attachmentPDF
        attachment.layoutSubtreeIfNeeded()
        guard attachment.subviews.contains(where: { $0 is NSScrollView && !$0.isHidden }) else {
            throw failure("The attachment PDF canvas lost its scroll view.")
        }
        print("PASS: live PDF canvas shows the portal body after resize and attachment PDFs retain PDFKit scrolling")
    }

    @MainActor static func button(_ id: String, in view: NSView) -> NSButton? {
        control(id, in: view) as? NSButton
    }

    @MainActor static func control(_ id: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == id { return view }
        return view.subviews.lazy.compactMap { control(id, in: $0) }.first
    }

    @MainActor static func checkToolbar(in host: NSView, surface: MacPDFLiveSurface) throws {
        guard let rotate = button("pdf.toolbar.rotate", in: host),
              button("pdf.tool.ruler", in: host) != nil,
              let edit = button("pdf.tool.editBody", in: host),
              let exit = button("pdf.live.exit", in: host),
              let next = button("pdf.toolbar.next", in: host), next.isEnabled,
              let grip = control("pdf.toolbar.resize", in: host),
              exit.accessibilityLabel() == "마크업 비활성화" else {
            throw failure("The markup toolbar is missing its rotation, body edit, or exit button.")
        }
        let rotateRect = rotate.convert(rotate.bounds, to: host)
        let editRect = edit.convert(edit.bounds, to: host)
        let exitRect = exit.convert(exit.bounds, to: host)
        let gripRect = grip.convert(grip.bounds, to: host)
        guard abs(editRect.minX - rotateRect.maxX - 8) < 1,
              abs(editRect.midY - rotateRect.midY) < 3,
              gripRect.maxX <= host.bounds.maxX - 8, gripRect.maxX >= host.bounds.maxX - 24,
              abs(gripRect.minX - exitRect.maxX - 8) < 1,
              next.convert(next.bounds, to: host).maxX <= exitRect.minX,
              abs(exitRect.midY - editRect.midY) < 3 else {
            throw failure("Toolbar layout in \(host.bounds): rotate \(rotateRect), body edit \(editRect), exit \(exitRect).")
        }
        edit.performClick(nil)
        guard surface.editsSource, surface.editor?.tool == .view else {
            throw failure("The toolbar could not enable body editing.")
        }
        edit.performClick(nil)
        guard !surface.editsSource else { throw failure("The toolbar could not disable body editing.") }
    }

    static func testZoomQueue() throws {
        var queue = LiveDetailPDF.NativeZoomQueue()
        guard queue.enqueue(1.1) == 1.1 else { throw failure("The initial zoom must submit immediately.") }
        for step in 120...190 {
            guard queue.enqueue(Double(step) / 100) == nil else {
                throw failure("A zoom request bypassed the in-flight request.")
            }
        }
        guard queue.requested == 1.9, queue.complete() == 1.9, queue.complete() == nil, queue.requested == nil else {
            throw failure("Only the latest queued scale should be sent.")
        }
        guard queue.enqueue(0) == 0.1, queue.enqueue(2) == nil, queue.enqueue(0.1) == nil,
              queue.complete() == nil, queue.enqueue(.infinity) == nil else {
            throw failure("Returning to the in-flight scale should discard the outdated target.")
        }
    }

    static func failure(_ message: String) -> NSError {
        NSError(domain: "LiveDetailPDFSurfaceRegression", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
