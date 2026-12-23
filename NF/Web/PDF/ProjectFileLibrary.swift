import SwiftUI
import WebKit
import CryptoKit
#if os(macOS)
import QuickLookUI
#else
import QuickLook
#endif

struct LibraryProject: Decodable, Identifiable {
    let id: String
    let name: String
}

struct ProjectFile: Decodable, Identifiable {
    let id, group, name, path, href: String
    let modified: Double
    let chart, standard: Bool
    var source: URL { ProjectLibrary.origin.appendingPathComponent("api/artifacts/files/" + id) }
    var date: Date { Date(timeIntervalSince1970: modified / 1000) }
    var webPreview: URL? {
        if chart { return ProjectLibrary.origin.appendingPathComponent("charts/files/" + id).appending(queryItems: [.init(name: "embedded", value: "1")]) }
        if ["html","htm","xhtml","md","markdown","mdown"].contains((name as NSString).pathExtension.lowercased()) {
            return ProjectLibrary.origin.appendingPathComponent("markdown/files/" + id)
        }
        return nil
    }
    var page: URL? {
        guard href.hasPrefix("/custom/") || href.hasPrefix("/projects") else { return nil }
        return URL(string: href, relativeTo: ProjectLibrary.origin)?.absoluteURL
    }
}

private struct LibraryPreferences: Codable {
    var selected = Set<String>()
    var hidden = Set<String>()
    var moved = Set<String>()
    var stars = Set<String>()
    var trash = Set<String>()
    var opened = [String: Date]()
}

