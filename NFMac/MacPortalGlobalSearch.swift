import AppKit
import SwiftUI
import WebKit

struct MacPortalSearchResult: Decodable, Identifiable {
    let id: String
    let title: String
    let kind: String
    var href: String?
    var parentTitle: String?
    var openInCurrentPane: Bool?
    var document: MacLocalPDFDocument?

    enum CodingKeys: String, CodingKey { case id, title, kind, href, parentTitle, openInCurrentPane }

    var label: String {
        switch kind {
        case "detail": "상세 제목"
        case "calendar": "달력 일정"
        case "menu", "library": "메뉴"
        case "pdf": "PDF"
        default: "문서"
        }
    }

    var symbol: String {
        switch kind {
        case "calendar": "calendar"
        case "menu", "library": "list.bullet"
        case "pdf": "doc.richtext"
        default: "doc.text"
        }
    }
}

private struct MacPortalSearchPage: Decodable {
    let items: [MacPortalSearchResult]
    let complete: Bool
}

private func normalizedPortalSearchTitle(_ text: String) -> String {
    text.precomposedStringWithCompatibilityMapping.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

private let portalSearchQueryLimit = 80

private func portalSearchPrefix(_ text: String, limit: Int = portalSearchQueryLimit) -> String {
    var remaining = limit
    return String(text.prefix { character in
        remaining -= String(character).utf16.count
        return remaining >= 0
    })
}

private func portalSearchDraft(_ query: String) -> (phrases: [String], draft: String) {
    let parts = query.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "，" }
    let phrases = parts.dropLast().map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    let draft = parts.last ?? ""
    return (phrases, String(parts.count > 1 ? draft.drop(while: \.isWhitespace) : draft))
}

