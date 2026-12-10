import AppKit
import SwiftUI

// Keep both WebKit viewports fixed until release. Adding the guide to the
// window instead of the split view avoids creating a third arranged pane.
struct MacWorkspaceDivider: NSViewRepresentable {
    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ view: Tracker, context: Context) {}
    static func dismantleNSView(_ view: Tracker, coordinator: ()) { view.stop() }

    final class Tracker: NSView {
        private var monitor: Any?
        private weak var split: NSSplitView?
        private var offset: CGFloat = 0
        private var limits: ClosedRange<CGFloat> = 0...0
        private let guide = NSView()

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(cancelDrag),
                name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event) ? nil : event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
            cancelDrag()
        }

        @objc private func cancelDrag() {
            guide.removeFromSuperview()
            split = nil
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, let host = window.contentView else { return false }
            if event.type == .keyDown {
                guard split != nil, event.keyCode == 53 else { return false }
                cancelDrag()
                return true
            }
            if event.type == .leftMouseDown {
                cancelDrag()
                let point = host.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
                guard event.clickCount == 1, let divider = host.hitTest(point) as? NSSplitView,
                      isDescendant(of: divider), divider.isVertical, divider.arrangedSubviews.count == 2 else { return false }
                let edge = divider.arrangedSubviews[0].frame.maxX
                offset = divider.convert(event.locationInWindow, from: nil).x - edge
                guard offset >= -6, offset <= divider.dividerThickness + 6 else { return false }
                let lower = divider.minPossiblePositionOfDivider(at: 0)
                let upper = divider.maxPossiblePositionOfDivider(at: 0)
                guard lower <= upper else { return false }
                limits = lower...upper
                split = divider
                guide.wantsLayer = true
                guide.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
                host.addSubview(guide, positioned: .above, relativeTo: nil)
            }
            guard let split, split.arrangedSubviews.count == 2 else { return false }
            let proposed = split.convert(event.locationInWindow, from: nil).x - offset
            let x = min(limits.upperBound, max(limits.lowerBound, proposed))
            if event.type == .leftMouseUp {
                cancelDrag()
                split.setPosition(x, ofDividerAt: 0)
            } else {
                guide.frame = host.convert(NSRect(x: x, y: split.bounds.minY, width: 2, height: split.bounds.height), from: split)
            }
            return true
        }
    }
}
