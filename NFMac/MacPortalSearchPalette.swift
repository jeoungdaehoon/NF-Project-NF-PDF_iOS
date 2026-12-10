import AppKit
import WebKit

struct MacPortalSearchPalette {
    let surface: NSColor
    let foreground: NSColor
    let muted: NSColor
    let border: NSColor
    let selection: NSColor

    init(background: NSColor, foreground: NSColor, colors: [String: [NSNumber]] = [:]) {
        let ink = Self.color(colors["foreground"]) ?? foreground
        surface = Self.color(colors["surface"]) ?? background
        self.foreground = ink
        muted = Self.color(colors["muted"]) ?? ink.withAlphaComponent(0.65)
        border = Self.color(colors["border"]) ?? ink.withAlphaComponent(0.16)
        selection = Self.color(colors["selection"]) ?? ink.withAlphaComponent(0.10)
    }

    @MainActor
    static func read(in webView: WKWebView, fallback: Self) async throws -> Self {
        let value = try await webView.callAsyncJavaScript(readColors, arguments: [:], in: nil, contentWorld: .page)
        return Self(background: fallback.surface, foreground: fallback.foreground,
                    colors: value as? [String: [NSNumber]] ?? [:])
    }

    private static func color(_ bytes: [NSNumber]?) -> NSColor? {
        guard let bytes, bytes.count == 4 else { return nil }
        let components = bytes.map { $0.doubleValue / 255 }
        guard components.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return NSColor(srgbRed: components[0], green: components[1], blue: components[2], alpha: components[3])
    }

    // Resolve CSS variables through WebKit and convert mixed colors to sRGB for AppKit.
    private static let readColors = """
    const scope = document.body;
    if (!scope) return {};
    const values = getComputedStyle(scope);
    const sample = document.createElement("span");
    sample.style.display = "none";
    const canvas = document.createElement("canvas");
    canvas.width = canvas.height = 1;
    const context = canvas.getContext("2d");
    if (!context) return {};
    const tokens = {
        surface: "--card-background",
        foreground: "--foreground",
        muted: "--theme-muted",
        border: "--card-border",
        selection: "--theme-surface-hover"
    };
    const colors = {};
    scope.appendChild(sample);
    try {
        for (const [key, token] of Object.entries(tokens)) {
            if (!values.getPropertyValue(token).trim()) continue;
            sample.style.color = "var(" + token + ")";
            context.clearRect(0, 0, 1, 1);
            context.fillStyle = getComputedStyle(sample).color;
            context.fillRect(0, 0, 1, 1);
            colors[key] = Array.from(context.getImageData(0, 0, 1, 1).data);
        }
        return colors;
    } finally {
        sample.remove();
    }
    """
}