private func normalizedPortalSearchQuery(_ query: String) -> String {
    let parts = normalizedPortalSearchTitle(query).split(separator: ",", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    return portalSearchPrefix(parts.drop(while: \.isEmpty).joined(separator: ","))
}

private func portalSearchTerms(_ query: String) -> [String] {
    if query.contains(",") {
        return query.split(separator: ",").map { $0.replacingOccurrences(of: " ", with: "") }.filter { !$0.isEmpty }
    }
    return query.split(separator: " ").map(String.init)
}

enum MacPortalRecentSearches {
    private static let key = "nf.mac.portal.recentSuccessfulSearches.v1"
    private static let limit = 5

    static func load() -> [String] {
        Array((UserDefaults.standard.stringArray(forKey: key) ?? []).prefix(limit))
    }

    static func record(_ query: String) {
        let display = portalSearchPrefix(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let term = normalizedPortalSearchQuery(display)
        guard !term.isEmpty else { return }
        let unique = load().filter { normalizedPortalSearchQuery($0) != term }
        UserDefaults.standard.set(Array(([display] + unique).prefix(limit)), forKey: key)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct MacPortalGlobalSearch: View {
    let webView: WKWebView?
    let repository: MacPDFLocalStorageRepository
    var includesLibrary: Bool
    @Binding var query: String
    let onOpen: (MacPortalSearchResult) async throws -> Void
    let onClose: () -> Void

    @FocusState private var focused: Bool
    @State private var history: [(query: String, page: MacPortalSearchPage)] = []
    @State private var recentSearches: [String] = []
    @State private var pdfs: [MacLocalPDFDocument] = []
    @State private var selection = 0
    @State private var busy = false
    @State private var loadError = ""
    @State private var openError = ""

    private var term: String { normalizedPortalSearchQuery(query) }
    private var exact: MacPortalSearchPage? { history.last { $0.query == term }?.page }
    private var coveringPage: MacPortalSearchPage? {
        let terms = portalSearchTerms(term)
        return history.last { entry in
            entry.query != term && entry.page.complete && portalSearchTerms(entry.query).allSatisfy { previous in
                terms.contains { $0.contains(previous) }
            }
        }?.page
    }
    private var ready: Bool { exact != nil || coveringPage != nil }

    private var results: [MacPortalSearchResult] {
        guard !term.isEmpty else { return [] }
        let terms = portalSearchTerms(term)
        func matches(_ title: String) -> Bool {
            let compact = normalizedPortalSearchTitle(title).replacingOccurrences(of: " ", with: "")
            return terms.allSatisfy { compact.contains($0) }
        }
        let library = includesLibrary && matches("파일 리스트 PDF 문서함")
            ? [MacPortalSearchResult(id: "pdf-library", title: "파일 리스트", kind: "library")] : []
        let local = pdfs.filter { matches($0.fileName) }.prefix(30).map {
            MacPortalSearchResult(id: "pdf:" + $0.id, title: $0.fileName, kind: "pdf", document: $0)
        }
        let current = exact
        let previous = (current == nil ? coveringPage?.items : nil) ?? history.filter { $0.query != term }.flatMap(\.page.items)
        let confirmed = current?.complete == true ? Set(current?.items.map { $0.href ?? $0.id } ?? []) : nil
        let kept = previous.filter { matches($0.title) && (confirmed?.contains($0.href ?? $0.id) ?? true) }
        var seen = Set<String>()
        return (kept + library + local + (current?.items ?? [])).filter { result in
            seen.insert(result.href ?? result.id).inserted
        }
    }

    var body: some View {
        let items = results
        let recent = term.isEmpty ? recentSearches : []
        let count = items.count + recent.count
        let active = min(selection, max(0, count - 1))
        ZStack {
            Color.black.opacity(0.36).contentShape(Rectangle()).onTapGesture { if !busy { onClose() } }
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    searchField(active: active, count: count) {
                        if items.indices.contains(active) { choose(items[active]) }
                        else if recent.indices.contains(active) { searchAgain(recent[active]) }
                    }
                    if !query.isEmpty {
                        Button { searchAgain("") } label: { Image(systemName: "xmark").frame(width: 26, height: 26) }
                            .buttonStyle(.plain).accessibilityLabel("검색어 지우기").disabled(busy)
                    }
                    MacNoteFreeMark(foreground: .primary)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }.padding(14)
                Divider()
                if !recent.isEmpty {
                    recentList(recent, active: active)
                } else if !items.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                    Button { choose(item) } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: item.symbol).frame(width: 17)
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.title).lineLimit(1)
                                                if let context = item.parentTitle, !context.isEmpty {
                                                    Text(context).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                                }
                                            }
                                            Spacer()
                                            Text(item.label).font(.caption).foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 10).frame(minHeight: 36)
                                        .background(index == active ? Color.primary.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain).disabled(busy).id(item.id)
                                }
                            }.padding(6)
                        }
                        .frame(height: min(360, CGFloat(items.count) * 44 + 12))
                        .onChange(of: active) { _, index in if items.indices.contains(index) { proxy.scrollTo(items[index].id) } }
                    }
                }
                if recent.isEmpty && (!openError.isEmpty || !loadError.isEmpty || term.isEmpty || !ready || items.isEmpty) {
                    Text(!openError.isEmpty ? openError : !loadError.isEmpty ? loadError : term.isEmpty ? "검색어를 입력하세요." : !ready ? (items.isEmpty ? "검색 중…" : "추가 결과 검색 중…") : "검색 결과가 없습니다.")
                        .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
            }
            .frame(maxWidth: 640)
            .background(MacPDFPanelSurface(radius: 12)).shadow(radius: 20, y: 10)
            .padding(24)
            .accessibilityIdentifier("workspace.globalSearch")
        }
        .onAppear {
            pdfs = repository.documents().filter { !$0.isDeleted }
            recentSearches = MacPortalRecentSearches.load()
            focused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: MacPDFLocalStorageRepository.didChangeNotification)) { _ in
            pdfs = repository.documents().filter { !$0.isDeleted }
        }
        .onChange(of: query) { _, _ in selection = 0; openError = ""; loadError = "" }
        .onExitCommand { if !busy { onClose() } }
        .task(id: term) { await lookup(term) }
    }

    private func searchField(active: Int, count: Int, onSubmit: @escaping () -> Void) -> some View {
        let input = portalSearchDraft(query)
        let text = Binding(get: { portalSearchDraft(query).draft }, set: updateSearchDraft)
        return VStack(alignment: .leading, spacing: 6) {
            if !input.phrases.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(Array(input.phrases.enumerated()), id: \.offset) { index, phrase in
                            HStack(spacing: 4) {
                                Text(phrase).lineLimit(1)
                                Button { removePhrase(index) } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                                        .frame(width: 20, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(phrase) 검색어 삭제")
                                .disabled(busy)
                            }
                            .font(.system(size: 12))
                            .padding(.leading, 8).padding(.trailing, 2)
                            .background(Color.primary.opacity(0.10), in: Capsule())
                            .help(phrase)
                        }
                    }
                }
                .frame(height: 24)
                .scrollIndicators(.hidden)
            }
            TextField(input.phrases.isEmpty ? "문서, 상세 제목, 달력 일정, 메뉴, PDF 검색" : "검색어 추가", text: text)
                .textFieldStyle(.plain).font(.system(size: 14)).focused($focused)
                .accessibilityLabel("전체 검색")
                .onSubmit(onSubmit)
                .onKeyPress(.downArrow) { move(1, active: active, count: count); return .handled }
                .onKeyPress(.upArrow) { move(-1, active: active, count: count); return .handled }
                .onKeyPress(.delete) {
                    guard !busy, input.draft.isEmpty, !input.phrases.isEmpty else { return .ignored }
                    removePhrase(input.phrases.count - 1)
                    return .handled
                }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func updateSearchDraft(_ value: String) {
        let existing = portalSearchDraft(query).phrases
        let prefix = (existing + [""]).joined(separator: ",")
        let added = portalSearchDraft(portalSearchPrefix(value, limit: portalSearchQueryLimit - prefix.utf16.count))
        query = (existing + added.phrases + [added.draft]).joined(separator: ",")
    }

    private func removePhrase(_ index: Int) {
        let input = portalSearchDraft(query)
        guard input.phrases.indices.contains(index) else { return }
        var phrases = input.phrases
        phrases.remove(at: index)
        searchAgain((phrases + [input.draft]).joined(separator: ","))
    }

    private func recentList(_ queries: [String], active: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("최근 검색어").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.vertical, 4)
            ForEach(Array(queries.enumerated()), id: \.element) { index, term in
                Button { searchAgain(term) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "clock").frame(width: 17).foregroundStyle(.secondary)
                        let input = portalSearchDraft(term)
                        Text((input.phrases + [input.draft]).filter { !$0.isEmpty }.joined(separator: ", ")).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).frame(minHeight: 36)
                    .background(index == active ? Color.primary.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(busy)
            }
        }.padding(6)
    }

    private func searchAgain(_ text: String) {
        guard !busy else { return }
        query = text
        focused = true
    }

    private func move(_ step: Int, active: Int, count: Int) {
        guard count > 0 else { return }
        selection = (active + step + count) % count
    }

    private func lookup(_ query: String) async {
        guard !query.isEmpty, !ready else { return }
        do {
            try await Task.sleep(for: .milliseconds(140))
            guard query == term, !ready else { return }
            guard let webView, let url = webView.url, url.scheme == "https", MacPortalConfig.isPortalURL(url) else {
                throw CocoaError(.fileReadNoPermission)
            }
            let value = try await webView.callAsyncJavaScript(
                """
                if (typeof window.__nfGlobalSearchPage === 'function') return await window.__nfGlobalSearchPage(query);
                if (typeof window.__nfGlobalSearch === 'function') return { items: await window.__nfGlobalSearch(query), complete: false };
                throw new Error('Search unavailable');
                """,
                arguments: ["query": query], in: nil, contentWorld: .page
            )
            try Task.checkCancellation()
            guard let records = value as? [String: Any] else { throw CocoaError(.coderInvalidValue) }
            let data = try JSONSerialization.data(withJSONObject: records)
            let page = try JSONDecoder().decode(MacPortalSearchPage.self, from: data)
            history = Array((history.filter { $0.query != query } + [(query, page)]).suffix(8))
        } catch {
            guard !Task.isCancelled else { return }
            loadError = "포털 검색을 불러오지 못했습니다."
        }
    }

    private func choose(_ item: MacPortalSearchResult) {
        guard !busy else { return }
        let submittedQuery = query
        busy = true; openError = ""
        Task {
            defer { busy = false }
            do {
                try await onOpen(item)
                MacPortalRecentSearches.record(submittedQuery)
                onClose()
            }
            catch { openError = error.localizedDescription }
        }
    }
}

/// A split workspace has two WebKit responders. The owning window handles the
/// shortcut before either pane or the PDF editor can consume it.
struct MacPortalSearchShortcut: NSViewRepresentable {
    let open: () -> Void
    let dismiss: () -> Bool

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ view: MonitorView, context: Context) { view.open = open; view.dismiss = dismiss }
    static func dismantleNSView(_ view: MonitorView, coordinator: ()) { view.stop() }

    final class MonitorView: NSView {
        var open: (() -> Void)?
        var dismiss: (() -> Bool)?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                if event.keyCode == 53, self.dismiss?() == true { return nil }
                let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                guard flags.contains(.command) != flags.contains(.control),
                      !flags.contains(.shift), !flags.contains(.option),
                      event.keyCode == 40 || event.charactersIgnoringModifiers?.lowercased() == "k" else { return event }
                self.open?()
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
}
