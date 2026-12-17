#if os(macOS)
import AppKit
#else
import UIKit
#endif
import PDFKit
import SwiftUI

/// Appearance-aware chrome shared by the native markup editors. Never recolor annotations.
enum PDFToolColors {
    private static func pair(_ day: UInt32, _ night: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? night : day
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
        #endif
    }

    static let bar = pair(0xffffff, 0x202226)
    static let panel = pair(0xffffff, 0x25272c)
    static let ink = pair(0x20242c, 0xf1f2f5)
    static let soft = pair(0x5b6370, 0xb4bac5)
    static let edge = pair(0xe3e6ea, 0x3a3d43)
    static let field = pair(0xeff1f5, 0x32353b)
    static let preview = pair(0xf7f9fc, 0x1b1d21)
    static let accent = Color.accentColor
    static let selected = Color.accentColor.opacity(0.16)
}

struct PDFDocumentIcon: Identifiable {
    let id: String
    let label: String
    var englishName: String { id.replacingOccurrences(of: ".", with: " ") }

    private init(_ id: String, _ label: String) {
        self.id = id
        self.label = label
    }

    static let defaultID = "doc.text"
    static let catalog: [Self] = [
        .init(defaultID, "문서 텍스트"), .init("doc", "파일"), .init("doc.badge.plus", "새 문서 추가"),
        .init("doc.on.doc", "복사 복제"), .init("doc.text.magnifyingglass", "문서 검색"),
        .init("folder", "폴더"), .init("folder.badge.plus", "새 폴더"),
        .init("tray", "보관함"), .init("archivebox", "아카이브 저장"), .init("paperclip", "첨부"),
        .init("book.closed", "책"), .init("book", "열린 책"), .init("bookmark", "북마크"),
        .init("note.text", "노트 메모"), .init("square.and.pencil", "편집 자유노트"),
        .init("pencil", "연필"), .init("highlighter", "형광펜"), .init("scribble", "필기"),
        .init("list.bullet", "목록 글머리"), .init("list.number", "번호 목록"),
        .init("list.bullet.clipboard", "클립보드 목록"), .init("checklist", "할 일 체크리스트"),
        .init("checkmark.seal", "인증 승인"), .init("checkmark.circle", "완료 체크"),
        .init("plus.circle", "추가"), .init("xmark.circle", "취소 삭제"),
        .init("exclamationmark.triangle", "경고 주의"), .init("info.circle", "정보 안내"),
        .init("questionmark.circle", "도움말 질문"), .init("flag", "깃발 중요"),
        .init("star", "별 즐겨찾기"), .init("heart", "하트 좋아요"), .init("pin", "핀 고정"),
        .init("bell", "벨 알림"), .init("bell.badge", "새 알림"), .init("alarm", "알람"),
        .init("timer", "타이머"), .init("stopwatch", "초시계"), .init("clock", "시간 시계"),
        .init("calendar", "달력 일정"), .init("calendar.badge.checkmark", "일정 체크"),
        .init("link", "링크 연결"), .init("point.3.connected.trianglepath.dotted", "연결 흐름"),
        .init("arrow.triangle.branch", "분기 인터페이스"), .init("arrow.triangle.merge", "병합"),
        .init("arrow.left.arrow.right", "교환 양방향"), .init("arrow.clockwise", "새로고침 갱신"),
        .init("square.and.arrow.up", "공유 업로드"), .init("square.and.arrow.down", "저장 다운로드"),
        .init("magnifyingglass", "확대경 검색"), .init("house", "홈 집"),
        .init("gearshape", "설정 톱니"), .init("slider.horizontal.3", "조정 도구"),
        .init("wand.and.stars", "마법봉 효과"), .init("sparkles", "반짝임"),
        .init("paperplane", "종이비행기 보내기"), .init("airplane", "비행기"),
        .init("bolt", "번개"), .init("flame", "불꽃"), .init("lightbulb", "아이디어 전구"),
        .init("target", "목표 타깃"), .init("globe", "지구 웹"), .init("location", "위치"),
        .init("map", "지도"), .init("person", "사용자 담당자"), .init("person.2", "팀 사용자"),
        .init("person.crop.circle", "프로필"), .init("person.badge.plus", "사용자 추가"),
        .init("bubble.left", "대화 채팅 댓글"), .init("bubble.left.and.bubble.right", "말풍선 대화"),
        .init("envelope", "메일 이메일"), .init("phone", "전화"),
        .init("photo", "사진 이미지"), .init("camera", "카메라"),
        .init("video", "비디오 동영상"), .init("play.rectangle", "재생 영상"),
        .init("mic", "마이크 음성"), .init("headphones", "헤드폰"),
        .init("rectangle.3.group", "대시보드 레이아웃"), .init("square.grid.2x2", "격자 타일"),
        .init("tablecells", "표 테이블"), .init("chart.bar", "막대 차트 그래프"),
        .init("chart.line.uptrend.xyaxis", "꺾은선 그래프 추이"), .init("chart.pie", "원형 차트"),
        .init("waveform.path.ecg", "활동 신호"), .init("desktopcomputer", "컴퓨터 PC"),
        .init("laptopcomputer", "노트북"), .init("iphone", "휴대폰 아이폰"),
        .init("server.rack", "서버"), .init("externaldrive", "드라이브 저장소"),
        .init("cylinder", "데이터베이스 DB"), .init("chevron.left.forwardslash.chevron.right", "코드 개발"),
        .init("terminal", "터미널 콘솔"), .init("network", "네트워크 인터넷"),
        .init("wifi", "와이파이"), .init("cloud", "클라우드"),
        .init("lock", "자물쇠 잠금"), .init("key", "열쇠 인증 키"),
        .init("shield", "방패 보안"), .init("shield.checkered", "보호 보안"),
        .init("cart", "장바구니 구매"), .init("creditcard", "신용카드 결제"),
        .init("wonsign.circle", "원화 비용"), .init("briefcase", "업무 가방"),
        .init("cross.case", "의료 보험"), .init("building.2", "빌딩 회사"),
        .init("hammer", "망치 작업"), .init("wrench.and.screwdriver", "공구 장비"),
        .init("scissors", "가위 자르기"), .init("trash", "휴지통 삭제"),
    ].filter {
        #if os(macOS)
        NSImage(systemSymbolName: $0.id, accessibilityDescription: nil) != nil
        #else
        UIImage(systemName: $0.id) != nil
        #endif
    }

