import Foundation
import SwiftUI
import WebKit

enum MacNumbersChartFile {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static let libraryChanged = Notification.Name("nf.numbersChart.libraryChanged")

    struct LibraryItem: Decodable, Identifiable {
        let sourceId: String
        let name: String
        let createdAt: Date
        var id: String { sourceId }

        var source: URL? {
            guard let url = URL(string: MacPortalConfig.origin + "/api/artifacts/files/" + sourceId),
                  MacNumbersChartFile.sourceID(url) == sourceId else { return nil }
            return url
        }
    }

    // Only reuse titles recently displayed by the file list in this login.
    @MainActor private static var directory: (session: Int, expires: Date, rows: [[String: String]])?

    @MainActor static func recentDirectory() async -> [[String: String]] {
        let url = URL(string: MacPortalConfig.origin + "/api/artifacts/charts")!
        guard directory != nil, let cookie = await MacPDFGoogleDrive.cookieHeader(for: url),
              let snapshot = directory, snapshot.session == cookie.hashValue, snapshot.expires > Date() else {
            directory = nil
            return []
        }
        return snapshot.rows
    }

    @MainActor static func libraryItems() async throws -> [LibraryItem] {
        let url = URL(string: MacPortalConfig.origin + "/api/artifacts/charts")!
        directory = nil
        guard let cookie = await MacPDFGoogleDrive.cookieHeader(for: url) else { return [] }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw failure("차트 목록을 불러오지 못했습니다.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let items = try decoder.decode([LibraryItem].self, from: data).filter { $0.source != nil }
        try Task.checkCancellation()
        directory = (cookie.hashValue, Date().addingTimeInterval(120),
                     items.map { ["sourceId": $0.sourceId, "name": $0.name] })
        return items
    }

    private struct Result: Decodable {
        let path: String?
        let name: String?
        let error: String?
    }

    static func sourceID(_ url: URL) -> String? {
        let parts = url.path.split(separator: "/")
        guard url.scheme == "https", MacPortalConfig.isPortalURL(url), url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, parts.count == 4,
              parts.prefix(3).elementsEqual(["api", "artifacts", "files"]),
              parts[3].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return String(parts[3])
    }

    static func editorURL(path: String, source: URL) -> URL? {
        guard let id = sourceID(source), path == "/charts/files/" + id else { return nil }
        return URL(string: MacPortalConfig.origin + path + "?embedded=1")
    }

    static func readOriginal(source: URL, cookie: String?) async throws -> MacAttachmentQuickLookFile {
        guard let id = sourceID(source),
              let url = URL(string: MacPortalConfig.origin + "/api/artifacts/files/" + id + "?original=1") else {
            throw failure("Numbers 원본 첨부 주소를 확인할 수 없습니다.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        let name = response.suggestedFilename ?? "Numbers 원본.numbers"
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty,
              MacAttachmentQuickLookKind.detect(fileName: name, sourceURL: url, mimeType: response.mimeType ?? "") == .numbers else {
            throw failure("Numbers 원본을 불러오지 못했습니다. 첨부 파일 접근 권한과 Drive 연결을 확인해 주세요.")
        }
        return try MacAttachmentQuickLookFile(data: data, fileName: name, kind: .numbers)
    }

    static func create(source: URL, cookie: String?, contents: MacNumbersContents) async throws -> (URL, String) {
        guard let id = sourceID(source), let endpoint = URL(string: MacPortalConfig.origin + "/api/artifacts/files/" + id + "/chart"),
              let cookie, !cookie.isEmpty else { throw failure("포털에 로그인한 뒤 Numbers 첨부를 다시 열어 주세요.") }
        let sheets = try contents.chartImportSheets()
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 100)
        request.httpMethod = "POST"
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue(MacPortalConfig.origin, forHTTPHeaderField: "Origin")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["sheets": sheets])
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let result = try? JSONDecoder().decode(Result.self, from: data)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let path = result?.path, let url = editorURL(path: path, source: source), let name = result?.name else {
            throw failure(result?.error ?? "Drive에 NF 차트 파일을 만들지 못했습니다.")
        }
        await MainActor.run { directory = nil }
        NotificationCenter.default.post(name: libraryChanged, object: nil)
        return (url, name)
    }

    fileprivate static func failure(_ message: String) -> NSError {
        NSError(domain: "NF.NumbersChart", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

enum MacNumbersChartExportFormat: String, CaseIterable {
    case pdf, csv, xlsx

    var title: String { rawValue.uppercased() }
}

struct MacNumbersChartWebView: NSViewRepresentable {
    let url: URL
    let session: PortalChartWebSession

    func makeNSView(context: Context) -> WKWebView { session.view(for: url) }

    func updateNSView(_ webView: WKWebView, context: Context) {}
}

private extension MacNumbersContents {
    func chartImportSheets() throws -> [[String: Any]] {
        guard !sheets.isEmpty else { throw MacNumbersChartFile.failure("가져올 Numbers 시트가 없습니다.") }
        var output: [[String: Any]] = []
        var totalCells = 0
        var totalBytes = 0
        for sheet in sheets {
            if sheet.tables.isEmpty {
                output.append(["name": sheet.name, "rows": [[""]], "headerRows": 0])
                totalCells += 1
                continue
            }
            for table in sheet.tables {
                let lastRow = table.values.keys.map { $0 / table.columnCount }.max() ?? 0
                let lastColumn = table.values.keys.map { $0 % table.columnCount }.max() ?? 0
                guard lastRow < 500, lastColumn < 50 else { throw Self.importLimit }
                totalCells += (lastRow + 1) * (lastColumn + 1)
                guard totalCells <= 10_000 else { throw Self.importLimit }
                let rows = try (0...lastRow).map { row in
                    try (0...lastColumn).map { column in
                        let value = table.value(row: row, column: column)
                        totalBytes += value.utf8.count
                        guard value.utf16.count <= 20_000, totalBytes <= 5 * 1024 * 1024 else {
                            throw MacNumbersChartFile.failure("셀당 20,000자, 전체 5MB까지 불러올 수 있습니다.")
                        }
                        return value
                    }
                }
                let name = sheet.tables.count == 1 ? sheet.name : "\(sheet.name) · \(table.name)"
                output.append(["name": name, "rows": rows, "headerRows": table.headerRows])
            }
        }
        guard output.count <= 30, totalCells <= 10_000 else { throw Self.importLimit }
        return output
    }

    private static var importLimit: NSError {
        MacNumbersChartFile.failure("최대 30개 시트, 시트당 500행·50열, 전체 10,000셀까지 불러올 수 있습니다.")
    }
}


@MainActor
final class MacChartLibraryNavigation: NSObject, WKNavigationDelegate {
    let search = PortalPDFLibrarySearch(origin: MacPortalConfig.origin) {
        MacPDFLocalStorageRepository().documents().filter { !$0.isDeleted }.map { ($0.id, $0.fileName) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let id = search.localID(url) else {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.cancel)
        guard search.accepts(action.sourceFrame, in: webView), let parent = webView.window else { return }
        guard let file = MacPDFLocalStorageRepository().documents().first(where: { !$0.isDeleted && $0.id == id }) else {
            let alert = NSAlert()
            alert.messageText = "이 기기에서 연결된 문서를 찾을 수 없습니다."
            alert.beginSheetModal(for: parent)
            return
        }
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 640),
                             styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.title = file.fileName
        let request = MacPDFRemoteRequest(url: file.localFileURL, cookieHeader: nil, localDocument: file)
        sheet.contentView = NSHostingView(rootView: MacRemotePDFPreviewView(
            request: request, storesLocally: false, isContainerResizing: false,
            onClose: { [weak sheet] in
                if let sheet { sheet.sheetParent?.endSheet(sheet) }
            }))
        parent.beginSheet(sheet)
    }
}
