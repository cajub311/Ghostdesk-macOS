import AppKit
import Foundation
import SQLite3

/// Everything a later AI needs from a chat: the user's requests, the answers, the files, and where it ran.
enum Story {
    static func of(_ c: Chat, _ done: @escaping ([String: Any]?, String?) -> Void) {
        DispatchQueue.global().async {
            let got = read(c)
            DispatchQueue.main.async { done(got.0, got.1) }
        }
    }

    private static func read(_ c: Chat) -> ([String: Any]?, String?) {
        guard c.agent != "shell", !c.agent.isEmpty else { return (nil, "No AI is running in that terminal.") }
        guard let path = c.log else { return (nil, "No matching conversation log yet. Say something in it first.") }
        var bag = Bag()
        if path.hasPrefix("opencode:") { bag.openCode(String(path.dropFirst(9))) }
        else { bag.file(path) }
        let folder = c.cwd.isEmpty ? (Logs().folder(path) ?? "") : c.cwd
        return (["requests": bag.requests, "answers": bag.answers, "files": bag.files,
                 "status": c.status, "folder": folder, "session": History.session(c) ?? ""], nil)
    }

    /// Carry On With Another AI…: pick who takes the job, see the handover, then open that AI beside this chat.
    static func ask() {
        guard let p = Desk.shared.front?.focused, p.kind == .chat, !p.agent.isEmpty else {
            AppDelegate.sorry("Select a chat with an AI first.", title: "No chat to carry on")
            return
        }
        AppDelegate.gdesk(["carry", String(p.id), "--show"], title: "Can't carry that chat on") { preview in
            guard !preview.isEmpty else { AppDelegate.sorry("There is nothing to hand over yet.", title: "Can't carry that chat on"); return }
            AppDelegate.box { choose(p, preview) }
        }
    }
    private static func choose(_ p: Pane, _ preview: String) {
        let a = NSAlert()
        a.messageText = "Carry on with which AI?"
        a.informativeText = "A new chat opens beside this one, in the same folder, with this handover as its first message:"
        let list = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        for (name, cmd) in AppDelegate.ais { list.menu?.addItem(withTitle: name, action: nil, keyEquivalent: "").representedObject = cmd }
        let shown = NSTextView.scrollableTextView()
        shown.frame = NSRect(x: 0, y: 34, width: 420, height: 180)
        if let v = shown.documentView as? NSTextView {
            v.string = preview
            v.isEditable = false
            v.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        }
        let both = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 214))
        both.addSubview(shown); both.addSubview(list)
        a.accessoryView = both
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Carry On")
        guard a.runModal() == .alertSecondButtonReturn, let ai = list.selectedItem?.representedObject as? String else { return }
        AppDelegate.gdesk(["carry", String(p.id), ai], title: "That chat was not carried on") { id in
            Int(id).flatMap(Desk.shared.find)?.focus()
        }
    }
}

/// Walks a log once and keeps every request, final answer and file. Parsing of each line stays in Logs.
private struct Bag {
    var requests: [String] = []
    var answers: [String] = []
    var files: [String] = []
    private var log = Log()
    private var pending = ""
    private var seen = Set<String>()

    /// Words that a request, answer, tool call or file record uses. A huge line with none of them is tool output or an image.
    private static let recordWords = ["user", "assistant", "message", "patch", "tool_use", "write", "Write", "edit", "Edit",
                                      "Delete", "delete", "path", "Path", "replace", "Replace", "changes", "item", "turn_",
                                      "task_", "permission", "response_item", "PLANNER", "USER"].map { Data($0.utf8) }

    static func holdsRecord(_ line: Data.SubSequence) -> Bool {
        recordWords.contains { line.range(of: $0) != nil }
    }

