import AppKit
import WebKit

// Feed window coordinates to the real model without moving the user's cursor.
private final class SidebarTestWindow: NSWindow {
    var pointer = NSPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

@main
struct SidebarHoverRegression {
    @MainActor static func main() async throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        let suite = "nf.sidebar-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let window = SidebarTestWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 732),
                                       styleMask: .borderless, backing: .buffered, defer: false)
        // Nonzero origin and a narrow pane exercise window-to-view conversion.
        let view = WKWebView(frame: NSRect(x: 40, y: 20, width: 480, height: 680))
        window.contentView!.addSubview(view)
        let model = MacPortalBrowserModel(identifier: "primary", defaults: defaults)
        model.webView = view
        model.sidebarHidden = true
        func move(_ x: CGFloat, _ y: CGFloat) {
            window.pointer = view.convert(NSPoint(x: x, y: y), to: nil)
        }
        func check(_ condition: Bool, _ message: String) throws {
            print(condition ? "PASS" : "FAIL", message)
            guard condition else { throw NSError(domain: "SidebarHover", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(600)) }

        view.pageZoom = 0.8
        model.setToolbarSidebarHover(true)
        model.setToolbarSidebarHover(false)
        move(80, 2)
        // No DOM event while the calendar covers the sliding navigation.
        try await settle()
        try check(model.isSidebarHoverVisible, "button to menu without WebKit enter")
        move(210, 560)
        model.setWebSidebarHover(true)
        model.setWebSidebarHover(false)
        try await settle()
        try check(model.isSidebarHoverVisible, "spurious pointerout inside the list")
        move(230, 560)
        try await settle()
        try check(!model.isSidebarHoverVisible, "exit at 80% zoom without another DOM event")

        view.pageZoom = 2
        model.setToolbarSidebarHover(true)
        model.setToolbarSidebarHover(false)
        move(455, 400)
        try await settle()
        try check(model.isSidebarHoverVisible, "visible edge at 200% zoom")
        move(490, 400)
        try await settle()
        try check(!model.isSidebarHoverVisible, "pointer in the other pane")

        model.setToolbarSidebarHover(true)
        model.setToolbarSidebarHover(false)
        move(90, 300)
        model.setWebSidebarHover(true)
        model.dismissTransientSidebarAfterSelection()
        model.setWebSidebarHover(true)
        try await settle()
        try check(!model.isSidebarHoverVisible, "late hover cannot reopen after selection")
        model.setToolbarSidebarHover(true)
        model.toggleSidebar()
        model.setToolbarSidebarHover(false)
        try await settle()
        try check(!model.sidebarHidden && !model.isSidebarHoverVisible, "pinned menu stays pinned")
    }
}
