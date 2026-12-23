import CryptoKit
import Foundation
import SQLite3

/// What one chat's own log says: the last request, files touched lately, the last reply and whether it is busy.
struct Log {
    var own = "", helping = "", tail = "", model: String?
    var status: String?        // working, needs you, done, failed, interrupted, paused, or nil when unknown
    var until = "", reason = ""
    var touched: [String] = []
    var lastTool = ""
    var asked: Date?, ended: Date? // when the last turn began and ended, by the log's own clock
    var hold = false           // a rate_limit with no pause line after it yet

    var task: String { Scan.short(own.isEmpty ? helping : own) }
    var files: [String] {
        var seen = Set<String>()
        return Array(touched.reversed().filter { seen.insert($0).inserted }.prefix(4))
    }

    /// What the user asked for wins. A message from another chat only counts when there is nothing else.
    mutating func asked(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Codex and Grok put their own instructions in the log as if the user had typed them.
        if t.isEmpty || t.hasPrefix("<") || t.hasPrefix("# AGENTS.md") { return }
        guard t.hasPrefix("[From "), let end = t.firstIndex(of: "]") else { own = t; return }
        let who = t[..<end].dropFirst(6).prefix { $0 != "," && $0 != "." }
        helping = "helping \(who): \(t[t.index(after: end)...].trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    /// One line of a log. Each AI writes its own format; the file's name says whose it is.
    mutating func add(_ j: [String: Any], _ path: String) {
        let type = j["type"] as? String ?? "", before = status
        defer {
            if status != before {
                if status == "working" { asked = Self.time(j) } else if ["done", "failed", "interrupted"].contains(status) { ended = Self.time(j) }
            }
        }
        func texts(_ v: Any?) -> String {
            v as? String ?? (v as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        func inside(_ s: String, _ tag: String) -> String {
            guard let a = s.range(of: "<\(tag)>") else { return s }
            return String(s[a.upperBound..<(s[a.upperBound...].range(of: "</\(tag)>")?.lowerBound ?? s.endIndex)])
        }
        if path.contains("/rollout-") { codex(type, j["payload"] as? [String: Any] ?? [:], texts) }
        else if path.hasSuffix("/chat_history.jsonl") { // Grok
            if type == "user", j["synthetic_reason"] == nil { asked(inside(texts(j["content"]), "user_query")) }
            guard type == "assistant" else { return }
            let t = texts(j["content"])
            if !t.isEmpty { tail = t }
            for c in j["tool_calls"] as? [[String: Any]] ?? [] where ["search_replace", "write"].contains(c["name"] as? String ?? "") {
                let a = (c["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                if let f = a?["file_path"] as? String { touched.append(f) }
            }
        } else if path.hasSuffix("/events.jsonl") { // Grok
            switch type {
            case "turn_started", "permission_resolved": status = "working"
            case "permission_requested": status = "needs you"
            case "turn_ended":
                status = j["outcome"] as? String == "error" ? "failed" : "done"
                if status == "failed" { reason = texts(j["message"] ?? j["error"]) }
            default: break
            }
        } else if path.hasSuffix("/transcript.jsonl") { // Antigravity
            let calls = j["tool_calls"] as? [[String: Any]] ?? []
            switch type {
            case "USER_INPUT": asked(inside(texts(j["content"]), "USER_REQUEST")); status = "working"
            case "PLANNER_RESPONSE":
                status = calls.isEmpty || j["status"] as? String == "CANCELED" ? "done" : "working"
                if let t = j["content"] as? String { tail = t }
            case "ERROR_MESSAGE": status = "done"
            default: break
            }
            for c in calls where ["edit_file", "write_file"].contains(c["name"] as? String ?? "") {
                if let f = (c["args"] as? [String: Any])?["Path"] as? String { touched.append(f.trimmingCharacters(in: ["\""])) }
            }
        } else if path.contains("/agent-transcripts/") { // Cursor
            if type == "turn_ended" {
                switch j["status"] as? String {
                case "failed", "error": status = "failed"
                case "cancelled", "canceled", "interrupted": status = "interrupted"
                default: status = "done"
                }
            }
            let parts = (j["message"] as? [String: Any])?["content"]
            if j["role"] as? String == "user" {
                asked(inside(texts(parts), "user_query"))
                status = "working"; tail = ""; lastTool = ""
            }
            guard j["role"] as? String == "assistant" else { return }
            let content = parts as? [[String: Any]] ?? []
            let t = parts as? String ?? texts(content.filter { $0["type"] as? String == "text" })
            if !t.isEmpty { tail = t }
            var usedTool = false
            for c in content where c["type"] as? String == "tool_use" {
                usedTool = true
                guard let name = c["name"] as? String else { continue }
                lastTool = name
                if ["StrReplace", "Write", "Edit", "Delete"].contains(name),
                   let f = (c["input"] as? [String: Any])?["path"] as? String { touched.append(f) }
            }
            // Newer Cursor logs often skip turn_ended. Tools mean the turn is still going;
            // a text-only reply is the finished answer.
            if usedTool { status = "working" }
            else if !t.isEmpty { status = "done" }
        } else { claude(j, type, texts) }
    }

    /// Text of a Claude system or assistant line, from the places those logs use.
    private func said(_ j: [String: Any], _ texts: (Any?) -> String) -> String {
        if let s = j["content"] as? String { return s }
        if let s = j["message"] as? String { return s }
        if let m = j["message"] as? [String: Any] { return texts(m["content"]) }
        return texts(j["content"])
    }

    private static let clock: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static func time(_ j: [String: Any]) -> Date? { (j["timestamp"] as? String).flatMap(clock.date) }
    /// How long it has been in this status is only known when both ends of the turn are in order.
    func since(_ status: String) -> Date? {
        switch status {
        case "working": return (asked ?? .distantPast) >= (ended ?? .distantPast) ? asked : nil
        case "done", "failed", "interrupted": return (ended ?? .distantPast) >= (asked ?? .distantPast) ? ended : nil
        default: return nil
        }
    }

    private mutating func claude(_ j: [String: Any], _ type: String, _ texts: (Any?) -> String) {
        if j["isSidechain"] as? Bool != true, j["isMeta"] as? Bool != true, let m = j["message"] as? [String: Any] {
            // What a tool gave back is also a "user" line, but not a new turn.
            if type == "user", m["content"] is String || (m["content"] as? [[String: Any]])?.contains(where: { $0["type"] as? String == "text" }) == true { asked = Self.time(j) }
            if type == "assistant", m["stop_reason"] as? String == "end_turn" { ended = Self.time(j) }
        }
        if type == "user" { hold = false; if status == "paused" || status == "failed" { status = nil; reason = ""; until = "" } } // the user wrote again: the old pause or error is over
        if hold, type != "system" { status = "failed"; hold = false }
        if let p = j["lastPrompt"] as? String { asked(p); return }
        let line = said(j, texts).trimmingCharacters(in: .whitespacesAndNewlines)
        if type == "system" {
            if line.hasPrefix("Usage limit reached · set to continue automatically") || line.hasPrefix("Goal paused · usage limit reached") {
                status = "paused"; hold = false; reason = line
                if let r = line.range(of: "automatically at ") {
                    until = String(line[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                }
            } else if line.hasPrefix("Automatic continue stopped") {
                status = "failed"; hold = false; reason = line; until = ""
            } else if line.hasPrefix("Usage limit reset") {
                status = nil; hold = false; reason = ""; until = ""
            }
            return
        }
        guard type == "assistant", j["isSidechain"] as? Bool != true, let m = j["message"] as? [String: Any] else { return }
        if j["error"] as? String == "rate_limit" { hold = true; reason = line.isEmpty ? "rate_limit" : line; return }
        if j["isApiErrorMessage"] as? Bool == true { return }
        status = nil; hold = false; reason = ""; until = ""
        if let v = m["model"] as? String, v.hasPrefix("claude-") { model = v }
        for c in m["content"] as? [[String: Any]] ?? [] {
            if let t = c["text"] as? String { tail = t }
            if ["Edit", "Write", "NotebookEdit"].contains(c["name"] as? String ?? ""),
               let f = (c["input"] as? [String: Any])?["file_path"] as? String { touched.append(f) }
        }
    }

    private mutating func codex(_ type: String, _ p: [String: Any], _ texts: (Any?) -> String) {
        let item = p["item"] as? [String: Any] ?? [:]
        switch p["type"] as? String ?? "" {
        case "task_started": status = "working"
        case "task_complete":
            if let err = p["error"], !(err is NSNull) {
                status = "failed"
                if let e = err as? [String: Any] { reason = e["message"] as? String ?? e["type"] as? String ?? "" }
                else { reason = err as? String ?? p["message"] as? String ?? "" }
                if reason.isEmpty { reason = p["message"] as? String ?? p["last_agent_message"] as? String ?? "" }
            } else { status = "done"; reason = "" }
        case "turn_aborted": status = "done"
        case "user_message": asked(p["message"] as? String ?? "") // older versions
        case "agent_message": tail = p["message"] as? String ?? tail
        case "message" where type == "response_item":
            if p["role"] as? String == "user" { asked(texts(p["content"])) }
            if p["role"] as? String == "assistant" { tail = texts(p["content"]) }
        case "custom_tool_call" where p["name"] as? String == "apply_patch":
            for l in (p["input"] as? String ?? "").split(separator: "\n") {
                for mark in ["*** Update File: ", "*** Add File: "] where l.hasPrefix(mark) { touched.append(String(l.dropFirst(mark.count))) }
            }
        default: break
        }
        for ch in [p["changes"], item["changes"]] { if let ch = ch as? [String: Any] { touched += ch.keys.sorted() } }
    }
}

/// Finds and reads the logs. Only ever used on the scan queue.
final class Logs {
    // The self-check points this at a folder of made-up logs.
    static let home = ProcessInfo.processInfo.environment["GHOSTDESK_LOGS"] ?? NSHomeDirectory()
    private let fm = FileManager.default
    private var open: [String: (end: UInt64, log: Log)] = [:]

    /// Reads only what was added since last time.
    func read(_ path: String) -> Log {
        if path.hasPrefix("opencode:") { return opencode[path]?.log ?? Log() }
        guard let h = FileHandle(forReadingAtPath: path) else { return Log() }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if let o = open[path], o.end <= size {
            if o.end < size { open[path] = parse(h, from: o.end, o.log, path) }
        } else {
            if open.count > 60 { open = [:] }
            for window: UInt64 in [600_000, 12_000_000] { // look further back only when the request is not near the end
                open[path] = parse(h, from: size > window ? size - window : 0, Log(), path)
                if size <= window || open[path]?.log.task != "" { break }
            }
        }
        var log = open[path]?.log ?? Log()
        if log.hold { log.status = "failed"; log.hold = false }
        if path.hasSuffix("/chat_history.jsonl") {
            let ev = read((path as NSString).deletingLastPathComponent + "/events.jsonl")
            log.status = ev.status
            if !ev.reason.isEmpty { log.reason = ev.reason }
        }
        return log
    }

    private func parse(_ h: FileHandle, from: UInt64, _ start: Log, _ path: String) -> (end: UInt64, log: Log) {
        try? h.seek(toOffset: from)
        let d = (try? h.readToEnd()) ?? Data()
        // The last line may still be half written. Leave it for next time.
        guard let last = d.lastIndex(of: 10) else { return (from, start) }
        var log = start
        for line in d[...last].split(separator: 10) {
            autoreleasepool {
                if let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { log.add(j, path) }
            }
        }
        return (from + UInt64(last - d.startIndex + 1), log)
    }

    /// The folder a chat was started in, from the top of its log.
    func folder(_ path: String) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        for line in ((try? h.read(upToCount: 400_000)) ?? Data()).split(separator: 10) {
            guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if let c = j["cwd"] as? String ?? (j["payload"] as? [String: Any])?["cwd"] as? String { return c }
        }
        return nil
    }

    private func list(_ dir: String) -> [String] { (try? fm.contentsOfDirectory(atPath: dir)) ?? [] }
    private func date(_ path: String) -> Date { (try? fm.attributesOfItem(atPath: path)[.modificationDate] as? Date) ?? .distantPast }

    // MARK: Which log belongs to which chat

    func claude(_ sid: String) -> String? {
        let base = Self.home + "/.claude/projects/"
        return list(base).lazy.map { base + $0 + "/" + sid + ".jsonl" }.first(where: fm.fileExists)
    }

    func grok(_ pid: Int) -> String? {
        guard let d = fm.contents(atPath: Self.home + "/.grok/active_sessions.json"),
              let all = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]],
              let sid = all.last(where: { $0["pid"] as? Int == pid })?["session_id"] as? String else { return nil }
        let base = Self.home + "/.grok/sessions/"
        return list(base).lazy.map { base + $0 + "/" + sid + "/chat_history.jsonl" }.first(where: fm.fileExists)
    }

    func antigravity(_ pid: Int) -> String? {
        for f in Proc.files(pid) where f.contains("/antigravity-cli/presence/") && f.hasSuffix(".lock") {
            let id = ((f as NSString).lastPathComponent as NSString).deletingPathExtension
            return Self.home + "/.gemini/antigravity-cli/brain/\(id)/.system_generated/logs/transcript.jsonl"
        }
        return nil
    }

    /// Cursor files its chats under a fingerprint of the folder.
    func cursor(_ folder: String, since: Date, resumed: String? = nil) -> String? {
        let id: String
        if let resumed { id = resumed }
        else {
            let sum = Insecure.MD5.hash(data: Data(folder.utf8)).map { String(format: "%02x", $0) }.joined()
            let chats = Self.home + "/.cursor/chats/\(sum)/"
            let hits = list(chats).filter { date(chats + $0 + "/meta.json") >= since }
            guard hits.count == 1 else { return nil }
            id = hits[0]
        }
        let base = Self.home + "/.cursor/projects/"
        return list(base).lazy.map { base + $0 + "/agent-transcripts/\(id)/\(id).jsonl" }.first(where: fm.fileExists)
    }

    private var codexFound: [Int: (topic: String, when: Date, path: String)] = [:]
    /// Codex may hold its own log, or leave it to a background server, where only the start time and title tell chats apart.
    func codex(_ pids: [Int], _ args: [String], topic: String, started: Date) -> String? {
        guard let pid = pids.first else { return nil }
        if let c = codexFound[pid], c.topic == topic, Date().timeIntervalSince(c.when) < 15 { return c.path }
        guard let path = findCodex(pids, args, topic, started) else { return nil }
        if codexFound.count > 60 { codexFound = [:] }
        codexFound[pid] = (topic, Date(), path)
        return path
    }

    private func findCodex(_ pids: [Int], _ args: [String], _ topic: String, _ started: Date) -> String? {
        let held = pids.flatMap(Proc.files).filter { $0.contains("/rollout-") && $0.hasSuffix(".jsonl") }.sorted()
        let homes = [".codex", ".codex2"].map { "\(Self.home)/\($0)/" }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy/MM/dd"
        func saved(_ id: String, in cwd: String? = nil) -> String? {
            // The first 48 bits of the Codex UUID give the day of the original rollout.
            guard let ms = Int(id.replacingOccurrences(of: "-", with: "").prefix(12), radix: 16) else { return nil }
            let made = day.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
            for h in homes {
                let dir = h + "sessions/" + made + "/"
                if let f = list(dir).first(where: { $0.hasPrefix("rollout-") && $0.hasSuffix("-" + id + ".jsonl") }),
                   cwd == nil || folder(dir + f) == cwd { return dir + f }
            }
            return nil
        }
        // An explicit resume must never borrow a same-title chat if its own log is missing.
        if let i = args.firstIndex(of: "resume"), i + 1 < args.count, UUID(uuidString: args[i + 1]) != nil {
            let id = args[i + 1].lowercased()
            return held.first { $0.hasSuffix("-" + id + ".jsonl") } ?? saved(id)
        }
        // Titles are often shared, so this only picks between candidates, newest first.
        var titled: [String] = []
        if !topic.isEmpty {
            for h in homes {
                for l in String(decoding: fm.contents(atPath: h + "session_index.jsonl") ?? Data(), as: UTF8.self).split(separator: "\n").reversed() {
                    guard let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any],
                          let id = j["id"] as? String, let n = j["thread_name"] as? String, n == topic else { continue }
                    titled.append(id)
                }
            }
        }
        func isTitled(_ f: String) -> Bool { titled.contains { f.hasSuffix($0 + ".jsonl") } }
        if let f = held.first(where: isTitled) ?? held.first { return f }

        let here = pids.first.map(Proc.folder) ?? ""
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        // A new chat's file is stamped within a few seconds of the program starting.
        var fresh: [(Double, String)] = []
        for h in homes {
            let dir = h + "sessions/" + day.string(from: started) + "/"
            for f in list(dir) where f.hasPrefix("rollout-") {
                guard let t = stamp.date(from: String(f.dropFirst(8).prefix(19))) else { continue }
                let gap = t.timeIntervalSince(started)
                if gap > -2, gap < 10, folder(dir + f) == here { fresh.append((abs(gap), dir + f)) }
            }
        }
        let born = fresh.min { $0.0 < $1.0 }?.1
        if let born, titled.isEmpty || isTitled(born) { return born }
        for id in titled.prefix(5) {
            if let path = saved(id, in: args.contains(id) ? nil : here) { return path }
        }
        return born
    }

    private var opencode: [String: (when: Date, log: Log)] = [:]
    /// OpenCode keeps everything in one database. Returns "opencode:<session id>".
    func openCode(_ folder: String, topic: String, since: Date, resumed: String? = nil, prompt: String? = nil, shared: Bool = false) -> String? {
        let file = Self.home + "/.local/share/opencode/opencode.db"
        guard fm.fileExists(atPath: file) else { return nil }
        let when = max(date(file), date(file + "-wal"))
        let key = [folder, topic, resumed ?? "", String(since.timeIntervalSince1970), String(shared)].joined(separator: "\n")
        if let c = openCodeFound[key], c.when == when { return c.id }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 200)
        func rows(_ sql: String, _ a: String) -> [[String]] {
            var s: OpaquePointer?, out: [[String]] = []
            defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(s, 1, a, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            while sqlite3_step(s) == SQLITE_ROW {
                out.append((0..<sqlite3_column_count(s)).map { sqlite3_column_text(s, $0).map { String(cString: $0) } ?? "" })
            }
            return out
        }
        let field = resumed == nil ? "directory" : "id"
        let all = rows("""
            select id, coalesce(title,''), time_created, coalesce(time_busy,0) > coalesce(time_idle,0) from session_v2
            where \(field) = ? and parent_id is null and time_archived is null order by time_updated desc limit 20
            """, resumed ?? folder)
        let short = topic.trimmingCharacters(in: CharacterSet(charactersIn: ".…"))
        let new = all.filter { (Double($0[2]) ?? 0) / 1000 >= since.timeIntervalSince1970 }
        let titled = all.filter { !short.isEmpty && $0[1].hasPrefix(short) }
        // Same folder and even the same title are common. Prefer the launch request or an explicit resume.
        var selected: [String]?
        if let resumed { selected = all.first { $0[0] == resumed } }
        else if let prompt, !prompt.isEmpty {
            let matches = new.filter { row in
                let first = rows("select json_extract(data,'$.text') from session_message where session_id=? and type='user' order by seq limit 1", row[0])
                return first.first?.first == prompt
            }
            // The launch might not have saved its first prompt yet. A similar title can belong to a neighbor.
            if matches.count == 1 { selected = matches[0] }
        } else if titled.count == 1 { selected = titled[0] }
        else if !shared, new.count == 1, short.isEmpty { selected = new[0] }
        guard let s = selected else { return nil }
        var log = Log()
        log.status = s[3] == "1" ? "working" : "done"

        // OpenCode 2 stores the visible answer and tool calls separately. Fetch only
        // text and tool metadata, without the contents of files or command output.
        var parts: [String: [[String: Any]]] = [:]
        for r in rows("""
            with recent as (select id from session_message where session_id=? order by seq desc limit 200)
            select p.message_id, case p.type when 'text' then p.data else
              json_object('type','tool','name',json_extract(p.data,'$.name'),
                 'status',json_extract(p.data,'$.state.status'),'path',json_extract(p.data,'$.state.input.path')) end
            from session_part p join recent on p.message_id=recent.id
            where p.type in ('text','tool') and json_valid(p.data) order by p.ordinal
            """, s[0]) {
            if let part = try? JSONSerialization.jsonObject(with: Data(r[1].utf8)) as? [String: Any] {
                parts[r[0], default: []].append(part)
            }
        }
        var pendingQuestion = false
        for r in rows("select id, type, data from session_message where session_id = ? order by seq desc limit 200", s[0]).reversed() {
            guard let j = try? JSONSerialization.jsonObject(with: Data(r[2].utf8)) as? [String: Any] else { continue }
            switch r[1] {
            case "user":
                log.asked(j["text"] as? String ?? "")
                log.tail = ""; log.lastTool = ""; pendingQuestion = false
            case "idle":
                if log.status != "working", let outcome = j["outcome"] as? String, ["failed", "interrupted", "succeeded"].contains(outcome) {
                    log.status = outcome == "succeeded" ? "done" : outcome
                }
            case "assistant":
                // Older versions kept parts inline in the assistant message.
                let content = parts[r[0]] ?? j["content"] as? [[String: Any]] ?? []
                let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
                if !text.isEmpty { log.tail = text }
                for c in content where c["type"] as? String == "tool" {
                    guard let tool = c["name"] as? String else { continue }
                    log.lastTool = tool
                    let state = c["state"] as? [String: Any]
                    let status = c["status"] as? String ?? state?["status"] as? String
                    if tool == "question", status == "running" { pendingQuestion = true }
                    if ["edit", "write"].contains(tool), status == "completed" || status == nil,
                       let file = c["path"] as? String ?? (state?["input"] as? [String: Any])?["path"] as? String { log.touched.append(file) }
                }
            default: break
            }
        }
        if log.status == "working" && pendingQuestion { log.status = "needs you" }
        let id = "opencode:" + s[0]
        if openCodeFound.count > 60 { openCodeFound = [:]; opencode = [:] }
        opencode[id] = (when, log)
        openCodeFound[key] = (when, id)
        return id
    }
    private var openCodeFound: [String: (when: Date, id: String)] = [:]
}