    static let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })

    static func matching(_ query: String) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return catalog.filter { icon in
            let keywords = "\(icon.id) \(icon.englishName) \(icon.label)"
            return words.allSatisfy { keywords.localizedStandardContains(String($0)) }
        }
    }
}

struct PDFDocumentMarkerStyle: Codable, Equatable {
    private static let defaultsKey = "nf.mac.pdf.documentMarkerStyle"
    private static let recentsKey = "nf.mac.pdf.documentMarkerRecentIcons"
    static let lineWidths = 0.5...12.0
    static let queryNames: Set<String> = ["markerIcon", "markerColor", "markerLineColor", "markerLineWidth"]
    var icon = PDFDocumentIcon.defaultID
    var rgb: UInt32?
    var lineRGB: UInt32?
    private var storedLineWidth: Double?

    init(icon: String = PDFDocumentIcon.defaultID, rgb: UInt32? = nil, lineRGB: UInt32? = nil, lineWidth: Double = 1.5) {
        self.icon = PDFDocumentIcon.byID[icon] == nil ? PDFDocumentIcon.defaultID : icon
        self.rgb = rgb.flatMap { $0 <= 0xFFFFFF ? $0 : nil }
        self.lineRGB = lineRGB.flatMap { $0 <= 0xFFFFFF ? $0 : nil }
        self.lineWidth = lineWidth
    }

    var lineWidth: Double {
        get { storedLineWidth.flatMap { Self.lineWidths.contains($0) ? $0 : nil } ?? 1.5 }
        set { storedLineWidth = Self.lineWidths.contains(newValue) && newValue != 1.5 ? newValue : nil }
    }

