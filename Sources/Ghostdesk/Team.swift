import AppKit

/// ⌃⌘A: the same question to several AIs, side by side in one window.
enum Team {
    private static var form: AskForm?
    private static var draftFile: String { WebPane.support.appendingPathComponent("team-ask.txt").path }

    static func ask() {
        guard !Desk.hidden else { return }
        AppDelegate.box { askNow() }
    }
    private static func askNow() {
        open(Desk.shared.front?.focused?.cwd ?? NSHomeDirectory())
        guard let shown = form else { return }
        while true {
            shown.refresh()
            guard shown.alert.runModal() == .alertFirstButtonReturn else { cancel(); return }
            if shown.ready { send(); return }
        }
    }
    static func testing(_ r: [String: Any], _ text: String) -> [String: Any]? {
        let press = r["press"] as? String ?? ""
        guard r["open"] as? Bool == true || !press.isEmpty || r["read"] as? Bool == true else { return nil }
        if r["open"] as? Bool == true { open(r["cwd"] as? String ?? Desk.shared.front?.focused?.cwd ?? NSHomeDirectory()) }
        if let shown = form {
            if r["text"] != nil { shown.question?.string = text }
            if let ais = r["ais"] as? [String] {
                shown.named = ais
                shown.boxes.forEach { $0.state = ais.contains($0.identifier?.rawValue ?? "") ? .on : .off }
            }
            if let on = r["copy"] as? Bool { shown.copy.state = on && shown.copy.isEnabled ? .on : .off }
            shown.refresh()
        }
        if press == "cancel" { cancel() }
        if press == "ask" { if form?.ready == true { send() } }
        return snap()
    }
    private static func open(_ folder: String) {
        Self.form = AskForm(folder)
        form?.question?.string = (try? String(contentsOfFile: draftFile, encoding: .utf8)) ?? ""
        form?.refresh()
        form?.look()
    }
    private static func cancel() {
        if let shown = form { try? (shown.question?.string ?? "").write(toFile: draftFile, atomically: true, encoding: .utf8) }
        Self.form = nil
    }
    private static func send() {
        guard let shown = form, shown.ready else { return }
        let picked = shown.picked, job = shown.job, folder = shown.folder, copies = shown.copy.state == .on
        if !Desk.hidden { UserDefaults.standard.set(picked, forKey: "team") }
        try? (shown.question?.string ?? "").write(toFile: draftFile, atomically: true, encoding: .utf8) // kept until the chats really open
        Self.form = nil
        start(picked, job, in: folder, copy: copies)
    }
    private static func snap() -> [String: Any] {
        ["open": form != nil, "text": form?.question?.string ?? ((try? String(contentsOfFile: draftFile, encoding: .utf8)) ?? ""),
         "ask": form?.alert.buttons.first?.isEnabled ?? false, "copy": form?.copy.state == .on, "canCopy": form?.copy.isEnabled ?? false,
         "note": form?.note.stringValue ?? "", "looked": form?.looked ?? false]
    }
    static func start(_ ais: [String], _ job: String, in folder: String, copy: Bool = false) {
        let job = job.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = ["new", "--cwd", folder]
        if copy { args += ["--copy", copyName(job, ais, folder)] }
        AppDelegate.gdesk(args + [ais.joined(separator: ",")] + (job.isEmpty ? [] : [job]), title: "They did not all open", forFront: false) { ids in
            try? FileManager.default.removeItem(atPath: draftFile)
            ids.split(separator: " ").first.flatMap { Int($0) }.flatMap(Desk.shared.find)?.focus()
        }
    }
    fileprivate static func holds(_ shown: AskForm) -> Bool { form === shown }

    static func gitTop(_ folder: String) -> String? {
        let s = git(["rev-parse", "--show-toplevel"], in: folder).1
        return s.isEmpty ? nil : s
    }
    static func dirty(_ top: String) -> Bool {
        !git(["status", "--porcelain"], in: top).1.isEmpty
    }
    static func copyName(_ job: String, _ ais: [String], _ folder: String) -> String {
        let words = job.lowercased().split { !$0.isLetter && !$0.isNumber }.prefix(4).map(String.init)
        var base = words.joined(separator: "-")
        if base.isEmpty { base = "job" }
        if base.count > 40 { base = String(base.prefix(40)).trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
        guard gitTop(folder) != nil else { return base }
        var name = base, n = 2
        while taken(name, ais, folder) { name = "\(base)-\(n)"; n += 1 }
        return name
    }
    private static func taken(_ name: String, _ ais: [String], _ folder: String) -> Bool {
        guard let top = gitTop(folder) else { return false }
        let names = ais.count == 1 ? [name] : ais.enumerated().map { i, ai in name + "-" + ai + (ais.filter { $0 == ai }.count > 1 ? "-\(i + 1)" : "") }
        let dir = ((top as NSString).deletingLastPathComponent as NSString).appendingPathComponent(".gdesk-copies")
        let stem = (top as NSString).lastPathComponent
        for n in names {
            if FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent(stem + "-" + n)) { return true }
            if git(["show-ref", "--verify", "--quiet", "refs/heads/" + n], in: top).0 == 0 { return true }
        }
        return false
    }
    static func git(_ words: [String], in folder: String) -> (Int32, String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["--no-optional-locks", "-C", folder] + words
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (1, "") }
        let s = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        p.waitUntilExit()
        return (p.terminationStatus, s)
    }
}