private final class LibraryNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                                newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@Observable @MainActor final class ProjectLibrary {
    struct Preview: Identifiable {
        let id = UUID()
        let file: ProjectFile
        var page = false
        var share = false
    }
    private struct Page: Decodable {
        let projects: [LibraryProject]
        let files: [ProjectFile]
        let scope: String
        let next: String?
    }
    #if os(macOS)
    static let origin = URL(string: MacPortalConfig.origin)!
    #else
    static let origin = URL(string: PortalConfig.portalOrigin)!
    #endif
    static func cookie() async -> String? {
        let url = origin.appendingPathComponent("api/artifacts/library")
        #if os(macOS)
        return await MacPDFGoogleDrive.cookieHeader(for: url)
        #else
        return await PDFPageSearch.cookieHeader(for: url)
        #endif
    }
    var preview: Preview?
    var projects: [LibraryProject] = []
    var files: [ProjectFile] = []
    var loading = false
    var failed = false
    var revision = 0
    var notice: String?
    private var key = ""
    private var sessionCookie: String?
    private var prefs = LibraryPreferences() {
        didSet {
            if !key.isEmpty, let data = try? JSONEncoder().encode(prefs) { UserDefaults.standard.set(data, forKey: key) }
        }
    }
    private static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 45
        return URLSession(configuration: config, delegate: LibraryNoRedirect(), delegateQueue: nil)
    }
    private func request(_ url: URL, cookie: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        return request
    }
    func load() async {
        loading = true
        failed = false
        defer { if !Task.isCancelled { loading = false } }
        let session = Self.session()
        defer { session.finishTasksAndInvalidate() }
        do {
            guard let cookie = await Self.cookie() else { throw URLError(.userAuthenticationRequired) }
            var rows = [ProjectFile]()
            var seen = Set<String>()
            var scope: String?
            var url = Self.origin.appendingPathComponent("api/artifacts/library")
            while true {
                let (data, response) = try await session.data(for: request(url, cookie: cookie))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let page = try JSONDecoder().decode(Page.self, from: data)
                guard scope == nil || page.scope == scope else { throw URLError(.userAuthenticationRequired) }
                scope = page.scope
                rows += page.files.filter { $0.id.range(of: #"^[a-zA-Z0-9_-]{1,120}$"#, options: .regularExpression) != nil }
                if let next = page.next {
                    guard seen.insert(next).inserted else { throw URLError(.cannotParseResponse) }
                    url = Self.origin.appendingPathComponent("api/artifacts/library").appending(queryItems: [.init(name: "after", value: next)])
                    continue
                }
                guard await Self.cookie() == cookie else { throw URLError(.userAuthenticationRequired) }
                try Task.checkCancellation()
                bind(page.scope, cookie: cookie)
                projects = page.projects
                files = rows.sorted { $0.modified > $1.modified }
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            files = []
            projects = []
            preview = nil
            failed = true
        }
    }
    func bind(_ scope: String, cookie: String) {
        sessionCookie = cookie
        let newKey = "nf.library." + Data(SHA256.hash(data: Data(scope.utf8))).base64EncodedString()
        guard newKey != key else { return }
        key = newKey
        prefs = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(LibraryPreferences.self, from: $0) } ?? LibraryPreferences()
    }
    func download(_ file: ProjectFile) async throws -> URL {
        guard let cookie = await Self.cookie(), sessionCookie == cookie else { throw URLError(.userAuthenticationRequired) }
        let session = Self.session()
        defer { session.finishTasksAndInvalidate() }
        let url = file.chart ? file.source.appendingPathComponent("chart") : file.source.appending(queryItems: [.init(name: "download", value: "1")])
        let (temporary, response) = try await session.download(for: request(url, cookie: cookie))
        guard (response as? HTTPURLResponse)?.statusCode == 200, await Self.cookie() == cookie else { throw URLError(.badServerResponse) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = file.name.replacingOccurrences(of: "/", with: "_")
        guard ![".", "..", ""].contains(name) else { throw URLError(.badURL) }
        let destination = folder.appendingPathComponent(name)
        if file.chart {
            struct Chart: Decodable { let content: String }
            let chart = try JSONDecoder().decode(Chart.self, from: Data(contentsOf: temporary))
            try JSONEncoder().encode(["format":"nfchart", "version":"1", "content":chart.content]).write(to: destination)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
        return destination
    }
    var pinned: [LibraryProject] { projects.filter { prefs.selected.contains($0.id) } }
    var active: [LibraryProject] { pinned.filter { enabled($0.id) } }
    func enabled(_ id: String) -> Bool { prefs.selected.contains(id) && !prefs.hidden.contains(id) }
    func select(_ id: String) {
        if enabled(id) { prefs.selected.remove(id) } else { prefs.selected.insert(id) }
        prefs.hidden.remove(id)
    }
    func toggle(_ id: String) {
        if enabled(id) { prefs.hidden.insert(id) } else { prefs.hidden.remove(id) }
    }
    func favorite(_ file: ProjectFile) -> Bool { prefs.stars.contains(file.id) }
    func star(_ file: ProjectFile) {
        if favorite(file) { prefs.stars.remove(file.id) } else { prefs.stars.insert(file.id) }
    }
    func deleted(_ file: ProjectFile) -> Bool { prefs.trash.contains(file.id) }
    func trash(_ file: ProjectFile) {
        if deleted(file) {
            prefs.trash.remove(file.id)
            notice = "파일을 복원했습니다."
        } else {
            prefs.trash.insert(file.id)
            notice = "내 휴지통으로 옮겼습니다. 프로젝트 원본은 유지됩니다."
        }
    }
    func moved(_ file: ProjectFile) -> Bool { prefs.moved.contains(file.id) }
    func inLibrary(_ file: ProjectFile) -> Bool { moved(file) || (file.standard && !enabled(file.group)) }
    func move(_ file: ProjectFile) {
        if moved(file) {
            prefs.moved.remove(file.id)
            prefs.selected.insert(file.group)
            prefs.hidden.remove(file.group)
            notice = "프로젝트 목록으로 되돌렸습니다."
        } else {
            prefs.moved.insert(file.id)
            notice = "기본 파일 리스트로 옮겼습니다. 프로젝트 원본은 유지됩니다."
        }
    }
    func markOpened(_ file: ProjectFile) { prefs.opened[file.id] = Date() }
    enum Filter { case all, favorites, recent, trash }
    func visible(_ filter: Filter, search: String) -> [ProjectFile] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = files.filter { file in
            deleted(file) == (filter == .trash) &&
            (filter != .favorites || favorite(file)) && (filter != .recent || prefs.opened[file.id] != nil) &&
            (query.isEmpty || [file.name,file.path].contains { $0.localizedCaseInsensitiveContains(query) })
        }
        return filter == .recent ? result.sorted { prefs.opened[$0.id]! > prefs.opened[$1.id]! } : result
    }
}

struct LibraryFeedback: View {
    let library: ProjectLibrary
    var body: some View {
        if let message = library.notice {
            Label(message, systemImage: "checkmark.circle.fill")
                .font(.subheadline).padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding().allowsHitTesting(false)
                .task(id: message) {
                    do { try await Task.sleep(for: .seconds(3)); library.notice = nil } catch {}
                }
        }
    }
}

struct LibraryProjectPicker: View {
    let library: ProjectLibrary
    var onSelect: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(library.projects) { project in
                    Toggle(isOn: Binding(get: { library.enabled(project.id) }, set: { _ in
                        library.select(project.id)
                        onSelect()
                    })) { Label(project.name, systemImage: "calendar") }
                }
                if library.projects.isEmpty { Text(library.failed ? "로그인 또는 연결을 확인하세요" : "선택할 프로젝트가 없습니다") }
                Divider()
                Button("새로고침", systemImage: "arrow.clockwise") { library.revision += 1 }
            } label: {
                Label("프로젝트 (일정관리)", systemImage: "calendar").font(.subheadline.weight(.semibold))
            }
            .fixedSize()
            #if os(iOS)
            .menuActionDismissBehavior(.disabled)
            #endif
            .disabled(library.loading)
            if library.loading { ProgressView().controlSize(.small).accessibilityLabel("프로젝트 문서 불러오는 중") }
            if library.failed {
                Button("다시 시도", systemImage: "arrow.clockwise") { library.revision += 1 }.font(.caption)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(library.pinned) { project in
                        let active = library.enabled(project.id)
                        Button {
                            library.toggle(project.id)
                            onSelect()
                        } label: {
                            Label(project.name, systemImage: active ? "checkmark.circle.fill" : "circle")
                                .font(.subheadline.weight(.medium)).lineLimit(1)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .foregroundStyle(active ? Color.accentColor : Color.secondary)
                                .background((active ? Color.accentColor : Color.secondary).opacity(0.12), in: Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }
        }
        .frame(minHeight: 36)
    }
}

struct LibraryGroupHeader: View {
    let name: String
    let count: Int
    let background: Color
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar").foregroundStyle(Color.accentColor)
            Text(name).font(.headline).lineLimit(2)
            Text(count.formatted()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Spacer()
        }.padding(.vertical, 11).background(background).overlay(alignment: .bottom) { Divider() }
    }
}

struct LibraryFileRow: View {
    let library: ProjectLibrary
    let file: ProjectFile
    var open: (() -> Void)?
    var body: some View {
        HStack(spacing: 4) {
            Button {
                library.markOpened(file)
                if let open { open() } else { library.preview = .init(file: file) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: file.chart ? "tablecells" : "doc.text")
                        .font(.title3).foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 42).background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        if file.modified > 0 {
                            Text(file.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(file.path).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if library.favorite(file) { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(library.deleted(file))
            .accessibilityIdentifier((file.chart ? "chart.library.open." : "meeting.library.open.") + file.id)
            Menu {
                if library.deleted(file) {
                    Button("복원", systemImage: "arrow.uturn.backward") { library.trash(file) }
                } else {
                    Button("파일 경로 상세페이지 열기", systemImage: "folder") { library.preview = .init(file: file, page: true) }
                        .disabled(file.page == nil)
                    Button("파일 공유", systemImage: "square.and.arrow.up") { library.preview = .init(file: file, share: true) }
                    Button(library.favorite(file) ? "즐겨찾기 해제" : "즐겨찾기", systemImage: "star") { library.star(file) }
                    if library.moved(file) {
                        Button("프로젝트 목록으로 되돌리기", systemImage: "arrow.uturn.backward") { library.move(file) }
                    }
                    Divider()
                    Button("내 휴지통으로 이동", systemImage: "trash", role: .destructive) { library.trash(file) }
                }
            } label: { Image(systemName: "ellipsis").frame(width: 40, height: 44).contentShape(Rectangle()) }
            .menuIndicator(.hidden).buttonStyle(.plain).accessibilityLabel(file.name + " 더보기")
            if !library.deleted(file) && !library.inLibrary(file) {
                Button { library.move(file) } label: {
                    Image(systemName: "tray.and.arrow.down").frame(width: 40, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                .help("파일 리스트로 이동 · 프로젝트 원본 유지").accessibilityLabel(file.name + " 파일 리스트로 이동")
            }
        }.padding(.vertical, 10).overlay(alignment: .bottom) { Divider().padding(.leading, 48) }
    }
}

struct LibrarySlide: View {
    let library: ProjectLibrary
    let preview: ProjectLibrary.Preview
    @State private var closing = false
    @State private var local: URL?
    @State private var failed = false
    @State private var webReady = false
    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width < 650 ? proxy.size.width : max(480, proxy.size.width * 0.7)
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.32).onTapGesture { closing = true }
                VStack(spacing: 0) {
                    HStack {
                        Button { closing = true } label: { Image(systemName: "xmark").frame(width: 36, height: 40) }
                            .buttonStyle(.plain).accessibilityLabel("닫기").keyboardShortcut(.cancelAction)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(preview.file.name).font(.headline).lineLimit(2)
                            Text(preview.file.path).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let local {
                            ShareLink(item: local) { Label("파일 공유", systemImage: "square.and.arrow.up") }
                                .labelStyle(.iconOnly).padding(.trailing, 8)
                        }
                    }.padding(10)
                    Divider()
                    Group {
                        if failed {
                            ContentUnavailableView("파일을 열지 못했습니다", systemImage: "wifi.exclamationmark", description: Text("접근 권한과 연결 상태를 확인하세요."))
                        } else if let local {
                            if preview.share {
                                ShareLink(item: local) { Label("파일 공유", systemImage: "square.and.arrow.up") }.buttonStyle(.borderedProminent)
                            } else { LibraryQuickLook(url: local) }
                        } else if let url = preview.page ? preview.file.page : preview.file.webPreview, !preview.share {
                            ZStack {
                                LibraryWebPage(url: url, ready: $webReady, failed: $failed)
                                if !webReady { ProgressView() }
                            }
                        } else { ProgressView("파일 준비 중") }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: width).background(.background)
                .modifier(PortalAttachmentVolumeSlide(width: width, isClosing: closing) { library.preview = nil })
            }
        }
        .clipped()
        .task {
            guard preview.share || (!preview.page && preview.file.webPreview == nil) else { return }
            do {
                let url = try await library.download(preview.file)
                if Task.isCancelled { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
                else { local = url }
            } catch { failed = true }
        }
        .onDisappear { if let local { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) } }
    }
}

#if os(macOS)
private typealias LibraryWebRepresentable = NSViewRepresentable
private struct LibraryQuickLook: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ view: QLPreviewView, context: Context) {}
}
#else
private typealias LibraryWebRepresentable = UIViewRepresentable
private struct LibraryQuickLook: UIViewControllerRepresentable {
    let url: URL
    final class Source: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
    func makeCoordinator() -> Source { Source(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let view = QLPreviewController()
        view.dataSource = context.coordinator
        return view
    }
    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}
#endif

private struct LibraryWebPage: LibraryWebRepresentable {
    let url: URL
    @Binding var ready: Bool
    @Binding var failed: Bool
    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: LibraryWebPage
        init(_ parent: LibraryWebPage) { self.parent = parent }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.ready = true }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { parent.failed = true }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { parent.failed = true }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let target = navigationAction.request.url
            decisionHandler(target?.host == ProjectLibrary.origin.host && target?.scheme == ProjectLibrary.origin.scheme ? .allow : .cancel)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makePage(_ context: Context) -> WKWebView {
        let view = WKWebView()
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }
    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { makePage(context) }
    func updateNSView(_ view: WKWebView, context: Context) {}
    #else
    func makeUIView(context: Context) -> WKWebView { makePage(context) }
    func updateUIView(_ view: WKWebView, context: Context) {}
    #endif
}
