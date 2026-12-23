import AppKit

/// Jobs held for a chat until its turn ends well. One is sent after each successful finish.
final class Queue: NSObject {
    static let shared = Queue()
    static let bar: CGFloat = 22
    private struct Job: Codable {
        var text: String
        var from: String?
        var name: String
    }
    private var jobs: [Int: [Job]] = [:]
    private var paused = Set<Int>()
    private var seen: [Int: (String, Date)] = [:]
    private var used = Set<Int>()
    private var sending = Set<Int>()
    private var stuck = Set<Int>()
    private var note: [Int: String] = [:]
    private var lined: [Int: String] = [:]
    private var bars: [Int: NextBar] = [:]
    private var timer: Timer?
    private var file: URL { WebPane.support.appendingPathComponent("queue.json") }

    func start() {
        load()
        paint()
        watch()
    }
    /// Looks at the chats only while something is held.
    private func watch() {
        guard timer == nil, !jobs.isEmpty else { return }
        used = []; seen = [:]
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.1
    }

    func height(_ p: Pane) -> CGFloat { jobs[p.id]?.isEmpty == false ? Self.bar : 0 }
    func shown(_ id: Int) -> String { jobs[id]?.first?.text ?? "" }
    func why(_ id: Int) -> String { heldLine(id) }
    func dropFrame(_ p: Pane) -> NSRect { bars[p.id].map { $0.convert($0.x.frame, to: nil) } ?? .zero }
    func sendFrame(_ p: Pane) -> NSRect { bars[p.id].map { $0.convert($0.send.frame, to: nil) } ?? .zero }

    func place(_ p: Pane, in r: NSRect) {
        if r.height < 1 {
            bars[p.id]?.isHidden = true
            return
        }
        let bar = bars[p.id] ?? {
            let b = NextBar(p.id)
            bars[p.id] = b
            p.box.addSubview(b)
            return b
        }()
        bar.isHidden = false
        bar.frame = r
        bar.show(jobs[p.id]?.first?.text ?? "", more: max(0, (jobs[p.id]?.count ?? 1) - 1), why: why(p.id), paused: paused.contains(p.id))
    }