/// The Ask several AIs question, kept so Cancel can bring the draft back.
private final class AskForm: NSObject, NSTextViewDelegate {
    let folder: String
    let alert = NSAlert()
    let boxes: [NSButton]
    let question: NSTextView?
    let copy = NSButton(checkboxWithTitle: "Give each its own copy of the project", target: nil, action: nil)
    let note = NSTextField(labelWithString: "")
    var named: [String]?
    var top: String?
    var dirty = false
    var looked = false
    var job: String { (question?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    var picked: [String] { named ?? boxes.filter { $0.state == .on }.compactMap { $0.identifier?.rawValue } }
    var ready: Bool { !picked.isEmpty && !job.isEmpty }

    init(_ folder: String) {
        self.folder = folder
        let last = Desk.hidden ? [] : (UserDefaults.standard.stringArray(forKey: "team") ?? ["claude", "codex"])
        boxes = AppDelegate.ais.map { name, command in
            let b = NSButton(checkboxWithTitle: name.replacingOccurrences(of: " Chat", with: ""), target: nil, action: nil)
            b.identifier = NSUserInterfaceItemIdentifier(command)
            b.state = last.contains(command) ? .on : .off
            return b
        }
        let text = NSTextView.scrollableTextView()
        text.frame = NSRect(x: 0, y: 0, width: 420, height: 150)
        text.borderType = .bezelBorder
        question = text.documentView as? NSTextView
        super.init()
        question?.font = .systemFont(ofSize: 14)
        question?.isRichText = false
        question?.delegate = self
        copy.isEnabled = false
        copy.state = .off
        copy.target = self; copy.action = #selector(changed)
        for b in boxes { b.target = self; b.action = #selector(changed) }
        note.font = .systemFont(ofSize: 12)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingMiddle // each line by itself
        note.maximumNumberOfLines = 2
        let down = (boxes.count + 2) / 3
        let all = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 218 + CGFloat(down) * 24))
        text.frame.origin.y = 0
        copy.frame = NSRect(x: 0, y: 154, width: 420, height: 22)
        note.frame = NSRect(x: 0, y: 176, width: 420, height: 34)
        for (i, b) in boxes.enumerated() {
            b.frame = NSRect(x: CGFloat(i % 3) * 140, y: all.frame.height - CGFloat(i / 3 + 1) * 24, width: 136, height: 22)
            all.addSubview(b)
        }
        all.addSubview(text); all.addSubview(copy); all.addSubview(note)
        alert.messageText = "Ask several AIs"
        alert.informativeText = "Each one gets its own chat, side by side in one new window. They all work in \((folder as NSString).abbreviatingWithTildeInPath)."
        alert.accessoryView = all
        alert.addButton(withTitle: "Ask"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = question
        refresh()
    }
    func look() {
        let folder = self.folder
        DispatchQueue.global(qos: .userInitiated).async {
            let top = Team.gitTop(folder)
            let dirty = top.map(Team.dirty) ?? false
            DispatchQueue.main.async {
                guard Team.holds(self) else { return }
                self.top = top; self.dirty = dirty; self.looked = true
                self.refresh()
            }
        }
    }
    func textDidChange(_ n: Notification) { refresh() }
    @objc func changed() { refresh() }
    func refresh() {
        copy.isEnabled = looked && top != nil
        if !copy.isEnabled { copy.state = .off }
        if copy.state == .on, let top {
            let copies = ((top as NSString).deletingLastPathComponent as NSString).appendingPathComponent(".gdesk-copies")
            var line = "Copies go in \((copies as NSString).abbreviatingWithTildeInPath). See them with gdesk copies."
            if dirty { line += "\nUncommitted changes stay here. The copies won't have them." }
            note.stringValue = line
        } else { note.stringValue = "" }
        alert.buttons.first?.isEnabled = ready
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