    init(query: [URLQueryItem]) {
        let name = query.first { $0.name == "markerIcon" }?.value ?? PDFDocumentIcon.defaultID
        func color(_ key: String) -> UInt32? {
            query.first { $0.name == key }?.value.flatMap { $0.count == 6 ? UInt32($0, radix: 16) : nil }
        }
        let width = query.first { $0.name == "markerLineWidth" }?.value.flatMap(Double.init) ?? 1.5
        self.init(icon: name, rgb: color("markerColor"), lineRGB: color("markerLineColor"), lineWidth: width)
    }

    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if icon != PDFDocumentIcon.defaultID { items.append(.init(name: "markerIcon", value: icon)) }
        if let rgb { items.append(.init(name: "markerColor", value: String(format: "%06X", rgb))) }
        if let lineRGB { items.append(.init(name: "markerLineColor", value: String(format: "%06X", lineRGB))) }
        if lineWidth != 1.5 { items.append(.init(name: "markerLineWidth", value: String(lineWidth))) }
        return items
    }

    var background: Color {
        Self.color(rgb)
    }

    var lineColor: Color { Self.color(lineRGB) }

    private static func color(_ rgb: UInt32?) -> Color {
        guard let rgb else { return .accentColor }
        let (red, green, blue) = components(rgb)
        return Color(.sRGB, red: red, green: green, blue: blue)
    }

    var foreground: Color {
        guard let rgb else { return .white }
        let (red, green, blue) = Self.components(rgb)
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return luminance > 0.179 ? .black : .white
    }

    private static func components(_ rgb: UInt32) -> (Double, Double, Double) {
        (Double((rgb >> 16) & 255) / 255, Double((rgb >> 8) & 255) / 255, Double(rgb & 255) / 255)
    }

    static func rgb(_ color: Color) -> UInt32? {
        #if os(macOS)
        guard let value = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let (red, green, blue) = (value.redComponent, value.greenComponent, value.blueComponent)
        #else
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        #endif
        func component(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return component(red) << 16 | component(green) << 8 | component(blue)
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: defaultsKey), let stored = try? JSONDecoder().decode(Self.self, from: data) else { return .init() }
        return .init(icon: stored.icon, rgb: stored.rgb, lineRGB: stored.lineRGB, lineWidth: stored.lineWidth)
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    static func recentIcons(from defaults: UserDefaults = .standard) -> [String] {
        (defaults.stringArray(forKey: recentsKey) ?? []).filter { PDFDocumentIcon.byID[$0] != nil }
    }

    static func rememberIcon(_ icon: String, in defaults: UserDefaults = .standard) -> [String] {
        let updated = Array(([icon] + recentIcons(from: defaults).filter { $0 != icon }).prefix(12))
        defaults.set(updated, forKey: recentsKey)
        return updated
    }
}

struct PDFDocumentMarkerView: View {
    let style: PDFDocumentMarkerStyle
    let size: CGFloat

    var body: some View {
        Image(systemName: style.icon)
            .font(.system(size: max(8, size * 0.59), weight: .semibold))
            .foregroundStyle(style.foreground)
            .frame(width: size, height: size)
            .background(style.background, in: RoundedRectangle(cornerRadius: size * 0.23))
            .accessibilityHidden(true)
    }
}

/// The editor draws an interactive SwiftUI marker. A standard PDF reader needs
/// the same marker as the appearance of the link annotation.
enum PDFDocumentMarkerAppearance {
    private static let markerContents = "nf-note-marker"

    static func linkURL(for annotation: PDFAnnotation) -> URL? {
        guard let url = annotation.url ?? (annotation.action as? PDFActionURL)?.url,
              url.scheme == "https", url.path == "/pdf-free-note" else { return nil }
        guard annotation.contents == markerContents,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var query = parts.queryItems ?? []
        if !query.contains(where: { $0.name == "marker" && $0.value == "1" }) {
            query.removeAll { $0.name == "marker" }
            query.append(.init(name: "marker", value: "1"))
            parts.queryItems = query
        }
        return parts.url ?? url
    }

    static func isDocumentMarker(_ annotation: PDFAnnotation) -> Bool {
        linkURL(for: annotation).flatMap(markerStyle(for:)) != nil
    }

    private static func markerStyle(for url: URL) -> PDFDocumentMarkerStyle? {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.contains(where: { $0.name == "marker" && $0.value == "1" }) else { return nil }
        return PDFDocumentMarkerStyle(query: query)
    }

    @MainActor
    static func embed(in data: Data) -> Data? {
        guard let document = PDFDocument(data: data) else { return nil }
        var changed = false
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            for link in page.annotations {
                guard let url = linkURL(for: link), let style = markerStyle(for: url) else { continue }
                let renderer = ImageRenderer(content: PDFDocumentMarkerView(style: style, size: 64))
                renderer.scale = 2
                guard let image = renderer.cgImage else { return nil }
                let marker = AppearanceLink(bounds: link.bounds, forType: .link, withProperties: nil)
                marker.image = image
                configure(marker, url: url)
                page.removeAnnotation(link)
                page.addAnnotation(marker)
                changed = true
            }
        }
        return changed ? document.dataRepresentation() : data
    }

    /// Keep the link, bounds and style editable when an exported PDF is opened
    /// again in NF. The editor supplies the appearance at its own display scale.
    static func removeStoredAppearance(on page: PDFPage) {
        for annotation in page.annotations where annotation.hasAppearanceStream {
            guard let url = linkURL(for: annotation), markerStyle(for: url) != nil else { continue }
            let link = PDFAnnotation(bounds: annotation.bounds, forType: .link, withProperties: nil)
            configure(link, url: url)
            page.removeAnnotation(annotation)
            page.addAnnotation(link)
        }
    }

    private static func configure(_ annotation: PDFAnnotation, url: URL) {
        let border = PDFBorder()
        border.lineWidth = 0
        annotation.border = border
        annotation.contents = markerContents
        annotation.action = PDFActionURL(url: url)
    }

    private final class AppearanceLink: PDFAnnotation {
        var image: CGImage?

        override func draw(with box: PDFDisplayBox, in context: CGContext) {
            guard let image else { return }
            let size = min(bounds.width, bounds.height)
            context.draw(image, in: CGRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2,
                                           width: size, height: size))
        }
    }
}

