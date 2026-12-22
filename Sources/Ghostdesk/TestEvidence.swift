import Foundation

/// Inspect on demand. A finished conversation, an assistant saying "passed",
/// and a command without a matching result are all different things.
enum TestEvidence {
    typealias Row = [String: Any]
    private static let none = "No test result found for this request. Coverage is unknown."
    private static let pattern = #"^(?:\./check\.sh|pytest|vitest|jest|cargo test|go test|swift test|npm test|npm run test|bun test|pnpm test|xcodebuild test|python[0-9.]* -m (?:pytest|unittest)|python[0-9.]* (?:[^\s]*/)?tests/[^\s]+)(?:$|\s)"#

    static func read(_ chat: Chat) -> String {
        guard let path = chat.log, path.hasSuffix(".jsonl"), ["Codex","Claude"].contains(chat.agent),
              let h = FileHandle(forReadingAtPath: path) else { return none }
        defer { try? h.close() }
        let limit: UInt64 = 4 * 1024 * 1024
        guard let size = try? h.seekToEnd() else { return none }
        do { try h.seek(toOffset: size > limit ? size - limit : 0) } catch { return none }
        guard let data = try? h.read(upToCount: Int(limit)) else { return none }
        var pending = [String: String](), results = [String]()
        var known = false
        func begin() { known = true; pending.removeAll(); results.removeAll() }
        func start(_ id: String?, _ cmd: String?) {
            guard known, let id, !id.isEmpty, let raw = cmd else { return }
            let cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cmd.rangeOfCharacter(from: CharacterSet(charactersIn: ";&|\n\r\0")) == nil,
                  let hit = cmd.range(of: pattern, options: .regularExpression) else { return }
            // Retain only the test runner, never the full command, its arguments or its output.
            let name = cmd[hit].trimmingCharacters(in: .whitespacesAndNewlines)
            pending[id] = name.contains("tests/") ? "Python tests" : name
        }
        func finish(_ id: String?, _ result: String) {
            guard let id, let test = pending.removeValue(forKey: id) else { return }
            results.append(test + "  ·  " + result)
        }
        for line in data.split(separator: 10) {
            guard let j = try? JSONSerialization.jsonObject(with: line) as? Row, j["isSidechain"] as? Bool != true else { continue }
            if chat.agent == "Codex", let p = j["payload"] as? Row {
                let id = p["call_id"] as? String
                switch p["type"] as? String {
                case "task_started", "user_message": begin()
                case "message" where p["role"] as? String == "user": begin()
                case "function_call" where ["exec_command","shell_command"].contains(p["name"] as? String ?? ""):
                    if let s = p["arguments"] as? String, let args = try? JSONSerialization.jsonObject(with: Data(s.utf8)) as? Row {
                        start(id, args["cmd"] as? String ?? args["command"] as? String)
                    }
                case "function_call_output":
                    let text = String((p["output"] as? String ?? "").prefix(400))
                    if let hit = text.range(of: #"(?m)^(?:Process exited with code |Exit code: )-?\d+"#, options: .regularExpression) {
                        finish(id, String(text[hit]))
                    }
                case "exec_command_end":
                    if let args = p["command"] as? [String] {
                        if args.count == 3, ["-lc","-c"].contains(args[1]) { start(id, args.last) }
                        else { start(id, args.joined(separator: " ")) }
                    }
                    if let code = p["exit_code"] as? Int { finish(id, "Exit code: \(code)") }
                default: break
                }
            } else if chat.agent == "Claude", let msg = j["message"] as? Row {
                let parts = msg["content"] as? [Row] ?? []
                if j["type"] as? String == "user", msg["content"] is String || parts.contains(where: { $0["type"] as? String == "text" }) { begin() }
                for item in parts {
                    if item["type"] as? String == "tool_use", item["name"] as? String == "Bash" {
                        start(item["id"] as? String, (item["input"] as? Row)?["command"] as? String)
                    }
                    if item["type"] as? String == "tool_result", let error = item["is_error"] as? Bool {
                        finish(item["tool_use_id"] as? String, error ? "Tool reported an error" : "Tool returned without error")
                    }
                }
            }
        }
        let rows = results + pending.values.sorted().map { $0 + "  ·  No final status recorded" }
        if rows.isEmpty { return none }
        return (["#\(chat.id) · \(chat.agent) · Latest request", chat.cwd, ""] + Array(rows.suffix(16))
             + ["", "These are command results. Individual cases, edits made afterward and untested features still need checking."]).joined(separator: "\n")
    }
}