    func handle(_ r: [String: Any], _ me: Chat?, _ reply: @escaping Server.Reply) {
        let to = r["to"] as? String ?? "", text = r["text"] as? String ?? ""
        let drop = r["drop"] as? Bool == true
        func fail(_ s: String) { reply(["error": s]) }
        Server.shared.resolve(to, for: me?.id) { [self] p, c, err in
            guard let p, let c, p.kind == .chat else { fail(err ?? "That chat is not in Ghostdesk."); return }
            if drop { return dropJobs(p, text, reply) }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return list(p, c, reply) }
            add(Server.clean(text), p, c, me, r["name"] as? String ?? "another chat", reply)
        }
    }

    func ask() {
        guard let p = Desk.shared.front?.focused, p.kind == .chat else {
            AppDelegate.sorry("Select a chat with an AI first.", title: "Nowhere to hold it"); return
        }
        let a = NSAlert()
        a.messageText = "Do this next"
        a.informativeText = "Held for \(p.name) until this turn finishes."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.placeholderString = "then add the sound"
        a.accessoryView = field
        a.addButton(withTitle: "Hold"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        if Desk.hidden { return }
        guard a.runModal() == .alertFirstButtonReturn else { return }
        handle(["to": String(p.id), "text": field.stringValue], nil) { r in
            if let e = r["error"] as? String { AppDelegate.sorry(e, title: "That was not held") }
        }
    }

    func dropFirst(_ id: Int) {
        guard var list = jobs[id], !list.isEmpty else { return }
        list.removeFirst()
        jobs[id] = list.isEmpty ? nil : list
        stuck.remove(id); note[id] = nil
        save(); refresh(id)
    }

    func sendNow(_ id: Int) {
        guard let p = Desk.shared.find(id), jobs[id]?.first != nil else { return }
        if let w = refuse(p) { note[id] = w; refresh(id); return }
        note[id] = nil
        trySend(id, force: true) { [self] why in
            if let why { failed(id, why) }
        }
    }

    private func add(_ text: String, _ p: Pane, _ c: Chat, _ me: Chat?, _ name: String, _ reply: @escaping Server.Reply) {
        if c.agent == "shell" { reply(["error": "No AI is running in \(c.name) (yet)."]); return }
        if me?.id == c.id { reply(["error": "That is this chat."]); return }
        if (jobs[p.id] ?? []).count >= 5 { reply(["error": "At most 5 jobs can wait for a chat."]); return }
        let job = Job(text: text, from: me.flatMap { $0.agent == "shell" ? nil : $0.id }, name: me?.name ?? name)
        jobs[p.id, default: []].append(job)
        save(); refresh(p.id)
        if idle(p), !paused.contains(p.id), !stuck.contains(p.id), jobs[p.id]?.count == 1 {
            trySend(p.id, force: true) { why in
                if why != nil { self.failed(p.id, why!); reply(["ok": self.heldWhy(p) ?? "held for \(c.name)"]) }
                else { reply(["ok": "sent to \(c.name)"]) }
            }
            return
        }
        reply(["ok": heldWhy(p) ?? "held for \(c.name)"])
    }

    private func list(_ p: Pane, _ c: Chat, _ reply: @escaping Server.Reply) {
        let held = jobs[p.id] ?? []
        if held.isEmpty { reply(["ok": "nothing held for \(c.name)"]); return }
        var lines = held.enumerated().map { "\($0.offset + 1)  \($0.element.text)" }
        let w = heldLine(p.id)
        if !w.isEmpty { lines.insert(w, at: 0) }
        reply(["ok": lines.joined(separator: "\n")])
    }

    private func dropJobs(_ p: Pane, _ which: String, _ reply: @escaping Server.Reply) {
        guard var list = jobs[p.id], !list.isEmpty else { reply(["ok": "nothing held"]); return }
        if which == "all" { jobs[p.id] = nil }
        else if let n = Int(which), (1...list.count).contains(n) { list.remove(at: n - 1); jobs[p.id] = list.isEmpty ? nil : list }
        else { reply(["error": "Use --drop N or --drop all"]); return }
        if jobs[p.id] == nil { stuck.remove(p.id); note[p.id] = nil }
        save(); refresh(p.id)
        reply(["ok": "dropped"])
    }

    private func tick() {
        if !Desk.shared.windows.isEmpty {
            for id in Array(jobs.keys) where Desk.shared.find(id) == nil { forget(id) }
        }
        paint()
        if jobs.isEmpty { timer?.invalidate(); timer = nil; return }
        for p in Desk.shared.chats {
            let s = p.status
            if s == "working" {
                if stuck.contains(p.id) { dropFirst(p.id) }
                paused.remove(p.id); used.remove(p.id); seen[p.id] = nil; note[p.id] = nil
                continue
            }
            if s != "done" { seen[p.id] = nil; continue }
            if let (was, at) = seen[p.id], was == "done" {
                if Date().timeIntervalSince(at) >= 2 { trySend(p.id, force: false) }
            } else { seen[p.id] = ("done", Date()) }
        }
    }

    private func trySend(_ id: Int, force: Bool, _ done: ((String?) -> Void)? = nil) {
        guard let p = Desk.shared.find(id), let job = jobs[id]?.first, !sending.contains(id) else { done?("gone"); return }
        if stuck.contains(id) { done?("stuck"); return }
        if !force {
            if paused.contains(id) || used.contains(id) { done?("wait"); return }
            guard idle(p) else { done?("wait"); return }
            guard let (was, at) = seen[id], was == "done", Date().timeIntervalSince(at) >= 2 else { done?("wait"); return }
        }
        if let w = refuse(p) { note[id] = w; refresh(id); done?(w); return }
        sending.insert(id)
        send(job, to: id) { [self] why in
            sending.remove(id)
            if why == nil {
                if var list = jobs[id], !list.isEmpty { list.removeFirst(); jobs[id] = list.isEmpty ? nil : list }
                used.insert(id); seen[id] = nil; paused.remove(id); stuck.remove(id); note[id] = nil
                save(); refresh(id)
            } else { failed(id, why!) }
            done?(why)
        }
    }

    private func send(_ job: Job, to id: Int, _ done: @escaping (String?) -> Void) {
        if let from = job.from {
            let chat = Scan.shared.local.first { $0.id == from }
            Server.shared.tell(job.text, to: String(id), from: chat, name: job.name) { e, _ in done(e) }
        } else {
            Server.shared.deliver(job.text, to: String(id), alone: true, done)
        }
    }

    private func idle(_ p: Pane) -> Bool {
        p.status == "done" && !Scan.shared.isAsking(p) && !half(p)
    }
    private func half(_ p: Pane) -> Bool { Draft.blocks(p) != nil }
    private func refuse(_ p: Pane) -> String? {
        if stuck.contains(p.id) { return note[p.id] ?? "Held: it is asking something" }
        if Scan.shared.isAsking(p) || p.status == "needs you" { return "Held: it is asking something" }
        if half(p) { return "Held: something is half typed" }
        return nil
    }
    private func heldWhy(_ p: Pane) -> String? {
        if p.status == "failed" { return "Held: it stopped with an error" }
        if p.status == "interrupted" { return "Held: it was interrupted" }
        if Scan.shared.isAsking(p) || p.status == "needs you" { return "Held: it is asking something" }
        if half(p) { return "Held: something is half typed" }
        return nil
    }
    private func heldLine(_ id: Int) -> String {
        guard jobs[id]?.isEmpty == false else { return "" }
        if stuck.contains(id) { return note[id] ?? "Held: it is asking something" }
        guard let p = Desk.shared.find(id) else { return paused.contains(id) ? "Held: waiting after a restart" : "" }
        if let w = heldWhy(p) { return w }
        if p.status == "working" { return "Held: it is still working" }
        if p.status == "paused" { return "Held: it is paused" }
        if paused.contains(id) { return "Held: waiting after a restart" }
        return ""
    }
    private func failed(_ id: Int, _ why: String) {
        if why.contains("Return was not pressed") {
            stuck.insert(id)
            note[id] = why.contains("half typed") ? "Held: something is half typed" : "Held: it is asking something"
        } else if why.hasPrefix("Held:") { note[id] = why }
        refresh(id)
    }
    private func mark(_ id: Int) -> String {
        guard let job = jobs[id]?.first else { return "" }
        return "\(job.text)|\(jobs[id]?.count ?? 0)|\(why(id))"
    }
    private func paint() {
        for id in Set(jobs.keys).union(lined.keys).union(bars.keys) {
            let m = mark(id)
            if lined[id] != m {
                if m.isEmpty { lined[id] = nil } else { lined[id] = m }
                refresh(id)
            }
        }
    }

    private func forget(_ id: Int) {
        jobs[id] = nil; paused.remove(id); seen[id] = nil; used.remove(id); stuck.remove(id); note[id] = nil; lined[id] = nil
        bars[id]?.removeFromSuperview(); bars[id] = nil
        save()
    }
    private func refresh(_ id: Int) {
        guard let p = Desk.shared.find(id) else { return }
        p.box.needsLayout = true
        p.win?.window.contentView?.needsLayout = true
    }

    private func load() {
        guard let d = try? Data(contentsOf: file),
              let all = try? JSONDecoder().decode([String: [Job]].self, from: d) else { return }
        for (k, v) in all { if let id = Int(k), !v.isEmpty, Desk.shared.find(id) != nil { jobs[id] = Array(v.prefix(5)); paused.insert(id) } }
    }
    private func save() {
        watch()
        let all = Dictionary(uniqueKeysWithValues: jobs.map { (String($0.key), $0.value) })
        try? FileManager.default.createDirectory(at: WebPane.support, withIntermediateDirectories: true)
        if all.isEmpty { try? FileManager.default.removeItem(at: file) }
        else if let d = try? JSONEncoder().encode(all) { try? d.write(to: file, options: .atomic) }
    }
}

