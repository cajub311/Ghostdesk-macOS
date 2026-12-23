import AppKit

/// A chat anywhere on the Mac: in Ghostdesk, regular Ghostty, or another app.
struct Chat {
    var id: String          // "3" here, "g3755" elsewhere (g + the terminal's first process number)
    var name: String        // "Codex Blue"
    var title = ""          // the AI's own title for the conversation
    var color = ""
    var agent: String
    var status: String
    var task: String
    var files: [String]
    var cwd: String
    var place: String       // "Ghostdesk", "Ghostty" or "other app"
    var tty = ""
    var ghosttyId: String?
    var log: String?
    var pid = 0             // the AI itself
    var lastTool = ""
    var modified = Date.distantPast
    var isClaude2 = false
    var isCodex2 = false
    var isNew = false       // finished since the user last looked
    var until = "", reason = ""
    var state: String { isNew ? status + ", new" : status }
    /// What starts another one with the same sign-in.
    var launcher: String { agent == "Claude" ? (isClaude2 ? "claude2" : "claude") : agent == "Codex" ? (isCodex2 ? "codex2" : "codex") : "" }
    var dict: [String: Any] {
        ["id": id, "name": name, "title": title, "color": color, "agent": agent, "status": status, "task": task,
         "files": files, "folder": cwd, "in": place, "matched": log != nil, "lastTool": lastTool, "new": isNew,
         "until": until, "reason": reason]
    }
}

final class Scan {
    static let shared = Scan()
    private let queue = DispatchQueue(label: "scan")
    /// Ghostty and git can take seconds to answer. They must not hold up the labels.
    private let slow = DispatchQueue(label: "slow", attributes: .concurrent)
    private let logs = Logs()
    private var busy = false
    private var timer: Timer?
    // Main thread only
    private var found: [Int: Found] = [:]         // by pane number
    private var notes: [String: String] = [:]     // for chats outside Ghostdesk, by chat id
    private var told: [String: Date] = [:]        // until when a chat that was given something counts as busy, by chat id

