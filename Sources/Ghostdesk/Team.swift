import AppKit

/// ⌃⌘A: the same question to several AIs, side by side in one window.
enum Team {
    static func ask() {
        guard !Desk.hidden else { return }
        RunLoop.main.perform(inModes: [.common]) { askNow() }
    }
    private static func askNow() {
        let folder = Desk.shared.front?.focused?.cwd ?? NSHomeDirectory()
        let a = NSAlert()
        a.messageText = "Ask several AIs"
        a.informativeText = "Each one gets its own chat, side by side in one new window. They all work in \((folder as NSString).abbreviatingWithTildeInPath)."
        let last = UserDefaults.standard.stringArray(forKey: "team") ?? ["claude", "codex"]
        let boxes = AppDelegate.ais.map { name, command -> NSButton in
            let b = NSButton(checkboxWithTitle: name.replacingOccurrences(of: " Chat", with: ""), target: nil, action: nil)
            b.identifier = NSUserInterfaceItemIdentifier(command)
            b.state = last.contains(command) ? .on : .off
            return b
        }
        let text = NSTextView.scrollableTextView()
        text.frame = NSRect(x: 0, y: 0, width: 420, height: 150)
        text.borderType = .bezelBorder
        let question = text.documentView as? NSTextView
        question?.font = .systemFont(ofSize: 14)
        question?.isRichText = false
        let down = (boxes.count + 2) / 3
        let all = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 160 + CGFloat(down) * 24))
        for (i, b) in boxes.enumerated() {
            b.frame = NSRect(x: CGFloat(i % 3) * 140, y: all.frame.height - CGFloat(i / 3 + 1) * 24, width: 136, height: 22)
            all.addSubview(b)
        }
        all.addSubview(text)
        a.accessoryView = all
        a.addButton(withTitle: "Ask"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = question
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let picked = boxes.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue }
        guard !picked.isEmpty else { AppDelegate.sorry("Tick at least one AI.", title: "Nobody to ask"); return }
        UserDefaults.standard.set(picked, forKey: "team")
        start(picked, question?.string ?? "", in: folder)
    }
    static func start(_ ais: [String], _ job: String, in folder: String) {
        let job = job.trimmingCharacters(in: .whitespacesAndNewlines)
        AppDelegate.gdesk(["new", "--cwd", folder, ais.joined(separator: ",")] + (job.isEmpty ? [] : [job]), title: "They did not all open", forFront: false) { ids in
            ids.split(separator: " ").first.flatMap { Int($0) }.flatMap(Desk.shared.find)?.focus()
        }
    }
}

/// How much of each AI is used up, beside "New … Chat" in the menu. The numbers come from the Limits add-on.
final class Limits: NSObject, NSMenuDelegate {
    static let shared = Limits()
    private struct Report: Decodable {
        struct AI: Decodable { let name: String, limits: [Limit] }
        struct Limit: Decodable { let what: String, used: Int, when: String }
        let at: String, ais: [AI]
    }
    private var report: Report?, looked = Date.distantPast
    /// What each one is called in that report. The others are not in it.
    private let names = ["claude": "Claude Code", "claude2": "Claude Code 2", "codex": "Codex", "grok": "Grok", "agy": "Antigravity", "cursor-agent": "Cursor"]

    func menuWillOpen(_ m: NSMenu) {
        show(in: m)
        guard !Desk.hidden, Date().timeIntervalSince(looked) > 300 else { return }
        looked = Date()
        AppDelegate.gdesk(["limits", "--data"], title: nil, forFront: false) { self.read($0, m) }
    }
    func read(_ json: String, _ m: NSMenu) {
        report = (try? JSONDecoder().decode(Report.self, from: Data(json.utf8))) ?? report
        show(in: m)
    }
    private func show(in m: NSMenu) {
        guard let report else { return }
        for i in m.items {
            guard let name = (i.representedObject as? String).flatMap({ names[$0] }) else { continue }
            // It may say more after the name, like "Codex / GPT". "Claude Code 2" is another one, not more of "Claude Code".
            func called(_ n: String) -> (Report.AI) -> Bool { { $0.name == n || $0.name.hasPrefix(n + " ") } }
            let others = names.values.filter { $0.hasPrefix(name + " ") }
            let mine = report.ais.first { ai in called(name)(ai) && !others.contains { called($0)(ai) } }
            guard let mine, let most = mine.limits.map(\.used).max() else { i.badge = nil; i.toolTip = nil; continue }
            let full = mine.limits.filter { $0.used >= 100 }.count
            i.badge = NSMenuItemBadge(string: full == 0 ? "\(most)% used" : full == mine.limits.count ? "used up" : "\(full) of \(mine.limits.count) limits full")
            i.toolTip = mine.limits.map { "\($0.what): \($0.used)% used" + ($0.when.isEmpty ? "" : " (\($0.when))") }.joined(separator: "\n") + "\nChecked at \(report.at)"
        }
    }
}
