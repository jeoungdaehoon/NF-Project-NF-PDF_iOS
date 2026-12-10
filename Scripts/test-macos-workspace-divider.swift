import AppKit
import SwiftUI
import WebKit

private final class Page: WKWebView {
    var widthChanges = 0
    override func setFrameSize(_ size: NSSize) {
        if size.width != frame.width { widthChanges += 1 }
        super.setFrameSize(size)
    }
}

private struct Pane: NSViewRepresentable {
    let page: Page
    func makeNSView(context: Context) -> Page { page }
    func updateNSView(_ view: Page, context: Context) {}
}

@main struct WorkspaceDividerTest {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1400, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let left = Page(), right = Page()
        let host = NSHostingView(rootView: HSplitView {
            Pane(page: left).frame(minWidth: 480).background { MacWorkspaceDivider() }
            Pane(page: right).frame(minWidth: 480)
        })
        window.contentView = host
        window.orderFront(nil)
        func pump() { RunLoop.main.run(until: Date().addingTimeInterval(0.08)) }
        pump()
        func find(_ node: NSView) -> NSSplitView? {
            if let split = node as? NSSplitView { return split }
            return node.subviews.compactMap(find).first
        }
        let split = find(host)!
        split.setPosition(700, ofDividerAt: 0)
        pump()
        let start = split.arrangedSubviews[0].frame.maxX
        func send(_ type: NSEvent.EventType, _ dx: CGFloat) {
            let point = split.convert(NSPoint(x: start + split.dividerThickness / 2 + dx, y: 250), to: nil)
            app.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
        }
        left.widthChanges = 0
        right.widthChanges = 0
        send(.leftMouseDown, 0)
        for step in 1...120 {
            send(.leftMouseDragged, CGFloat(step))
            precondition(split.arrangedSubviews[0].frame.maxX == start)
        }
        pump()
        precondition(left.widthChanges == 0 && right.widthChanges == 0)
        let guide = host.subviews.last!
        precondition(abs(guide.frame.minX - start - 120) < 1 && guide.frame.width == 2)
        send(.leftMouseUp, 130)
        precondition(guide.superview == nil)
        pump()

        print("WebView width changes on release:", left.widthChanges, right.widthChanges)
        precondition(left.widthChanges == 1 && right.widthChanges == 1)
        precondition(abs(split.arrangedSubviews[0].frame.maxX - start - 130) < 1)
        send(.leftMouseDown, 130)
        send(.leftMouseDragged, -1000)
        app.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53)!)
        precondition(guide.superview == nil && abs(split.arrangedSubviews[0].frame.maxX - start - 130) < 1)
        send(.leftMouseDown, 130)
        send(.leftMouseUp, -1000)
        pump()
        precondition(abs(split.arrangedSubviews[0].frame.width - 480) < 1)
        print("Passed drag preview, release, Escape and minimum width")
    }
}