struct PDFDocumentToolOptions: View {
    @Binding var style: PDFDocumentMarkerStyle
    let recent: [String]
    let onChooseIcon: (String) -> Void
    @State private var query = ""
    @State private var page = 0
    private let pageSize = 24
    private let iconColumns = [GridItem(.adaptive(minimum: 34, maximum: 48), spacing: 4)]
    private let colors: [(String, UInt32)] = [
        ("회색", 0x59616C), ("보라", 0x8653DF), ("남색", 0x405FDB), ("청록", 0x0C766F),
        ("녹색", 0x16714E), ("연두", 0x5D9200), ("노랑", 0xCB8B04), ("주황", 0xD84C05),
        ("빨강", 0xB4261D), ("분홍", 0xD8246D), ("자주", 0x7436D6), ("하늘", 0x0A8DAA),
        ("파랑", 0x265ED5), ("올리브", 0x4D760E), ("황토", 0x986007), ("갈색", 0xAC400C),
        ("진분홍", 0xB91544), ("진보라", 0x642DC0), ("차콜", 0x374251),
    ]

    private var tile: Color { PDFToolColors.field }

    var body: some View {
        let results = PDFDocumentIcon.matching(query)
        let pages = max(1, (results.count + pageSize - 1) / pageSize)
        let recentIcons = recent.compactMap { PDFDocumentIcon.byID[$0] }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                PDFDocumentMarkerView(style: style, size: 34)
                Rectangle().fill(style.lineColor).frame(width: 48, height: style.lineWidth)
            }
                .frame(maxWidth: .infinity, minHeight: 82)
                .pdfPreviewSurface()
                .accessibilityLabel("선택한 문서 아이콘 미리보기")
            HStack {
                Text("연결선 색상").font(.caption.weight(.medium))
                Spacer()
                Button("테마 기본") { style.lineRGB = nil }
                    .disabled(style.lineRGB == nil).font(.caption)
                ColorPicker("연결선 색상", selection: Binding(get: { style.lineColor }, set: { style.lineRGB = PDFDocumentMarkerStyle.rgb($0) }),
                            supportsOpacity: false)
                    .labelsHidden().accessibilityLabel("사용자 지정 연결선 색상")
            }
            Stepper(value: $style.lineWidth, in: PDFDocumentMarkerStyle.lineWidths, step: 0.5) {
                Text("연결선 두께 \(style.lineWidth, specifier: "%.1f") pt").font(.caption.weight(.medium))
            }
            Divider()
            if !recentIcons.isEmpty {
                Text("최근 사용").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                iconGrid(recentIcons)
                Divider()
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("아이콘 검색 (영문 이름 / 주요 한글명)", text: $query)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("pdf.document.iconSearch")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("검색어 지우기")
                }
            }
            .padding(8)
            .background(tile, in: RoundedRectangle(cornerRadius: 6))
            if results.isEmpty {
                Text("검색 결과가 없습니다.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                iconGrid(Array(results.dropFirst(min(page, pages - 1) * pageSize).prefix(pageSize)))
                if pages > 1 {
                    HStack {
                        Button { page -= 1 } label: { Image(systemName: "chevron.left").frame(width: 26, height: 24) }
                            .disabled(page == 0).accessibilityLabel("이전 아이콘 페이지")
                        Text("\(page + 1) / \(pages)").font(.caption.monospacedDigit())
                        Button { page += 1 } label: { Image(systemName: "chevron.right").frame(width: 26, height: 24) }
                            .disabled(page + 1 >= pages).accessibilityLabel("다음 아이콘 페이지")
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
            }
            Divider()
            HStack {
                Text("아이콘 색상").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                ColorPicker("사용자 지정 색상", selection: Binding(get: { style.background }, set: { style.rgb = PDFDocumentMarkerStyle.rgb($0) }),
                            supportsOpacity: false)
                    .labelsHidden().accessibilityLabel("사용자 지정 아이콘 색상")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 30, maximum: 44), spacing: 4)], spacing: 7) {
                swatch("기본 테마 색상", rgb: nil)
                ForEach(colors, id: \.1) { name, rgb in swatch(name, rgb: rgb) }
            }
        }
        .onChange(of: query) { _, _ in page = 0 }
    }

    private func iconGrid(_ icons: [PDFDocumentIcon]) -> some View {
        LazyVGrid(columns: iconColumns, spacing: 5) {
            ForEach(icons) { icon in
                Button { onChooseIcon(icon.id) } label: {
                    Image(systemName: icon.id).font(.system(size: 16, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(style.icon == icon.id ? Color.accentColor.opacity(0.18) : tile,
                                    in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(style.icon == icon.id ? Color.accentColor : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(icon.label + " (" + icon.englishName + ")")
                .accessibilityLabel(icon.label)
                .accessibilityAddTraits(style.icon == icon.id ? .isSelected : [])
            }
        }
    }

    private func swatch(_ name: String, rgb: UInt32?) -> some View {
        Button { style.rgb = rgb } label: {
            Circle()
                .fill(PDFDocumentMarkerStyle(rgb: rgb).background)
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(Color.secondary.opacity(0.4)))
                .overlay {
                    if style.rgb == rgb {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                            .foregroundStyle(PDFDocumentMarkerStyle(rgb: rgb).foreground)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(style.rgb == rgb ? .isSelected : [])
    }
}

extension View {
    func pdfPreviewSurface() -> some View {
        background {
            Canvas { context, size in
                for x in stride(from: CGFloat(7), to: size.width, by: 13) {
                    for y in stride(from: CGFloat(6), to: size.height, by: 13) {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(PDFToolColors.soft.opacity(0.19)))
                    }
                }
            }.background(PDFToolColors.preview)
        }.clipShape(RoundedRectangle(cornerRadius: 9))
    }
}

struct PDFToolColorLabel: View {
    let title: String
    let color: Color
    @Environment(\.self) private var environment
    var body: some View {
        HStack(spacing: 8) {
            let resolved = color.resolve(in: environment)
            let clear = resolved.opacity == 0
            RoundedRectangle(cornerRadius: 5)
                .fill(clear ? PDFToolColors.preview : Color(.sRGB, red: Double(resolved.red), green: Double(resolved.green), blue: Double(resolved.blue)))
                .overlay {
                    if clear {
                        Path { path in
                            path.move(to: CGPoint(x: 2, y: 18))
                            path.addLine(to: CGPoint(x: 22, y: 2))
                        }.stroke(Color(red: 0.98, green: 0.41, blue: 0.37), lineWidth: 2)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.gray.opacity(0.4)))
                .frame(width: 24, height: 20)
            Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium))
                .foregroundStyle(PDFToolColors.soft).frame(width: 14, height: 14)
        }
        .padding(.horizontal, 10)
        #if os(macOS)
        .frame(minHeight: 38)
        #else
        .frame(minHeight: 44)
        #endif
        .foregroundStyle(PDFToolColors.ink)
        .background(PDFToolColors.field, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
    }
}

struct PDFNeonSample: View {
    let kind: String
    let color: Color
    let width: CGFloat
    let rounded: Bool

    var body: some View {
        Canvas { context, size in
            let x = (size.width - min(size.width, 300)) / 2
            context.translateBy(x: x, y: (size.height - 80) / 2)
            context.scaleBy(x: min(1, size.width / 300), y: 1)
            var path = Path()
            switch kind {
            case "box":
                path.addRect(CGRect(x: 78, y: 18, width: 144, height: 44))
            case "arrow":
                path.move(to: CGPoint(x: 65, y: 40))
                path.addLine(to: CGPoint(x: 235, y: 40))
                path.move(to: CGPoint(x: 213, y: 21))
                path.addLine(to: CGPoint(x: 235, y: 40))
                path.addLine(to: CGPoint(x: 213, y: 59))
            default:
                path.move(to: CGPoint(x: 48, y: 52))
                path.addCurve(to: CGPoint(x: 252, y: 23), control1: CGPoint(x: 120, y: 6), control2: CGPoint(x: 160, y: 72))
            }
            context.addFilter(.shadow(color: color, radius: 4))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: min(14, max(0.5, width)),
                                                                        lineCap: rounded ? .round : .butt, lineJoin: .round))
        }
    }
}

nonisolated enum PDFStickerPattern: String, CaseIterable, Codable, Sendable {
    case flower, heart, star, character, fruit, check, ribbon, solid

    var title: String {
        switch self {
        case .flower: "플라워"
        case .heart: "하트"
        case .star: "스타"
        case .character: "캐릭터"
        case .fruit: "과일"
        case .check: "체크"
        case .ribbon: "리본"
        case .solid: "기본"
        }
    }

    // Earlier ink annotations stored just the numeric radius.
    static func metadata(_ contents: String?) -> (roundness: Double, pattern: Self) {
        let fields = (contents ?? "").split(separator: "|", maxSplits: 1)
        let radius = fields.first.flatMap { Double($0) } ?? PDFStickerTape.defaultRoundness
        return (radius, fields.count == 2 ? Self(rawValue: String(fields[1])) ?? .flower : .flower)
    }

    func metadata(roundness: Double) -> String {
        self == .flower ? String(roundness) : String(roundness) + "|" + rawValue
    }
}

/// The solid stroke always covers the document. Only the printed decoration uses alpha.
nonisolated enum PDFStickerTape {
    static let palette: [UInt32] = [0xf29db5, 0xf6b18c, 0xf2cc72, 0x78cdb0, 0x83bfee, 0xb49ae8, 0x8290c8]
    static let defaultRoundness = 40.0

    private static let tiles: [PDFStickerPattern: CGImage] = {
        var tiles = [PDFStickerPattern: CGImage]()
        for pattern in PDFStickerPattern.allCases where pattern != .solid {
            tiles[pattern] = printTile(pattern)
        }
        return tiles
    }()

    private static func printTile(_ pattern: PDFStickerPattern) -> CGImage? {
        guard let c = CGContext(data: nil, width: 240, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        c.scaleBy(x: 4, y: 4)
        func color(_ rgb: UInt32, _ alpha: CGFloat = 1) {
            c.setFillColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: alpha)
        }
        func dot(_ rgb: UInt32, _ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat? = nil) {
            color(rgb)
            let h = ry ?? rx
            c.fillEllipse(in: CGRect(x: x-rx, y: y-h, width: rx*2, height: h*2))
        }
        func polygon(_ rgb: UInt32, _ xy: [CGFloat], _ alpha: CGFloat = 1) {
            color(rgb, alpha)
            c.move(to: CGPoint(x: xy[0], y: xy[1]))
            for i in stride(from: 2, to: xy.count, by: 2) {
                c.addLine(to: CGPoint(x: xy[i], y: xy[i+1]))
            }
            c.closePath()
            c.fillPath()
        }
        switch pattern {
        case .flower:
            dot(0xfffaf5, 16.8, 15, 2.65)
            dot(0xfffaf5, 14.9, 18.29, 2.65)
            dot(0xfffaf5, 11.1, 18.29, 2.65)
            dot(0xfffaf5, 9.2, 15, 2.65)
            dot(0xfffaf5, 11.1, 11.71, 2.65)
            dot(0xfffaf5, 14.9, 11.71, 2.65)
            dot(0xffba4a, 13, 15, 2.45)
            polygon(0xfffaf5, [40, 7, 41, 11, 45, 12, 41, 13, 40, 17, 39, 13, 35, 12, 39, 11])
            polygon(0xfffaf5, [29, 21, 30, 23, 32, 24, 30, 25, 29, 27, 28, 25, 26, 24, 28, 23])
            dot(0xfffaf5, 28, 6, 1.5)
            dot(0xfffaf5, 52, 21, 1.8)
            dot(0xfffaf5, 3, 25, 1.2)
        case .heart:
            dot(0xfff9ef, 11.16, 14, 4.8)
            dot(0xfff9ef, 18.84, 14, 4.8)
            polygon(0xfff9ef, [6.984, 16.4, 23.016, 16.4, 15, 24.08])
            dot(0xdb4168, 40.92, 14, 3.85)
            dot(0xdb4168, 47.08, 14, 3.85)
            polygon(0xdb4168, [37.5705, 15.925, 50.4295, 15.925, 44, 22.085])
            dot(0xff88a4, 10, 13, 1.45)
            dot(0xfff9ef, 30, 7, 1.6)
            dot(0xfff9ef, 53, 23, 1.45)
            dot(0xfff9ef, 3, 21, 1.2)
        case .star:
            polygon(0xffda58, [14, 5, 16.9, 11, 23.5, 11.9, 18.7, 16.5, 19.9, 23.1, 14, 19.9, 8.1, 23.1, 9.3, 16.5, 4.5, 11.9, 11.1, 11])
            polygon(0xfffaf3, [42, 6, 44.3, 10.8, 49.6, 11.5, 45.7, 15.2, 46.7, 20.5, 42, 17.9, 37.3, 20.5, 38.3, 15.2, 34.4, 11.5, 39.7, 10.8])
            polygon(0xfffaf3, [29, 2, 30, 6, 34, 7, 30, 8, 29, 12, 28, 8, 24, 7, 28, 6])
            dot(0xfffaf3, 29, 22, 1.4)
            dot(0xfffaf3, 54, 5, 1.25)
            dot(0xfffaf3, 55, 21, 2)
        case .character:
            dot(0xae653d, 9, 10, 4.2)
            dot(0xae653d, 21, 10, 4.2)
            dot(0xeaa467, 15, 16, 10, 8.6)
            dot(0xfff1d9, 15, 19, 4, 3)
            dot(0xfffbf5, 41, 10, 3, 7.8)
            dot(0xfffbf5, 49, 10, 3, 7.8)
            dot(0xff99ae, 41, 9, 1.15, 4.6)
            dot(0xff99ae, 49, 9, 1.15, 4.6)
            dot(0xfffbf5, 45, 18, 9.4, 7.6)
            dot(0x4b3033, 11.3, 15, 1.15)
            dot(0x4b3033, 18.7, 15, 1.15)
            dot(0x4b3033, 15, 17.2, 1.5, 1.05)
            dot(0xff8198, 9, 17.6, 1.65, 1)
            dot(0xff8198, 21, 17.6, 1.65, 1)
            dot(0x4b3033, 41.3, 17, 1.15)
            dot(0x4b3033, 48.7, 17, 1.15)
            dot(0x4b3033, 45, 19.2, 1.5, 1.05)
            dot(0xff8198, 39, 19.6, 1.65, 1)
            dot(0xff8198, 51, 19.6, 1.65, 1)
            dot(0xfffaf5, 30, 7, 1.5)
            dot(0xfffaf5, 57, 23, 1.5)
        case .fruit:
            dot(0xfb475a, 14, 15, 8.8, 7.4)
            polygon(0xfb475a, [6, 18, 22, 18, 16, 25, 12, 25])
            polygon(0x258758, [14, 12, 7, 9, 12, 8, 10, 4, 15, 7, 19, 4, 17, 8, 22, 9, 16, 12])
            dot(0xfff2b3, 10, 14, 0.8, 1.2)
            dot(0xfff2b3, 17, 14, 0.8, 1.2)
            dot(0xfff2b3, 14, 17, 0.8, 1.2)
            dot(0xfff2b3, 9, 18, 0.8, 1.2)
            dot(0xfff2b3, 18, 19, 0.8, 1.2)
            dot(0xfff2b3, 13, 21, 0.8, 1.2)
            polygon(0x258758, [37, 18, 45, 5, 47, 5, 52, 19, 50, 19, 46, 8, 39, 19])
            dot(0x258758, 41, 6, 5, 2.2)
            dot(0xd32053, 38, 19, 5.7)
            dot(0xfd385c, 51, 19, 5.8)
            dot(0xfffaf5, 36, 17, 1.4)
            dot(0xfffaf5, 49, 17, 1.4)
            dot(0xfffaf5, 27, 8, 1.6)
            dot(0xfffaf5, 26, 23, 1.2)
        case .check:
            polygon(0xffffff, [0, 0, 7.5, 0, 7.5, 30, 0, 30], 0.38)
            polygon(0xffffff, [15, 0, 22.5, 0, 22.5, 30, 15, 30], 0.38)
            polygon(0xffffff, [30, 0, 37.5, 0, 37.5, 30, 30, 30], 0.38)
            polygon(0xffffff, [45, 0, 52.5, 0, 52.5, 30, 45, 30], 0.38)
            polygon(0xffffff, [0, 0, 60, 0, 60, 7.5, 0, 7.5], 0.38)
            polygon(0xffffff, [0, 15, 60, 15, 60, 22.5, 0, 22.5], 0.38)
        case .ribbon:
            for i in 0..<12 {
                let x = 2.5 + CGFloat(i) * 5
                dot(0xfff9f2, x, 2, 2.6)
                dot(0xfff9f2, x, 28, 2.6)
            }
            polygon(0xd9406c, [15, 14, 7, 8, 4, 9, 4, 17, 7, 18, 12, 16, 8, 23, 13, 22, 15, 17, 17, 22, 22, 23, 18, 16, 23, 18, 26, 17, 26, 9, 23, 8])
            dot(0xff97ae, 15, 14, 2.7)
            polygon(0xfff9f2, [45, 14, 37, 8, 34, 9, 34, 17, 37, 18, 42, 16, 38, 23, 43, 22, 45, 17, 47, 22, 52, 23, 48, 16, 53, 18, 56, 17, 56, 9, 53, 8])
            dot(0xff97ae, 45, 14, 2.7)
        case .solid: return nil
        }
        return c.makeImage()
    }

    static func draw(in c: CGContext, path: CGPath, color: CGColor, width: CGFloat, roundness: Double, pattern: PDFStickerPattern) {
        guard let solid = color.copy(alpha: 1), let ends = tangents(path) else { return }
        c.saveGState()
        defer { c.restoreGState() }
        c.setStrokeColor(solid)
        c.setFillColor(solid)
        c.setLineDash(phase: 0, lengths: [])
        c.setLineWidth(width)
        c.setLineCap(.butt)
        c.setLineJoin(.round)
        c.addPath(path)
        c.strokePath()
        let radius = width * min(100, max(0, roundness)) / 200
        if radius > 0 {
            let rect = CGRect(x: -radius, y: -width/2, width: radius*2, height: width)
            for (p,q) in ends {
                c.saveGState()
                c.translateBy(x: p.x, y: p.y)
                c.rotate(by: atan2(q.y-p.y, q.x-p.x))
                c.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
                c.fillPath()
                c.restoreGState()
            }
        }
        guard pattern != .solid, let tile = tiles[pattern] else { return }
        c.addPath(path)
        c.replacePathWithStrokedPath()
        c.clip()
        let h = min(36, max(15, width * 0.92))
        let origin = ends[0].0
        c.draw(tile, in: CGRect(x: origin.x, y: origin.y-h/2, width: h*2, height: h), byTiling: true)
    }

    /// Use the first and last non-zero tangents, including curved Apple Pencil paths.
    private static func tangents(_ path: CGPath) -> [(CGPoint, CGPoint)]? {
        var first: CGPoint?, second: CGPoint?, beforeLast: CGPoint?, last: CGPoint?
        path.applyWithBlock { element in
            let item = element.pointee
            let count = item.type == .addCurveToPoint ? 3 : item.type == .addQuadCurveToPoint ? 2 : item.type == .closeSubpath ? 0 : 1
            for i in 0..<count {
                let point = item.points[i]
                if point == last { continue }
                if first == nil { first = point } else if second == nil { second = point }
                beforeLast = last
                last = point
            }
        }
        guard let first, let last else { return nil }
        return [(first, second ?? last), (last, beforeLast ?? first)]
    }
}

struct PDFStickerSample: View {
    let color: Color
    let width: CGFloat
    let roundness: Double
    let pattern: PDFStickerPattern
    var compact = false
    var body: some View {
        Canvas { graphics, size in
            let path = CGMutablePath()
            let inset = compact ? CGFloat(5) : min(size.width/3, max(28, width/2 + 5))
            path.move(to: CGPoint(x: inset, y: size.height/2))
            path.addLine(to: CGPoint(x: size.width-inset, y: size.height/2))
            #if os(macOS)
            let base = NSColor(color).cgColor
            #else
            let base = UIColor(color).cgColor
            #endif
            graphics.withCGContext {
                PDFStickerTape.draw(in: $0, path: path, color: base, width: min(width, size.height-4), roundness: roundness, pattern: pattern)
            }
        }
    }
}


struct PDFStickerPatternPicker: View {
    @Binding var selection: PDFStickerPattern
    let color: Color

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(PDFStickerPattern.allCases, id: \.self) { pattern in
                let active = selection == pattern
                let label = VStack(spacing: 3) {
                    PDFStickerSample(color: color, width: 20, roundness: 40, pattern: pattern, compact: true)
                        .frame(height: 24)
                    Text(pattern.title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 3).padding(.vertical, 5)
                .foregroundStyle(active ? PDFToolColors.accent : PDFToolColors.ink)
                .background(active ? PDFToolColors.selected : PDFToolColors.field, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? PDFToolColors.accent : .clear))
                .contentShape(Rectangle())
                #if os(macOS)
                label.accessibilityHidden(true).overlay {
                    MacPDFActionButton(title: "", identifier: "pdf.sticker." + pattern.rawValue,
                                       accessibilityTitle: pattern.title + (active ? " 선택됨" : "")) {
                        selection = pattern
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                #else
                Button { selection = pattern } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(pattern.title)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("pdf.sticker." + pattern.rawValue)
                #endif
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("스티커 종류")
    }
}