    /// Program name → what to call it. The outermost match on a terminal wins.
    private static let agents: [String: String] = [
        "claude": "Claude", "codex": "Codex", "codex2": "Codex", "grok": "Grok", "agy": "Antigravity",
        "cursor-agent": "Cursor", "opencode": "OpenCode", "gemini": "Gemini", "qwen": "Qwen",
        "kimi": "Kimi",
        "goose": "Goose", "copilot": "Copilot", "amp": "Amp", "aider": "Aider", "pi": "Pi",
    ]
    /// These read one line at a time, so a message with line breaks would arrive as several.
    private static let oneLine: Set = ["Gemini", "Qwen"]

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in self?.refresh(); self?.age(); Layout.save(); History.save() }
        timer?.tolerance = 0.5
        RunLoop.main.add(timer!, forMode: .modalPanel) // or no chat is seen to finish while a box is up
    }

    private static func run(_ cmd: String, _ args: [String], timeout: Double = 5) -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: cmd)
        p.arguments = args
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let kill = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        kill.cancel()
        return String(decoding: d, as: UTF8.self)
    }

    // MARK: Which AI is it

    private static func agent(_ pid: Int) -> String? {
        let args = Proc.command(pid).args
        func base(_ s: String) -> String { (s as NSString).lastPathComponent }
        guard let first = args.first.map(base) else { return nil }
        if let a = agents[first] { return a }
        // "node /path/bin/codex" and "zsh ~/bin/agy" count as well as "/path/codex". "less codex" does not.
        guard ["node", "python", "bun", "deno", "zsh", "bash", "sh", "ruby"].contains(where: first.lowercased().hasPrefix),
              let i = args.dropFirst().firstIndex(where: { !$0.hasPrefix("-") }) else { return nil }
        let script = args[i], name = base(script)
        if let a = agents[name] { return a }
        if script.contains("/node_modules/") { return script.split(separator: "/").lazy.compactMap { agents[String($0)] }.first }
        return nil
    }

    /// Common terminal background colors for matching chat names.
    private static let palette: [(String, Int)] = [
        ("Blue", 0x0b2a4a), ("Green", 0x0f3a22), ("Red", 0x4a1219), ("Purple", 0x34164a), ("Teal", 0x063d3d),
        ("Brown", 0x4a2c0a), ("Pink", 0x45123a), ("Olive", 0x2e3a0c), ("Indigo", 0x1c2156), ("Gray", 0x333333),
    ]
    static func color(_ c: NSColor) -> String {
        guard let c = c.usingColorSpace(.sRGB) else { return "" }
        func off(_ hex: Int) -> CGFloat {
            abs(c.redComponent - CGFloat(hex >> 16) / 255) + abs(c.greenComponent - CGFloat(hex >> 8 & 255) / 255)
                + abs(c.blueComponent - CGFloat(hex & 255) / 255)
        }
        let best = palette.min { off($0.1) < off($1.1) }!
        return off(best.1) < 0.06 ? best.0 : ""
    }

    /// Use the initial shell color if an application changes the background.
    private static func slot(_ pid: Int) -> String {
        let n = Int(Proc.command(pid, env: ["GHOSTDESK_COLOR_SLOT"]).env["GHOSTDESK_COLOR_SLOT"] ?? "") ?? 0
        return palette.indices.contains(n - 1) ? palette[n - 1].0 : ""
    }
    private func color(_ p: Pane) -> String {
        let c = Self.color(p.color)
        return c.isEmpty ? found[p.id]?.slot ?? "" : c
    }

    /// "Codex Blue". A plain terminal keeps its own title.
    static func name(_ p: Pane) -> String {
        if p.agent.isEmpty { // Some launchers use a title like "Claude Red · Claude".
            let t = p.title.components(separatedBy: " · ").first ?? ""
            return t.isEmpty ? "Chat \(p.id)" : t
        }
        let c = shared.color(p)
        let name = shared.found[p.id]?.displayName ?? p.agent
        return c.isEmpty ? name : "\(name) \(c)"
    }

    /// What the AI itself calls the conversation, without the parts that only repeat its name.
    private static func topic(_ title: String, _ agent: String) -> String {
        var t = title
        switch agent {
        case "Claude": t = title.components(separatedBy: " · ").dropFirst().joined(separator: " · ")
        case "Codex":
            t = title.replacingOccurrences(of: "[ ! ] Action Required | ", with: "")
            if let bar = t.range(of: " | ", options: .backwards) { t = String(t[..<bar.lowerBound]) } else { t = "" }
        case "OpenCode": t = title.hasPrefix("OC | ") ? String(title.dropFirst(5)) : ""
        case "Grok": t = title.hasSuffix(" - grok") ? String(title.dropLast(7)) : ""
        case "Antigravity": if title.hasPrefix("Agy ") { t = "" }
        default: break
        }
        return t == agent || agents[t] != nil ? "" : t
    }

    private static func waitsForPermission(_ title: String) -> Bool {
        title.contains("Action Required") || title.localizedCaseInsensitiveContains("waiting for confirmation")
    }

    /// True when the screen shows a question that a stray Return would answer.
    /// An AI that has finished may have written "1. Allow it in Settings" itself, so then a choice must be marked: ❯ 1. Yes
    static func asks(_ screen: String, _ title: String, finished: Bool = false) -> Bool {
        if waitsForPermission(title) { return true }
        let end = screen.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }.suffix(22).joined(separator: "\n")
        func has(_ r: String) -> Bool { end.range(of: r, options: [.regularExpression, .caseInsensitive]) != nil }
        return has(signs) || (has(choice) && (!finished || has(marked)))
    }
    private static let choice = #"(?m:^\W*(1[.)]|[ay]\]) *(yes|allow|trust)\b)"#       // › 1. Yes     ▶ [a] Trust
    private static let marked = #"(?m:^[\s│┃|]*[^\w\s│┃|(\[#`"'*•-]\s*(\d[.)]|\[?[a-z]\]))"#
    private static let signs = [
        #"\((y|y/n|y/N)\)|\[y/n\]"#, #"^\W*yes, proceed\b"#,
        #"\benter (to )?(submit|confirm|select)\b"#, #"\ballow once\b.*\breject\b"#,
    ].map { "(?m:\($0))" }.joined(separator: "|")
    private static let question = choice + "|" + signs
    /// Text that would look like a question once it is on the screen. It can wrap anywhere, so not only at the start of a line.
    static func looksLikeQuestion(_ text: String) -> Bool {
        text.range(of: question.replacingOccurrences(of: #"^\W*"#, with: ""), options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The question itself, then the few lines around it: what it wants to run, say.
    static func question(_ screen: String) -> String? {
        let lines = screen.split(separator: "\n").map { $0.trimmingCharacters(in: edges) }.filter { !$0.isEmpty }.suffix(22)
        func last(_ r: String) -> Int? { lines.lastIndex { $0.range(of: r, options: [.regularExpression, .caseInsensitive]) != nil } }
        guard let hit = last(question) else { return nil }
        let first = last(#"^\W*(1[.)]|[ay]\])\s"#) ?? hit
        var near = Array(lines[..<min(first, hit)].suffix(3))
        if near.isEmpty || lines[hit].contains("?") { near.append(lines[hit]) }
        if let i = near.lastIndex(where: { $0.hasSuffix("?") }) { near.insert(near.remove(at: i), at: 0) }
        return short(near.joined(separator: " "), 200)
    }
    private static let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "│┃|╭╮╰╯─━═▌▐█"))

    // MARK: Keeping the labels right

    private struct Found {
        var agent = "", status: String?, path: String?, pid = 0, topic = "", folder = "", slot = "", log = Log()
        var isClaude2 = false, isCodex2 = false
        var displayName: String { isClaude2 ? "Claude 2" : agent }
    }

    /// Claude Code keeps one small status file per running chat.
    private func claudeSessions(_ procs: [Int: Proc]) -> [Int: [String: Any]] {
        var r: [Int: [String: Any]] = [:]
        let dir = Logs.home + "/.claude/sessions"
        for f in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where f.hasSuffix(".json") {
            guard let pid = Int(f.dropLast(5)), let p = procs[pid], let d = FileManager.default.contents(atPath: dir + "/" + f),
                  let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
            // A left-over file whose number now belongs to some other program.
            if let ms = j["startedAt"] as? Double, p.started.timeIntervalSince1970 > ms / 1000 + 5 { continue }
            r[pid] = j
        }
        return r
    }

    static func short(_ s: String, _ n: Int = 110) -> String {
        let one = s.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        return one.count > n ? String(one.prefix(n)) + "…" : one
    }

    private static func word(_ status: String?) -> String {
        switch status {
        case "busy", "shell": return "working"
        case "waiting": return "needs you"
        default: return "done"
        }
    }

    /// Cheap: one look at the process table, and only what is new in a few logs.
    private func refresh() {
        guard !busy else { return }
        let mine = Desk.shared.chats.map { ($0, Self.tty($0), $0.title) }
        guard !mine.isEmpty else { return }
        busy = true
        queue.async { [self] in
            let procs = Proc.all(), sessions = claudeSessions(procs), lines = Self.byTerminal(procs)
            let sharedFolders = Self.sharedFolders(lines)
            let got = mine.map { look(lines[$0.1] ?? [], sessions, $0.2, sharedFolders) }
            DispatchQueue.main.async { [self] in
                busy = false
                found = found.filter { Desk.shared.find($0.key) != nil }
                for (m, f) in zip(mine, got) where m.0.win != nil { apply(m.0, f) }
                SameFile.mark()
                Desk.shared.badge()
            }
        }
    }

    /// Busy now, or its log moved in the last half hour. An old edit is not a clash.
    func active(_ p: Pane) -> Bool {
        if p.status == "working" || p.status == "needs you" || p.status == "paused" { return true }
        guard let path = found[p.id]?.path else { return false }
        // OpenCode keeps all its chats in one database, so only the screen tells about this one.
        let changed = path.hasPrefix("opencode:") ? p.screenChanged
            : try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        return changed.map { Date().timeIntervalSince($0) < 1800 } ?? false
    }

    private static func tty(_ p: Pane) -> String { p.term?.tty.replacingOccurrences(of: "/dev/", with: "") ?? "" }

    /// Every terminal's programs, outermost first. Process numbers start over at 99999, so their order says nothing.
    private static func byTerminal(_ procs: [Int: Proc]) -> [String: [Proc]] {
        func depth(_ p: Proc) -> Int {
            var n = 0, q = p
            while let up = procs[q.parent], up.tty == p.tty, n < 50 { n += 1; q = up }
            return n
        }
        return Dictionary(grouping: procs.values.filter { !$0.tty.isEmpty }, by: \.tty)
            .mapValues { $0.map { (depth($0), $0) }.sorted { ($0.0, $0.1.pid) < ($1.0, $1.1.pid) }.map(\.1) }
    }

    /// The Cursor launcher and its Node child share the terminal. The process
    /// that owns store.db identifies the chat even with two open in one folder.
    private static func cursorSession(_ here: [Proc]) -> String? {
        var ids = Set<String>()
        for p in here where agent(p.pid) == "Cursor" || Proc.path(p.pid).contains("/cursor-agent/") {
            for file in Proc.files(p.pid) where file.contains("/.cursor/chats/") && file.hasSuffix("/store.db") {
                let id = URL(fileURLWithPath: file).deletingLastPathComponent().lastPathComponent
                if UUID(uuidString: id) != nil { ids.insert(id) }
            }
        }
        return ids.count == 1 ? ids.first : nil
    }

    /// A chat with no session ID or title cannot claim a neighbor's new log.
    private static func sharedFolders(_ lines: [String: [Proc]]) -> [String: Set<String>] {
        var seen = [String: Set<String>](), dup = [String: Set<String>]()
        for here in lines.values {
            for p in here {
                guard var a = agent(p.pid), ["Cursor", "OpenCode", "Kimi"].contains(a) else { continue }
                if a == "Kimi" { a = "OpenCode" }
                let folder = Proc.folder(p.pid)
                if !folder.isEmpty, !seen[a, default: []].insert(folder).inserted { dup[a, default: []].insert(folder) }
                break
            }
        }
        return dup
    }

    /// Which AI is on this terminal, whether it is busy, and its log.
    private func look(_ here: [Proc], _ sessions: [Int: [String: Any]], _ title: String, _ shared: [String: Set<String>]) -> Found? {
        for p in here {
            guard let a = sessions[p.pid] != nil ? "Claude" : Self.agent(p.pid) else { continue }
            var f = Found(agent: a, pid: p.pid, topic: Self.topic(title, a), folder: Proc.folder(p.pid), slot: Self.slot(p.pid))
            func value(after option: String) -> String? {
                let args = Proc.command(p.pid).args
                guard let i = args.firstIndex(of: option), i + 1 < args.count else { return nil }
                return args[i+1]
            }
            switch a {
            case "Claude":
                // Both launchers run the same binary and share the sessions directory.
                let session = here.lazy.compactMap { q in sessions[q.pid].map { (q.pid, $0) } }.first
                f.pid = session?.0 ?? p.pid
                let config = Proc.command(f.pid, env: ["CLAUDE_CONFIG_DIR"]).env["CLAUDE_CONFIG_DIR"]
                f.isClaude2 = config == Logs.home + "/.claude2"
                guard let s = session else { break }
                f.path = (s.1["sessionId"] as? String).flatMap(logs.claude)
                f.log = f.path.map(logs.read) ?? Log()
                f.status = Self.word(s.1["status"] as? String)
                if f.status == "done", let fromLog = f.log.status { f.status = fromLog }
                return f
            case "Codex":
                let ours = here.filter { Self.agent($0.pid) == a }
                f.path = logs.codex(ours.map(\.pid), Proc.command(ours.last?.pid ?? p.pid).args, topic: f.topic, started: p.started)
                // A new chat has no log yet, only the folder it was started with.
                f.isCodex2 = (f.path ?? Proc.command(ours.last?.pid ?? p.pid, env: ["CODEX_HOME"]).env["CODEX_HOME"].map { $0 + "/" })?
                    .contains("/.codex2/") == true
            case "Grok": f.path = here.lazy.compactMap { self.logs.grok($0.pid) }.first
            case "Antigravity": f.path = here.lazy.compactMap { self.logs.antigravity($0.pid) }.first
            case "Cursor":
                let explicit = value(after: "--resume").flatMap { UUID(uuidString: $0) == nil ? nil : $0 }
                let id = explicit ?? Self.cursorSession(here)
                f.path = id == nil && shared["Cursor"]?.contains(f.folder) == true ? nil : logs.cursor(f.folder, since: p.started, resumed: id)
            case "OpenCode", "Kimi":
                f.path = logs.openCode(f.folder, topic: Self.topic(title, "OpenCode"), since: p.started,
                                       resumed: value(after: "--session") ?? value(after: "-s"),
                                       prompt: value(after: "--prompt") ?? value(after: "-p"),
                                       shared: shared["OpenCode"]?.contains(f.folder) == true)
            default: break
            }
            f.log = f.path.map(logs.read) ?? Log()
            f.status = Self.waitsForPermission(title) ? "needs you" : f.log.status
            return f
        }
        return nil
    }

    private func apply(_ p: Pane, _ f: Found?) {
        let before = (p.label, p.task), was = p.status, old = found[p.id]
        found[p.id] = f
        // Whatever AI runs in this terminal next did not open those chats.
        if let old, old.pid != f?.pid, kill(pid_t(old.pid), 0) != 0 { Owners.handOver(p) } else if old == nil, f == nil { Owners.handOver(p) }
        defer {
            if before != (p.label, p.task) { p.win?.refreshLabels() }
            if p.status == "needs you", was != p.status { Alerts.shared.needs(p) }
            else if p.status == "failed", was == "working" { Alerts.shared.failed(p) }
            // What an old notification said is over.
            else if was != p.status, was == "needs you" || p.status == "working" { Alerts.shared.clear(p.id) }
            if p.status == "working" { p.began = p.began ?? Date() } else if p.status != "needs you", p.status != "paused", let began = p.began {
                p.began = nil // a question does not start the clock again
                if p.status == "done", p.unseen { Alerts.shared.finished(p, after: Date().timeIntervalSince(began)) }
            }
        }
        guard let f else {
            p.agent = ""; p.status = p.pinged ? "needs you" : ""; p.task = ""; p.files = []; p.unseen = false; p.until = ""
            return
        }
        p.agent = f.agent
        p.files = f.log.files
        p.task = p.note ?? (f.log.task.isEmpty ? f.topic : f.log.task)
        p.until = f.log.until
        if f.agent == "Claude", let s = f.status { p.status = s } else {
            let screen = p.term?.live ?? ""
            if screen.hashValue != p.screenHash { p.screenHash = screen.hashValue; p.screenChanged = Date() }
            let still = Date().timeIntervalSince(p.screenChanged)
            if Self.asks(screen, p.title, finished: f.status == "done") { p.status = "needs you" }
            // Long-running jobs may have no visible output. Prefer the log when available.
            else if let s = f.status { p.status = s }
            // No log to go by: a changing screen means it is working.
            else { p.status = still < 5 ? "working" : p.pinged ? "needs you" : "done" }
        }
        if p.job { // idle while it starts, and not done until it has taken its first message
            let id = String(p.id), until = told[id] ?? Date() + 15, left = until.timeIntervalSinceNow
            p.job = f.status != "working" && left > 0 && !(left < 10 && f.status == "done" && !f.log.task.isEmpty)
            told[id] = p.job ? until : nil
        }
        p.status = settle(p.status, String(p.id))
        if let at = f.log.since(p.status) { p.since = at }
        else if was != p.status { p.since = was.isEmpty && ProcessInfo.processInfo.systemUptime - started < 30 ? nil : Date() } // from before this app started
        if p.status == "working" || p.status == "paused" { p.unseen = false }
        // Without a log a screen that moved, say in a smaller window, would look like finished work.
        else if was == "working", p.status != "needs you", p.status != "paused", f.status != nil, !p.isWatched { p.unseen = true }
    }

    private let started = ProcessInfo.processInfo.systemUptime
    private var aged = Date.distantPast
    /// "done 4m" becomes "done 5m", in the windows the user can see.
    private func age() {
        guard Date().timeIntervalSince(aged) > 20 else { return }
        aged = Date()
        for w in Desk.shared.windows where (Desk.hidden || w.window.occlusionState.contains(.visible)) && w.panes.contains(where: { $0.drawn != $0.statusText }) { w.refreshLabels() }
    }

    /// Right after a message the AI has not started yet. Without this, `gdesk wait` would take the old "done" for an answer.
    private func settle(_ status: String, _ id: String) -> String {
        guard ["done", "failed", "interrupted", "paused"].contains(status), let t = told[id], Date() < t else { return status }
        return "working"
    }
    func sent(to id: String) {
        told[id] = max(told[id] ?? .distantPast, Date() + 6)
        if let p = Int(id).flatMap(Desk.shared.find), ["done", "failed", "interrupted", "paused"].contains(p.status) { p.status = "working"; p.since = Date(); p.win?.refreshLabels() }
    }

    /// Fresh check, because the label can be a few seconds old.
    func isAsking(_ p: Pane) -> Bool {
        p.status == "needs you" || Self.asks(p.term?.live ?? "", p.title, finished: found[p.id]?.status == "done")
    }
    static func fit(_ text: String, _ agent: String) -> String {
        oneLine.contains(agent) ? text.split(whereSeparator: \.isNewline).joined(separator: " ") : text
    }
    /// "agy" and "cursor-agent" mean the AI as well as its name does.
    static func means(_ word: String, _ agent: String) -> Bool { agent.lowercased() == word || agents[word] == agent }

    func note(_ text: String, _ c: Chat) {
        if let p = Int(c.id).flatMap(Desk.shared.find) {
            p.note = text.isEmpty ? nil : text
            if !text.isEmpty { p.task = text }
            p.win?.refreshLabels()
        }
        else { notes[c.id] = text.isEmpty ? nil : text }
    }

    // MARK: Who is asking

    /// Finds the chat a command came from by walking up from the program that sent it.
    /// `session` is the conversation number Codex and OpenCode give their commands. They may run those from one shared
    /// background server, where neither the parent programs nor DESK_PANE can be trusted.
    func caller(_ pid: Int, session: String, pane: Int?, tries: Int = 2, _ done: @escaping (Chat?) -> Void) {
        queue.async { [self] in
            let procs = Proc.all()
            var ttys: [String] = [], shared = false, p = pid
            while let q = procs[p], p > 1, p != Int(getpid()) {
                let args = Proc.command(p).args
                if args.contains("app-server") || (args.contains("serve") && args.contains("--service")) { shared = true; break }
                if !q.tty.isEmpty, !ttys.contains(q.tty) { ttys.append(q.tty) }
                p = q.parent
            }
            DispatchQueue.main.async { [self] in
                let here = Desk.shared.chats
                if shared {
                    if session.isEmpty { done(nil); return }
                    // A partial ID can belong to another chat on the same server.
                    if let c = here.lazy.map(self.chat).first(where: { History.session($0) == session }) { done(c); return }
                } else if let p = here.first(where: { ttys.contains(Self.tty($0)) }) { done(chat(p)); return }
                everyone { all in
                    let c = shared ? all.first { History.session($0) == session } : all.first { ttys.contains($0.tty) }
                    if c == nil, shared, tries > 0 { // a brand new conversation shows up at the next scan
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.7) { self.caller(pid, session: session, pane: pane, tries: tries - 1, done) }
                        return
                    }
                    done(c ?? (shared ? nil : pane.flatMap(Desk.shared.find).map(self.chat)))
                }
            }
        }
    }

    // MARK: Everyone, everywhere

    private var ghostty: (Date, [[String]]) = (.distantPast, [])
    private var asking = false

    private static func app(of pid: Int, _ procs: [Int: Proc]) -> String {
        var p = pid
        while let q = procs[p], p > 1 {
            let path = Proc.path(p)
            for a in ["Ghostty", "Orca", "cmux", "Terminal", "iTerm"] where path.contains("/\(a).app/") { return a }
            if path.contains("/Ghostdesk.app/") { return "another Ghostdesk" }
            p = q.parent
        }
        return "another app"
    }
    private static let listScript = """
    tell application "Ghostty"
    set o to ""
    repeat with t in terminals
    set o to o & (id of t) & tab & (tty of t) & tab & (working directory of t) & tab & (name of t) & linefeed
    end repeat
    return o
    end tell
    """

    /// Asks regular Ghostty for its terminals. The first time, macOS asks the user for permission,
    /// so nobody waits long for the answer. Runs on the scan queue.
    private func askGhostty() {
        // Hidden test copies must not put that permission question on their screen.
        if Desk.hidden || ProcessInfo.processInfo.environment["GHOSTDESK_QUIET"] == "1" { return }
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.mitchellh.ghostty").isEmpty { ghostty.1 = []; return }
        guard !asking, Date().timeIntervalSince(ghostty.0) > 4 else { return }
        asking = true
        let got = DispatchSemaphore(value: 0)
        var fresh: [[String]] = []
        slow.async { [self] in
            let rows = Self.run("/usr/bin/osascript", ["-e", Self.listScript], timeout: 120)
                .split(separator: "\n").map { $0.components(separatedBy: "\t") }.filter { $0.count == 4 }
            fresh = rows
            got.signal()
            queue.async { [self] in ghostty = (Date(), rows); asking = false }
        }
        if got.wait(timeout: .now() + 2.5) == .success { ghostty = (Date(), fresh) }
    }

    private func chat(_ p: Pane) -> Chat {
        let f = found[p.id]
        var c = Chat(id: String(p.id), name: p.name, title: f?.topic ?? "", color: color(p),
                    agent: p.agent.isEmpty ? "shell" : p.agent, status: p.status, task: p.task, files: p.files, cwd: p.cwd,
                    place: "Ghostdesk", tty: Self.tty(p), log: f?.path, pid: f?.pid ?? 0, lastTool: f?.log.lastTool ?? "",
                    isClaude2: f?.isClaude2 ?? false, isCodex2: f?.isCodex2 ?? false, isNew: p.unseen)
        c.until = f?.log.until ?? p.until
        c.reason = f?.log.reason ?? ""
        return c
    }

    var local: [Chat] { Desk.shared.chats.map(chat) }

    /// All chats on the Mac. Only runs when somebody asks.
    func everyone(_ done: @escaping ([Chat]) -> Void) {
        let mine = Set(Desk.shared.chats.map(Self.tty)), notes = notes
        queue.async { [self] in
            askGhostty()
            let procs = Proc.all(), sessions = claudeSessions(procs), lines = Self.byTerminal(procs)
            let sharedFolders = Self.sharedFolders(lines)
            let rows = Dictionary(ghostty.1.map { ($0[1].replacingOccurrences(of: "/dev/", with: ""), $0) }) { a, _ in a }
            var out: [Chat] = []
            for (tty, programs) in lines where !mine.contains(tty) {
                let row = rows[tty]
                guard let root = programs.first else { continue }
                if Desk.hidden { // Only the pretend outside chats started by this test.
                    let prefix = Logs.home + "/bin/"
                    guard programs.contains(where: { Proc.command($0.pid).args.prefix(2).contains(where: { $0.hasPrefix(prefix) }) }) else { continue }
                }
                let f = look(programs, sessions, row?[3] ?? "", sharedFolders)
                // A terminal that an AI opened for its own commands is not a chat.
                if row == nil, let up = procs[root.parent], !up.tty.isEmpty { continue }
                let id = "g\(root.pid)"
                guard let f else { // a plain terminal
                    if let row {
                        out.append(Chat(id: id, name: row[3], agent: "shell", status: "", task: "", files: [], cwd: row[2],
                                        place: "Ghostty", tty: tty, ghosttyId: row[0]))
                    }
                    continue
                }
                let own = sessions[f.pid]?["name"] as? String
                var c = Chat(id: id, name: f.slot.isEmpty ? own.map { "\(f.displayName) (\($0))" } ?? f.displayName : "\(f.displayName) \(f.slot)",
                                title: f.topic, color: f.slot, agent: f.agent, status: f.status ?? "open",
                                task: notes[id] ?? (f.log.task.isEmpty ? f.topic : f.log.task), files: f.log.files,
                                cwd: row?[2] ?? f.folder, place: row == nil ? Self.app(of: root.pid, procs) : "Ghostty",
                                tty: tty, ghosttyId: row?[0], log: f.path, pid: f.pid, lastTool: f.log.lastTool, isClaude2: f.isClaude2, isCodex2: f.isCodex2)
                c.until = f.log.until; c.reason = f.log.reason
                out.append(c)
            }
            out.sort { ($0.place, $0.tty) < ($1.place, $1.tty) }
            DispatchQueue.main.async { [self] in
                for i in out.indices { out[i].status = settle(out[i].status, out[i].id) }
                // Looking up Ghostty can take seconds. A local chat can close, start or change identity meanwhile.
                let here = local, current = Set(here.map(\.tty))
                done(here + out.filter { !current.contains($0.tty) })
            }
        }
    }

    // MARK: Bringing a chat here

    /// The command that opens a copy of this conversation. The original is only read.
    func copy(of c: Chat, _ done: @escaping (_ run: String?, _ folder: String, _ why: String) -> Void) {
        queue.async { [self] in
            func end(_ run: String?, _ folder: String = "", _ why: String = "") { DispatchQueue.main.async { done(run, folder, why) } }
            guard ["Claude", "Codex", "Grok"].contains(c.agent) else { end(nil, "", "\(c.agent) has no safe way to copy a conversation. Only Claude, Codex and Grok do."); return }
            guard let path = c.log else { end(nil, "", "No saved conversation there yet. Say something in it first."); return }
            let (args, env) = Proc.command(c.pid, env: ["CODEX_HOME", "CLAUDE_CONFIG_DIR"])
            var flags: [String] = [], run: [String]
            let keep = c.agent == "Claude" ? ["--model", "--effort", "--advisor", "--permission-mode"] : c.agent == "Codex" ? ["--model", "-m"] : ["--model", "-m", "--effort"]
            for (i, a) in args.enumerated() {
                if keep.contains(a), i + 1 < args.count { flags += [a, args[i + 1]] }
                if ["--dangerously-skip-permissions", "--dangerously-bypass-approvals-and-sandbox", "--always-approve"].contains(a) { flags.append(a) }
            }
            let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            switch c.agent {
            case "Claude":
                // The model it is on now can differ from the one it was started with.
                if let m = logs.read(path).model {
                    if let i = flags.firstIndex(of: "--model") { flags[i + 1] = m } else { flags += ["--model", m] }
                }
                run = [c.launcher, "--resume", file, "--fork-session"] + flags
            case "Codex": run = ["codex", "fork", String(file.suffix(36))] + flags
            default: run = ["grok", "--resume", ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent, "--fork-session"] + flags
            }
            let account = env.filter { !(c.isClaude2 && $0.key == "CLAUDE_CONFIG_DIR") }
                .sorted { $0.key < $1.key }.map { "\($0.key)=\(Self.quote($0.value)) " }.joined()
            end(account + run.map(Self.quote).joined(separator: " "), logs.folder(path) ?? c.cwd)
        }
    }

    /// Only copy a finished reply. A prior answer is misleading while the AI is still taking a turn.
    func reply(_ chat: Chat, _ done: @escaping (String?, String?) -> Void) {
        guard chat.status == "done" else {
            let state = chat.status.isEmpty ? "no AI detected" : chat.status
            done(nil, "\(chat.name) · \(state). Try gdesk check \(chat.id).")
            return
        }
        guard let path = chat.log else { done(nil, "Could not match the conversation. Try gdesk read \(chat.id)."); return }
        tail(path) { text in
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                done(nil, "No saved reply here yet. Try gdesk read \(chat.id).")
            } else { done(text, nil) }
        }
    }

    static func quote(_ s: String) -> String {
        s.range(of: "^[A-Za-z0-9_./:=@%+-]+$", options: .regularExpression) != nil ? s : "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    func tail(_ path: String, _ done: @escaping (String) -> Void) {
        queue.async { let t = self.logs.read(path).tail; DispatchQueue.main.async { done(t) } }
    }

    /// Runs a script against regular Ghostty. Values go in as arguments, never pasted into the script.
    func ghostty(_ body: String, _ args: [String], _ done: @escaping (Bool) -> Void) {
        let s = "on run argv\ntell application \"Ghostty\"\nset t to first terminal whose id is (item 1 of argv)\n\(body)\nend tell\nreturn \"ok\"\nend run"
        slow.async {
            let ok = Self.run("/usr/bin/osascript", ["-e", s] + args, timeout: 20).hasPrefix("ok")
            DispatchQueue.main.async { done(ok) }
        }
    }

    func git(_ args: [String], in dir: String, _ done: @escaping (String) -> Void) {
        slow.async {
            let o = Self.run("/usr/bin/git", ["-C", dir] + args, timeout: 10)
            DispatchQueue.main.async { done(o) }
        }
    }
}
