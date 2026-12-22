import Foundation
import SQLite3

/// Saved conversations, collected off the main thread only when someone asks.
/// Keep the AI's own title and one short prompt. Never read entire transcripts.
enum Archive {
    private typealias Object = [String: Any]
    private static let home = Logs.home
    private static let fm = FileManager.default

    private static func list(_ path: String) -> [String] {
        (try? fm.contentsOfDirectory(atPath: path)) ?? []
    }
    private static func sample(_ path: String, _ limit: Int, tail: Bool = false) -> Data {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return Data() }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { return Data() }
        if tail, st.st_size > limit { try? file.seek(toOffset: UInt64(st.st_size) - UInt64(limit)) }
        return (try? file.read(upToCount: limit)) ?? Data()
    }
    private static func object(_ data: Data) -> Object? {
        try? JSONSerialization.jsonObject(with: data) as? Object
    }
    private static func rows(_ path: String, _ sql: String, _ use: ([String]) -> Void) {
        var db: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
        sqlite3_busy_timeout(db, 100)
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        while sqlite3_step(statement) == SQLITE_ROW {
            use((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? "" })
        }
    }

    /// The CLI can create a missing session. Recheck before opening a previously cached result.
    static func hasOpenCode(_ id: String) -> Bool {
        guard id.range(of: #"\Ases_[a-zA-Z0-9_-]{1,100}\z"#, options: .regularExpression) != nil else { return false }
        var found = false
        rows(home + "/.local/share/opencode/opencode.db",
             "select id from session_v2 where id = '\(id)' and parent_id is null and time_archived is null") { _ in found = true }
        return found
    }

    private struct Entry {
        var title = "", prompt = "", cwd = ""
        var owner: String?
        var helper = false

        mutating func ask(_ value: Any?) {
            guard prompt.isEmpty else { return }
            var s = value as? String ?? (value as? [Object] ?? []).compactMap { $0["text"] as? String }.joined(separator: " ")
            for tag in ["user_query", "USER_REQUEST"] {
                guard let start = s.range(of: "<\(tag)>")?.upperBound else { continue }
                let rest = s[start...]
                s = String(rest[..<(rest.range(of: "</\(tag)>")?.lowerBound ?? rest.endIndex)])
                break
            }
            s = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.hasPrefix("<"), !s.hasPrefix("# AGENTS.md"), !s.hasPrefix("[From ") else { return }
            prompt = Scan.short(s, 180)
        }

        mutating func parse(_ data: Data, agent: String) {
            for line in data.split(separator: 10) {
                guard let j = object(line) else { continue }
                let type = j["type"] as? String
                switch agent {
                case "Claude":
                    if j["isSidechain"] as? Bool == true { helper = true; return }
                    if type == "session-owner" { owner = j["accountUuid"] as? String }
                    if cwd.isEmpty { cwd = j["cwd"] as? String ?? "" }
                    title = j["customTitle"] as? String ?? j["aiTitle"] as? String ?? title
                    if type == "user", j["isMeta"] as? Bool != true { ask((j["message"] as? Object)?["content"]) }
                    if let last = j["lastPrompt"] { ask(last) }
                case "Codex":
                    guard let p = j["payload"] as? Object else { continue }
                    if type == "session_meta" {
                        if (p["source"] as? Object)?["subagent"] != nil || p["parent_thread_id"] is String { helper = true; return }
                        cwd = p["cwd"] as? String ?? ""
                    }
                    if p["type"] as? String == "user_message" { ask(p["message"]) }
                    if p["role"] as? String == "user" { ask(p["content"]) }
                case "Cursor":
                    if j["role"] as? String == "user" { ask((j["message"] as? Object)?["content"]) }
                case "Grok":
                    if type == "user", j["synthetic_reason"] == nil { ask(j["content"]) }
                case "Antigravity":
                    if type == "USER_INPUT" { ask(j["content"]) }
                default: break
                }
                if !prompt.isEmpty && agent != "Claude" { break }
            }
        }
    }

    static func load() -> [Chat] {
        var chats: [Chat] = []
        // Claude 2 shares Claude's transcript tree. Match the recorded owner without storing credentials.
        let profile = object(sample(home + "/.claude2/.claude.json", 4_000_000))
        let second = (profile?["oauthAccount"] as? Object)?["accountUuid"] as? String
        func add(_ agent: String, _ id: String, _ path: String, _ info: Entry, at: Date? = nil) {
            guard !info.helper else { return }
            let date: Date
            if let at { date = at }
            else {
                guard let attrs = try? fm.attributesOfItem(atPath: path), attrs[.type] as? FileAttributeType == .typeRegular,
                      let stamp = attrs[.modificationDate] as? Date else { return }
                date = stamp
            }
            let cwd = info.cwd.hasPrefix("/") && !info.cwd.contains("\0") ? info.cwd : home
            let title = Scan.short(info.title, 120)
            var c = Chat(id: id, name: agent, title: title.isEmpty ? (info.prompt.isEmpty ? "Chat " + String(id.prefix(12)) : info.prompt) : title, agent: agent, status: "",
                         task: info.prompt, files: [], cwd: cwd, place: "Saved", log: path)
            c.modified = date
            if agent == "Claude", let second, !second.isEmpty, info.owner == second {
                c.isClaude2 = true
                c.name = "Claude 2"
            }
            c.isCodex2 = path.contains("/.codex2/")
            chats.append(c)
        }

        var claude: [String: Entry] = [:]
        for line in sample(home + "/.claude/history.jsonl", 4_000_000, tail: true).split(separator: 10) {
            guard let row = object(line), let id = row["sessionId"] as? String else { continue }
            if let dir = row["project"] as? String { claude[id, default: Entry()].cwd = dir }
            claude[id, default: Entry()].ask(row["display"])
        }
        let projects = home + "/.claude/projects"
        for project in list(projects) {
            let dir = projects + "/" + project
            for name in list(dir) where name.hasSuffix(".jsonl") {
                let id = String(name.dropLast(6)), path = dir + "/" + name
                guard UUID(uuidString: id) != nil else { continue }
                autoreleasepool {
                    var info = claude[id] ?? Entry()
                    info.parse(sample(path, 24_576), agent: "Claude")
                    info.parse(sample(path, 8_192, tail: true), agent: "Claude")
                    if !info.prompt.isEmpty || !info.title.isEmpty { add("Claude", id, path, info) }
                }
            }
        }

        for account in ["/.codex", "/.codex2"] {
            let base = home + account, dir = base + "/sessions"
            var names: [String: String] = [:]
            var prompts: [String: String] = [:]
            for line in sample(base + "/history.jsonl", 2_000_000, tail: true).split(separator: 10) {
                if let j = object(line), let id = j["session_id"] as? String, prompts[id] == nil { prompts[id] = j["text"] as? String }
            }
            for line in sample(base + "/session_index.jsonl", 2_000_000, tail: true).split(separator: 10) {
                if let j = object(line), let id = j["id"] as? String { names[id] = j["thread_name"] as? String }
            }
            guard let files = fm.enumerator(atPath: dir) else { continue }
            for case let file as String in files where file.hasSuffix(".jsonl") && file.contains("rollout-") {
                let id = String(file.dropLast(6).suffix(36)), path = dir + "/" + file
                guard UUID(uuidString: id) != nil else { continue }
                autoreleasepool {
                    var info = Entry(title: names[id] ?? "")
                    info.parse(sample(path, 65_536), agent: "Codex")
                    info.ask(prompts[id])
                    if !info.prompt.isEmpty || !info.title.isEmpty || !info.cwd.isEmpty { add("Codex", id, path, info) }
                }
            }
        }

        let grok = home + "/.grok/sessions"
        for folder in list(grok) {
            for id in list(grok + "/" + folder) where UUID(uuidString: id) != nil {
                autoreleasepool {
                    let base = grok + "/" + folder + "/" + id, path = base + "/chat_history.jsonl"
                    let j = object(sample(base + "/summary.json", 32_768)) ?? [:]
                    guard j["session_kind"] as? String != "subagent" else { return }
                    var info = Entry(title: j["generated_title"] as? String ?? j["session_summary"] as? String ?? "",
                                     cwd: (j["info"] as? Object)?["cwd"] as? String ?? folder.removingPercentEncoding ?? "")
                    if info.title.isEmpty { info.parse(sample(path, 32_768), agent: "Grok") }
                    if !info.prompt.isEmpty || !info.title.isEmpty { add("Grok", id, path, info) }
                }
            }
        }

        let agy = home + "/.gemini/antigravity-cli"
        var summaries: [String: Entry] = [:]
        rows(agy + "/conversation_summaries.db", """
            select conversation_id, title, substr(preview,1,500), workspace_uris, parent_conversation_id
            from conversation_summaries
            """) { r in
            let uris = (try? JSONDecoder().decode([String].self, from: Data(r[3].utf8))) ?? []
            let path = uris.compactMap { URL(string: $0) }.first(where: \.isFileURL)?.path ?? ""
            var info = Entry(title: r[1], cwd: path, helper: !r[4].isEmpty)
            info.ask(r[2])
            summaries[r[0]] = info
        }
        for id in list(agy + "/brain") where UUID(uuidString: id) != nil {
            autoreleasepool {
                let path = agy + "/brain/" + id + "/.system_generated/logs/transcript.jsonl"
                var info = summaries[id] ?? Entry()
                if !info.helper && info.prompt.isEmpty { info.parse(sample(path, 16_384), agent: "Antigravity") }
                if !info.prompt.isEmpty || !info.title.isEmpty { add("Antigravity", id, path, info) }
            }
        }

        let cursor = home + "/.cursor"
        var meta: [String: Entry] = [:]
        for folder in list(cursor + "/chats") {
            let base = cursor + "/chats/" + folder
            for id in list(base) where UUID(uuidString: id) != nil {
                guard let j = object(sample(base + "/" + id + "/meta.json", 8_192)) else { continue }
                meta[id] = Entry(title: j["title"] as? String ?? "", cwd: j["cwd"] as? String ?? "")
            }
        }
        for project in list(cursor + "/projects") {
            let dir = cursor + "/projects/" + project + "/agent-transcripts"
            for id in list(dir) where UUID(uuidString: id) != nil {
                autoreleasepool {
                    let path = dir + "/" + id + "/" + id + ".jsonl"
                    var info = meta[id] ?? Entry()
                    info.parse(sample(path, 65_536), agent: "Cursor")
                    if !info.prompt.isEmpty || !info.title.isEmpty { add("Cursor", id, path, info) }
                }
            }
        }

        let openCode = home + "/.local/share/opencode/opencode.db"
        var requests: [String: String] = [:]
        rows(openCode, """
            select id, (select substr(json_extract(data, '$.text'),1,500) from session_message
                        where session_id = session_v2.id and type = 'user' and json_valid(data) order by seq limit 1)
            from session_v2 where parent_id is null and time_archived is null
            """) { requests[$0[0]] = $0[1] }
        rows(openCode, """
            select id, title, directory, time_updated from session_v2
            where parent_id is null and time_archived is null
            """) { r in
            guard r[0].range(of: #"\Ases_[a-zA-Z0-9_-]{1,100}\z"#, options: .regularExpression) != nil,
                  let ms = Double(r[3]), ms.isFinite else { return }
            var info = Entry(title: r[1], cwd: r[2])
            info.ask(requests[r[0]])
            add("OpenCode", r[0], "opencode:" + r[0], info, at: Date(timeIntervalSince1970: ms / 1000))
        }
        var seen = Set<String>()
        return chats.sorted { $0.modified > $1.modified }.filter { seen.insert($0.id).inserted }
    }
}
