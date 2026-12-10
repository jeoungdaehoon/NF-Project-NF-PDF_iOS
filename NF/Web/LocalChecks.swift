import Foundation
import WebKit
@preconcurrency import UserNotifications
import CryptoKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor
final class LocalChecks: NSObject, UNUserNotificationCenterDelegate {
    static let shared = LocalChecks()
    private struct Plan: Decodable { let account: String; let items: [Item] }
    private struct Item: Decodable {
        let key, title, body: String
        let at: Double
        var id: String {
            "nf.check." + SHA256.hash(data: Data("\(key)|\(Int(at))".utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }
    private weak var view: WKWebView?
    private var tap: String?
    private var tail: Task<Void, Never>?
    private let center = UNUserNotificationCenter.current()

    func install(delegate: Bool = true) {
        if delegate { center.delegate = self }
        #if os(macOS)
        let active = NSApplication.didBecomeActiveNotification
        #else
        let active = UIApplication.didBecomeActiveNotification
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: active, object: nil)
    }

    @objc private func refresh() {
        view?.evaluateJavaScript("window.dispatchEvent(new Event('nf-check-refresh'))")
    }

    func open(_ key: String) {
        tap = key
        refresh()
    }

    func receive(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let web = message.webView,
              let raw = message.body as? String,
              let plan = try? JSONDecoder().decode(Plan.self, from: Data(raw.utf8)) else { return }
        view = web
        if let key = tap, web.window != nil {
            tap = nil
            web.callAsyncJavaScript("window.dispatchEvent(new CustomEvent('nf-check-open',{detail:key}))",
                arguments: ["key":key], in: nil, in: .page, completionHandler: nil)
        }
        enqueue(plan.items)
    }

    func clear() {
        tap = nil
        view = nil
        enqueue([])
    }

    private func enqueue(_ items: [Item]) {
        let previous = tail
        tail = Task {
            await previous?.value
            await reconcile(items)
        }
    }

    private func reconcile(_ items: [Item]) async {
        let pending = await center.pendingNotificationRequests()
        let ours = pending.filter { $0.identifier.hasPrefix("nf.check.") }
        let limit = max(0, 60 - (pending.count - ours.count))
        let defaults = UserDefaults.standard
        let ledger = "nf.check.scheduled"
        let now = Date().timeIntervalSince1970
        let midnight = floor((now + 32400) / 86400) * 86400 - 32400
        // Keep today's fired IDs even after dismissal or logout. Cancelled future
        // requests must be eligible again if the date is moved back.
        var times = (defaults.dictionary(forKey: ledger) as? [String: Double] ?? [:])
            .filter { $0.value >= midnight && $0.value <= now }
        let existing = Dictionary(uniqueKeysWithValues: ours.map { ($0.identifier,$0) })
        let wanted = Array(items.filter { $0.at / 1000 >= midnight && times[$0.id] == nil }.prefix(limit))
        let ids = Set(wanted.map(\.id))
        let valid = Set(items.map(\.id))
        center.removePendingNotificationRequests(withIdentifiers: existing.keys.filter { !ids.contains($0) && !(valid.contains($0) && times[$0] != nil) })
        let delivered = await center.deliveredNotifications()
        center.removeDeliveredNotifications(withIdentifiers: delivered.map { $0.request.identifier }.filter { $0.hasPrefix("nf.check.") && !valid.contains($0) })
        guard !wanted.isEmpty, (try? await center.requestAuthorization(options: [.alert,.sound])) == true else {
            defaults.set(times, forKey: ledger)
            return
        }
        for item in wanted {
            let at = item.at / 1000
            if let old = existing[item.id], old.content.title == item.title && old.content.body == item.body {
                times[item.id] = at
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            content.userInfo = ["nfCheck":item.key]
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
            let parts = calendar.dateComponents([.timeZone,.year,.month,.day,.hour,.minute], from: Date(timeIntervalSince1970: at))
            let trigger = at > Date().timeIntervalSince1970 ? UNCalendarNotificationTrigger(dateMatching: parts, repeats:false) : nil
            do {
                try await center.add(UNNotificationRequest(identifier:item.id, content:content, trigger:trigger))
                times[item.id] = at
                defaults.set(times, forKey:ledger)
            } catch { NSLog("Check reminder scheduling failed: %@", error.localizedDescription) }
        }
        defaults.set(times, forKey:ledger)
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner,.sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        if let key = response.notification.request.content.userInfo["nfCheck"] as? String {
            Task { @MainActor in LocalChecks.shared.open(key) }
        }
        done()
    }
}