    mutating func file(_ path: String) {
        // Mapped, so a log of hundreds of MB is not copied into memory.
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe) else { return }
        guard let last = d.lastIndex(of: 10) else { return }
        for line in d[...last].split(separator: 10) where line.count <= 1_000_000 || Bag.holdsRecord(line) {
            autoreleasepool {
                if let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { add(j, path) }
            }
        }
        flush()
        files = log.touched.filter { seen.insert($0).inserted }
    }

    mutating func openCode(_ id: String) {
        let file = Logs.home + "/.local/share/opencode/opencode.db"
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return }
        sqlite3_busy_timeout(db, 200)
        func rows(_ sql: String) -> [[String]] {
            var s: OpaquePointer?, out: [[String]] = []
            defer { sqlite3_finalize(s) }
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return [] }
            sqlite3_bind_text(s, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            while sqlite3_step(s) == SQLITE_ROW {
                out.append((0..<sqlite3_column_count(s)).map { sqlite3_column_text(s, $0).map { String(cString: $0) } ?? "" })
            }
            return out
        }
        var parts: [String: [[String: Any]]] = [:]
        for r in rows("""
            select p.message_id, case p.type when 'text' then p.data else
              json_object('type','tool','name',json_extract(p.data,'$.name'),
                 'status',json_extract(p.data,'$.state.status'),'path',json_extract(p.data,'$.state.input.path')) end
            from session_part p join session_message m on p.message_id=m.id
            where m.session_id=? and p.type in ('text','tool') and json_valid(p.data) order by p.ordinal
            """) {
            if let part = try? JSONSerialization.jsonObject(with: Data(r[1].utf8)) as? [String: Any] {
                parts[r[0], default: []].append(part)
            }
        }
        for r in rows("select id, type, data from session_message where session_id = ? order by seq") {
            guard let j = try? JSONSerialization.jsonObject(with: Data(r[2].utf8)) as? [String: Any] else { continue }
            switch r[1] {
            case "user":
                asked(j["text"] as? String ?? "")
            case "assistant":
                let content = parts[r[0]] ?? j["content"] as? [[String: Any]] ?? []
                let text = content.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined(separator: "\n")
                if !text.isEmpty { pending = text }
                for c in content where c["type"] as? String == "tool" {
                    let state = c["state"] as? [String: Any]
                    let status = c["status"] as? String ?? state?["status"] as? String
                    if ["edit", "write"].contains(c["name"] as? String ?? ""), status == "completed" || status == nil,
                       let f = c["path"] as? String ?? (state?["input"] as? [String: Any])?["path"] as? String {
                        log.touched.append(f)
                    }
                }
            default: break
            }
        }
        flush()
        files = log.touched.filter { seen.insert($0).inserted }
    }

    private mutating func add(_ j: [String: Any], _ path: String) {
        let type = j["type"] as? String ?? ""
        func texts(_ v: Any?) -> String {
            v as? String ?? (v as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
        }
        func byHim(_ x: [String: Any]) -> Bool { ((x["origin"] as? [String: Any])?["kind"] as? String ?? "human") == "human" }
        func inside(_ s: String, _ tag: String) -> String {
            guard let a = s.range(of: "<\(tag)>") else { return s }
            return String(s[a.upperBound..<(s[a.upperBound...].range(of: "</\(tag)>")?.lowerBound ?? s.endIndex)])
        }
        if path.contains("/rollout-") {
            let p = j["payload"] as? [String: Any] ?? [:]
            if p["type"] as? String == "user_message" { asked(p["message"] as? String ?? "") }
            if p["type"] as? String == "message", type == "response_item", p["role"] as? String == "user" { asked(texts(p["content"])) }
        } else if path.hasSuffix("/chat_history.jsonl") {
            if type == "user", j["synthetic_reason"] == nil { asked(inside(texts(j["content"]), "user_query")) }
        } else if path.hasSuffix("/transcript.jsonl") {
            if type == "USER_INPUT" { asked(inside(texts(j["content"]), "USER_REQUEST")) }
        } else if path.contains("/agent-transcripts/") {
            if j["role"] as? String == "user" { asked(inside(texts((j["message"] as? [String: Any])?["content"]), "user_query")) }
        } else if let late = j["attachment"] as? [String: Any], late["type"] as? String == "queued_command" { // sent while it was working
            if late["commandMode"] as? String == "prompt", byHim(late) { asked(texts(late["prompt"])) }
        } else if type == "user", j["isMeta"] as? Bool != true, j["isSidechain"] as? Bool != true, j["isCompactSummary"] as? Bool != true, byHim(j) {
            // Claude's lastPrompt is cut at 200 characters. The human user line has the full request.
            let content = (j["message"] as? [String: Any])?["content"]
            let bits = content as? [[String: Any]] ?? []
            if bits.isEmpty || bits.contains(where: { $0["type"] as? String == "text" || $0["text"] is String }) || content is String {
                asked(texts(content))
            }
        }
        let before = log.tail
        log.add(j, path)
        if !log.tail.isEmpty, log.tail != before { pending = log.tail }
    }

    private mutating func asked(_ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.hasPrefix("<") || t.hasPrefix("# AGENTS.md") || t.hasPrefix("[From ") { return }
        if requests.last == t { return }
        flush()
        requests.append(t)
    }

    private mutating func flush() {
        let t = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { answers.append(t) }
        pending = ""
    }
}