final class NextBar: NSView {
    let label = NSTextField(labelWithString: "")
    let send = NSButton(title: "Send", target: nil, action: nil)
    let x = NSButton(title: "×", target: nil, action: nil)
    private let id: Int
    init(_ id: Int) {
        self.id = id
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.12, alpha: 1).cgColor
        label.font = .systemFont(ofSize: 12)
        label.textColor = NSColor(white: 0.86, alpha: 1)
        label.lineBreakMode = .byTruncatingTail
        send.bezelStyle = .inline; send.font = .systemFont(ofSize: 11)
        send.target = self; send.action = #selector(go)
        x.isBordered = false; x.font = .systemFont(ofSize: 13)
        x.target = self; x.action = #selector(drop)
        x.toolTip = "Drop"
        addSubview(label); addSubview(send); addSubview(x)
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ text: String, more: Int, why: String, paused: Bool) {
        label.stringValue = "Next: " + text + (more > 0 ? "  +\(more)" : "") + (why.isEmpty ? "" : "  " + why)
        send.isHidden = false
        send.toolTip = paused ? "Send after the restart" : "Send now"
    }
    override func layout() {
        super.layout()
        x.frame = NSRect(x: bounds.width - 22, y: 2, width: 18, height: 18)
        send.frame = NSRect(x: bounds.width - 68, y: 2, width: 44, height: 18)
        label.frame = NSRect(x: 10, y: 3, width: max(0, send.frame.minX - 16), height: 16)
    }
    @objc private func go() { Queue.shared.sendNow(id) }
    @objc private func drop() { Queue.shared.dropFirst(id) }
}
