import AppKit
import UserNotifications

/// A Mac notification when a chat the user is not looking at needs them, failed, or finished a long job. Clicking it brings that chat forward.
/// The first one makes macOS ask the user whether Ghostdesk may send them.
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()
    private var last: [Int: (text: String, at: Date)] = [:] // by chat number
    /// A test copy sends nothing. It only writes down what it would have shown.
    private(set) var pretend: [[String: String]] = []
    private var center: UNUserNotificationCenter? { Desk.hidden || Bundle.main.bundleIdentifier == nil ? nil : .current() }

    /// Early, so a click that arrives while the app is starting is heard.
    func start() { center?.delegate = self }

    func needs(_ p: Pane) { show(p, "needs you", Scan.question(p.term?.live ?? "") ?? p.said ?? "It needs you.") }
    func failed(_ p: Pane) { show(p, "stopped", "It failed before it finished: " + job(p)) }
    /// Only for a long job of their own that ends while the user is in another app. An AI reads the chats it opened itself.
    func finished(_ p: Pane, after seconds: TimeInterval) {
        guard seconds >= 600, p.opener == nil, !NSApp.isActive else { return }
        show(p, "finished", "It worked for \(Int(seconds / 60)) minutes: " + job(p))
    }
    private func job(_ p: Pane) -> String { p.task.isEmpty ? "no task named" : Scan.short(p.task, 120) }
    private func show(_ p: Pane, _ what: String, _ text: String) {
        // A label can flicker, and a question the user has just looked at is not news.
        let old = last[p.id].map { $0.text == text && Date().timeIntervalSince($0.at) < 60 } ?? false
        last[p.id] = (text, Date())
        if p.isWatched || old { return }
        guard let center else { pretend.append(["id": String(p.id), "name": p.name, "text": text]); return }
        let n = UNMutableNotificationContent()
        n.title = p.name + " " + what
        n.body = text
        n.userInfo = ["pane": p.id, "run": Int(getpid())]
        center.requestAuthorization(options: [.alert]) { ok, _ in
            if ok { center.add(UNNotificationRequest(identifier: Self.key(p.id), content: n, trigger: nil)) }
        }
    }
    /// The user looked, it was answered, or the chat ended.
    func clear(_ id: Int, ended: Bool = false) {
        if ended { last[id] = nil }
        pretend.removeAll { $0["id"] == String(id) }
        center?.removeDeliveredNotifications(withIdentifiers: [Self.key(id)])
    }
    func clicked(_ id: Int) {
        guard let p = Desk.shared.find(id) else { return }
        p.focus()
        if !Desk.hidden { NSApp.activate(ignoringOtherApps: true) }
    }
    private static func key(_ id: Int) -> String { "chat-\(getpid())-\(id)" }

    // macOS calls these on any thread.
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list]) // even while the user is in another Ghostdesk window
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let i = r.notification.request.content.userInfo
        // Chat numbers start over when the app does, so an old notification must not open the wrong chat.
        if let id = i["pane"] as? Int, i["run"] as? Int == Int(getpid()) { DispatchQueue.main.async { self.clicked(id) } }
        done()
    }
}
