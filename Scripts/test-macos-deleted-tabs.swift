// Compile against the Debug NF-macOS module and object files, excluding NFMacApp.o.
import Foundation
@testable import NF_macOS

@main struct DeletedTabsRegression {
    @MainActor static func main() {
        let suite = "nf.deleted-tabs-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func url(_ path: String) -> URL { URL(string: MacPortalConfig.origin + path)! }
        let left = MacPortalBrowserModel(identifier: "primary", defaults: defaults)
        let right = MacPortalBrowserModel(identifier: "secondary", defaults: defaults)
        let previous = url("/custom/keep?status=ACTIVE#today")
        let deleted = url("/custom/note?page=second")
        left.record(url: previous, title: "문서")
        left.record(url: url("/custom/child-slug"), title: "문서")
        left.record(url: deleted, title: "문서")
        right.record(url: deleted, title: "문서")
        right.record(url: url("/linked-document/cell?tab=child&source=region"), title: "연결")
        right.record(url: url("/custom/note2"), title: "문서")
        let keys: Set<String> = ["note", "child", "child-slug"]
        left.closeDeletedTabs(keys)
        right.closeDeletedTabs(keys)
        left.record(url: deleted, title: "상세 페이지")
        precondition(left.pages.map(\.url) == [previous] && left.currentPage?.url == previous)
        precondition(right.pages.map(\.url) == [url("/custom/note2")] && right.currentPage?.url == url("/custom/note2"))
        let restored = MacPortalBrowserModel(identifier: "secondary", defaults: defaults)
        precondition(restored.startURL() == url("/custom/note2") && restored.pages.count == 1)
        restored.closeDeletedTabs(["note2"])
        precondition(restored.pages.map(\.url) == [MacPortalConfig.dashboardURL])
        precondition(restored.startURL() == MacPortalConfig.dashboardURL)
        left.record(url: previous, title: "문서")
        left.record(url: deleted, title: "복원된 문서")
        precondition(left.currentPage?.url == deleted)
        print("PASS: active, background, descendant, linked, persisted, last and restored tabs")
    }
}
