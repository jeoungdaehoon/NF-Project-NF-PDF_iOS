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
    var failed: Bool { directoryError != nil || baseError }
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
    private var legacy = false
    private var accountScope = ""
    var completed = [String]()
    var groupFailures = Set<String>()
    var attempts = [String: Int]()
    var directoryError: String?
    var baseError = false
    var ready = false

    // An older server exposes the authorized schedule directory via project-data.
    // Decode only its workspace metadata, never the chat contents.
    private struct Directory: Decodable {
        struct DataRow: Decodable {
            struct Workspace: Decodable { let key, title, layout: String }
            let currentUserId: String
            let workspaces: [Workspace]
        }
        let data: DataRow
    }
    private struct LegacyPage: Decodable {
        struct Item: Decodable {
            let id, name, location: String
        }
        let files: [Item]
        let next: String?
    }
    private struct Charts: Decodable { let sourceId, name: String; let createdAt: Double }
    private struct Minutes: Decodable {
        struct Item: Decodable { let id, title: String }
        let documents: [Item]
        let next: String?
    }
    private static func valid(_ id: String) -> Bool {
        id.range(of: #"^[a-zA-Z0-9_-]{1,120}$"#, options: .regularExpression) != nil
    }
    private static func check(_ cookie: String) async throws {
        try Task.checkCancellation()
        guard await Self.cookie() == cookie else { throw URLError(.userAuthenticationRequired) }
        try Task.checkCancellation()
    }
    private func read<T: Decodable>(_ type: T.Type, _ path: String, _ cookie: String,
                                    _ query: [String: String] = [:], directory: Bool = false) async throws -> T {
        try Task.checkCancellation()
        let url = Self.origin.appendingPathComponent(path).appending(queryItems: query.map { .init(name: $0.key, value: $0.value) })
        var req = request(url, cookie: cookie)
        if path == "api/project-data" {
            req.httpMethod = "POST"
            req.setValue(Self.origin.absoluteString, forHTTPHeaderField: "Origin")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(#"{"kind":"globalChat","workspaceKey":"system","limit":1}"#.utf8)
        }
        req.timeoutInterval = directory ? 12 : 45
        let session = Self.session()
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if [301,302,303,307,308,401,403].contains(status) { throw URLError(.userAuthenticationRequired) }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(type, from: data)
    }
    private func directory(_ cookie: String, first: Page?) async throws -> (String, [LibraryProject], Bool) {
        if let first { return (first.scope, first.projects, false) }
        do {
            let page = try await read(Page.self, "api/artifacts/library", cookie, ["view":"projects"], directory: true)
            return (page.scope, page.projects, false)
        } catch {
            try Task.checkCancellation()
            let info = try await read(Directory.self, "api/project-data", cookie, directory: true).data
            let groups = info.workspaces.filter { $0.layout == "CARDS" && ($0.key == "system" ||
                ($0.key.hasPrefix("custom:") && Self.valid(String($0.key.dropFirst(7))))) }
            let owner = cookie.components(separatedBy: "; ").first { $0.hasPrefix("hlp-workspace-owner=") }?
                .dropFirst("hlp-workspace-owner=".count)
            let scope = try JSONEncoder().encode([info.currentUserId, owner.map(String.init) ?? info.currentUserId])
            return (String(decoding: scope, as: UTF8.self), groups.map { LibraryProject(id: $0.key, name: $0.title) }, true)
        }
    }
    private func legacyBase(_ cookie: String) async throws -> [ProjectFile] {
        let charts = try await read([Charts].self, "api/artifacts/charts", cookie)
        var rows = charts.filter { Self.valid($0.sourceId) }.map {
            ProjectFile(id: $0.sourceId, group: "", name: $0.name, path: "NF › 차트", href: "", modified: $0.createdAt, chart: true, standard: true)
        }
        var query = ["kind":"meeting"]
        var seen = Set<String>()
        while true {
            let page = try await read(Minutes.self, "api/artifacts/documents", cookie, query)
            rows += page.documents.filter { Self.valid($0.id) }.map {
                ProjectFile(id: $0.id, group: "", name: $0.title, path: "NF › 주간보고", href: "", modified: 0, chart: false, standard: true)
            }
            guard let next = page.next, seen.insert(next).inserted else { return rows }
            query["after"] = next
        }
    }
    private func rows(_ cookie: String, project: LibraryProject? = nil, saved: Set<String> = [], first: Page? = nil) async throws -> [ProjectFile] {
        var result = [ProjectFile]()
        var query = project.map { ["project":$0.id] } ?? ["view":"base"]
        if !saved.isEmpty { query["saved"] = saved.sorted().joined(separator: ",") }
        var seen = Set<String>()
        while true {
            let next: String?
            if legacy {
                let page = try await read(LegacyPage.self, "api/artifacts/files", cookie, query)
                for item in page.files where Self.valid(item.id) {
                    let root = item.location.components(separatedBy: " › ").first
                    let matches = projects.filter { $0.name == root }
                    guard matches.count == 1, let group = matches.first,
                          project?.id == group.id || saved.contains(item.id) else { continue }
                    let ext = (item.name as NSString).pathExtension.lowercased()
                    guard Self.documentExtensions.contains(ext) else { continue }
                    let href = group.id == "system" ? "/projects" : "/custom/" + group.id.dropFirst(7)
                    result.append(ProjectFile(id: item.id, group: group.id, name: item.name, path: item.location,
                                              href: String(href), modified: 0, chart: ext == "nfchart", standard: false))
                }
                next = page.next
            } else {
                let page: Page
                if let first, seen.isEmpty { page = first }
                else { page = try await read(Page.self, "api/artifacts/library", cookie, query) }
                guard page.scope == accountScope else { throw URLError(.userAuthenticationRequired) }
                result += page.files.filter { file in
                    Self.valid(file.id) && (project.map { file.group == $0.id } ?? (file.standard || saved.contains(file.id)))
                }
                next = page.next
            }
            guard let next else { return result }
            guard seen.insert(next).inserted else { throw URLError(.cannotParseResponse) }
            query["after"] = next
        }
    }
    private static let documentExtensions: Set<String> = [
        "pdf","html","htm","xhtml","md","markdown","mdown","txt","csv","doc","docx","xls","xlsx","ppt","pptx",
        "hwp","hwpx","numbers","pages","key","nfchart","rtf"
    ]
    func load() async {
        loading = true
        ready = false
        directoryError = nil
        baseError = false
        completed = []
        groupFailures = []
        defer { if !Task.isCancelled { loading = false } }
        do {
            guard let cookie = await Self.cookie() else { throw URLError(.userAuthenticationRequired) }
            if sessionCookie != cookie { projects = []; files = []; preview = nil }
            // The base response also carries the picker labels. No project files are needed to open the list.
            let first = try? await read(Page.self, "api/artifacts/library", cookie, ["view":"base"], directory: true)
            let (scope, groups, fallback) = try await directory(cookie, first: first)
            try await Self.check(cookie)
            accountScope = scope
            legacy = fallback
            bind(scope, cookie: cookie)
            projects = groups
            do {
                let saved = prefs.moved.union(prefs.stars).union(prefs.trash)
                if let first {
                    files = first.files.filter { Self.valid($0.id) && $0.standard }
                }
                let reuse = saved.isSubset(of: files.map(\.id)) ? first : nil
                var base = try await (legacy ? legacyBase(cookie) : rows(cookie, saved: saved, first: reuse))
                if legacy && !saved.isEmpty {
                    let missing = saved.subtracting(base.map(\.id))
                    if !missing.isEmpty {
                        files = base
                        base += try await rows(cookie, saved: missing)
                    }
                }
                try await Self.check(cookie)
                files = base.sorted { $0.modified > $1.modified }
            } catch {
                try await Self.check(cookie)
                baseError = true
                files = files.filter { inLibrary($0) }
                if !legacy && files.isEmpty, let basic = try? await legacyBase(cookie) {
                    try await Self.check(cookie)
                    files = basic
                }
            }
            ready = true
        } catch {
            guard !Task.isCancelled else { return }
            files = []
            projects = []
            preview = nil
            directoryError = (error as? URLError)?.code == .userAuthenticationRequired
                ? "포털 로그인 상태를 확인하세요" : "프로젝트 목록을 불러오지 못했습니다"
            if let cookie = await Self.cookie(), let basic = try? await legacyBase(cookie),
               !Task.isCancelled, await Self.cookie() == cookie {
                bind(cookie, cookie: cookie)
                files = basic
            }
        }
    }
    func loadGroup(_ project: LibraryProject) async {
        guard ready, enabled(project.id), let cookie = sessionCookie else { return }
        groupFailures.remove(project.id)
        do {
            let found = try await rows(cookie, project: project)
            try await Self.check(cookie)
            guard !Task.isCancelled, ready, enabled(project.id), sessionCookie == cookie else { return }
            files.removeAll { $0.group == project.id && !inLibrary($0) }
            var ids = Set(files.map(\.id))
            files += found.filter { ids.insert($0.id).inserted }.sorted { $0.modified > $1.modified }
            completed.removeAll { $0 == project.id }
            completed.append(project.id)
        } catch {
            if !Task.isCancelled { groupFailures.insert(project.id) }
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
    var active: [LibraryProject] {
        let enabledGroups = pinned.filter { enabled($0.id) }
        return completed.compactMap { id in enabledGroups.first { $0.id == id } } +
            enabledGroups.filter { !completed.contains($0.id) }
    }
    func enabled(_ id: String) -> Bool { prefs.selected.contains(id) && !prefs.hidden.contains(id) }
    func select(_ id: String) {
        completed.removeAll { $0 == id }
        if enabled(id) { prefs.selected.remove(id) } else { prefs.selected.insert(id) }
        prefs.hidden.remove(id)
    }
    func toggle(_ id: String) {
        completed.removeAll { $0 == id }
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
    func inLibrary(_ file: ProjectFile) -> Bool { moved(file) || file.standard }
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

struct LibraryGroupTasks: View {
    let library: ProjectLibrary
    var body: some View {
        if library.ready {
            ForEach(library.active) { project in
                Color.clear.frame(width: 0, height: 0)
                    .task(id: library.attempts[project.id]) { await library.loadGroup(project) }
            }
        }
    }
}

struct LibraryGroupStatus: View {
    let library: ProjectLibrary
    let project: LibraryProject
    var body: some View {
        if library.groupFailures.contains(project.id) {
            Button("문서를 불러오지 못했습니다 · 다시 시도", systemImage: "arrow.clockwise") {
                library.attempts[project.id, default: 0] += 1
            }.padding(.vertical, 16)
        } else if !library.completed.contains(project.id) {
            HStack { ProgressView().controlSize(.small); Text("프로젝트 문서 검색 중") }.padding(.vertical, 16)
        } else {
            Text("표시할 문서가 없습니다").foregroundStyle(.secondary).padding(.vertical, 16)
        }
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
                if library.projects.isEmpty { Text(library.directoryError ?? (library.loading ? "불러오는 중" : "선택할 프로젝트가 없습니다")) }
                Divider()
                Button("새로고침", systemImage: "arrow.clockwise") { library.revision += 1 }
            } label: {
                Label("프로젝트 (일정관리)", systemImage: "calendar").font(.subheadline.weight(.semibold))
            }
            .fixedSize()
            #if os(iOS)
            .menuActionDismissBehavior(.disabled)
            #endif
            .disabled(library.loading && library.projects.isEmpty)
            if library.loading { ProgressView().controlSize(.small).accessibilityLabel("기본 파일 불러오는 중") }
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
