#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -f "$dir/main.swift"; rmdir "$dir"' EXIT
# Exercise the production handler through WebKit, including reply serialization.
sed '/^final class PDFNoteWorkspaceState/,$d' NF/Web/PDF/PortalPDFNoteWorkspace.swift | sed '$d' > "$dir/main.swift"
cat >> "$dir/main.swift" <<'SWIFT'
enum MacNumbersChartFile {
    static func recentDirectory() async -> [[String: String]] { [] }
}
@MainActor final class Probe: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        print(message.body)
        exit((message.body as? String) == "ok" ? 0 : 1)
    }
}
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let config = WKWebViewConfiguration()
    let origin = "https://example.org"
    let bridge = PortalPDFLibrarySearch(origin: origin) {
        [("html-test", "웹뷰 URL 검증 소명서.html", "보안 › 검토"), ("pdf-test", "HLP.pdf", "")]
    }
    config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: PortalPDFLibrarySearch.bridgeName)
    config.userContentController.add(Probe(), name: "result")
    let view = WKWebView(frame: .zero, configuration: config)
    view.loadHTMLString("""
        <meta charset="utf-8"><script>
        (async () => {
          const { NFPortalPDFLibrarySearch: search, result } = window.webkit.messageHandlers;
          try {
            const html = await search.postMessage('검증');
            const pdf = await search.postMessage('hlp');
            const empty = await search.postMessage('missing');
            result.postMessage(html.length === 1 && html[0].id === 'html-test' &&
              html[0].title === '웹뷰 URL 검증 소명서.html' && html[0].folder === '보안 › 검토' && pdf[0].id === 'pdf-test' &&
              empty.length === 0 ? 'ok' : 'unexpected results');
          } catch (error) { result.postMessage(String(error)); }
        })();
        </script>
        """, baseURL: URL(string: origin + "/charts/files/test"))
    DispatchQueue.main.asyncAfter(deadline: .now() + 15) { exit(2) }
    withExtendedLifetime(view) { app.run() }
}
SWIFT
swift "$dir/main.swift"
