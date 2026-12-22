import AppKit

/// Saved chats are references to the AI's own files. Never save prompts, shell commands or permissions.
enum History {
    private static let queue = DispatchQueue(label: "saved chats", qos: .userInitiated)
    private static var cache: (Date, [Chat])?
    private static let file = WebPane.support.appendingPathComponent("last-chats.json")
    private static var pending: [String: (pane: Int, agent: String, since: Date)] = [:]
    private static let pinFile = WebPane.support.appendingPathComponent("pinned-chats.json")
    private static var pins = readIDs(pinFile)
    private static var closed: [String] = []
    /// The names the user gave their chats, by conversation, so one comes back with its name.
    private static let nameFile = WebPane.support.appendingPathComponent("chat-names.json")
    private static var names = (try? Data(contentsOf: nameFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    private static func keepNames() {
        let old = names, local = Scan.shared.local
        for p in Desk.shared.chats {
            guard let c = local.first(where: { $0.id == String(p.id) }), let id = session(c) else { continue }
            names[id] = p.nick.isEmpty ? nil : p.nick
        }
        if names != old { try? JSONEncoder().encode(names).write(to: nameFile, options: .atomic) }
    }
    static var previous = readIDs(file)

    private static func readIDs(_ file: URL) -> Set<String> {
        guard let data = try? Data(contentsOf: file), let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(ids)
    }

    static func session(_ c: Chat) -> String? {
        if c.place == "Saved" { return c.id }
        guard let path = c.log else { return nil }
        if path.hasPrefix("opencode:") { return String(path.dropFirst(9)) }
        let u = URL(fileURLWithPath: path)
        switch c.agent {
        case "Claude", "Cursor": return u.deletingPathExtension().lastPathComponent
        case "Codex": return String(u.deletingPathExtension().lastPathComponent.suffix(36))
        case "Grok": return u.deletingLastPathComponent().lastPathComponent
        case "Antigravity": return u.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        default: return nil
        }
    }

    static func isPinned(_ chat: Chat) -> Bool {
        session(chat).map(pins.contains) ?? false
    }

    /// Store only stable session IDs. Never pin a reusable pane number or a chat title.
    static func pin(_ chat: Chat, on: Bool) throws {
        guard let id = session(chat) else {
            throw NSError(domain: "Ghostdesk", code: 1, userInfo: [NSLocalizedDescriptionKey: "No saved conversation matched this chat yet."])
        }
        var next = pins
        if on { next.insert(id) } else { next.remove(id) }
        guard next != pins else { return }
        try JSONEncoder().encode(next.sorted()).write(to: pinFile, options: .atomic)
        pins = next
        if on, chat.place != "Saved" { queue.async { cache = nil } }
        NotificationCenter.default.post(name: pinsChanged, object: nil)
    }
    static let pinsChanged = Notification.Name("GhostdeskPinsChanged")

    static func openHere() -> [String: String] {
        prune()
        var open = pending.mapValues { String($0.pane) }
        for c in Scan.shared.local {
            if let id = session(c) { open[id] = c.id }
        }
        return open
    }

    /// Track closed conversations only for this run. Splitting and joining never call this.
    static func closing(_ pane: Pane) {
        keepNames()
        let entry = pending.first { $0.value.pane == pane.id }
        let startingID = starting(pane) || entry?.value.agent == pane.agent ? entry?.key : nil
        if let entry { pending.removeValue(forKey: entry.key) }
        let live = Scan.shared.local.first { $0.id == String(pane.id) }
        guard let id = live.flatMap(session) ?? startingID else { return }
        closed.removeAll { $0 == id }
        closed.append(id)
        if closed.count > 20 { closed.removeFirst() }
        // The session could have been saved after the last Find lookup.
        queue.async { if cache?.1.contains(where: { $0.id == id }) == false { cache = nil } }
    }

    static func recentlyClosed(_ rows: [Chat]) -> [Chat] {
        let wanted = Set(closed)
        var saved: [String: Chat] = [:]
        for c in rows where wanted.contains(c.id) { saved[c.id] = c }
        return closed.reversed().compactMap { saved[$0] }
    }

    static func reopen(focus: Bool, _ reply: @escaping Server.Reply) {
        guard let id = closed.popLast() else {
            reply(["error": "No recently closed AI chats. Try Find → Saved."]); return
        }
        let origin = Desk.shared.front?.focused?.id
        load { rows in
            guard let c = rows.first(where: { $0.id == id }) else {
                reply(["error": "That conversation is no longer available in Saved."]); return
            }
            resume(c, focus: focus && Desk.shared.front?.focused?.id == origin, reply)
        }
    }

    // Keep a reference while a resumed process is starting or its log has yet to be identified.
    static func starting(_ pane: Pane) -> Bool {
        pending.values.contains { $0.pane == pane.id && Date().timeIntervalSince($0.since) < 20 }
    }

    private static func prune() {
        guard !pending.isEmpty else { return }
        let identified = Set(Scan.shared.local.compactMap { session($0) == nil ? nil : $0.id })
        pending = pending.filter {
            guard let p = Desk.shared.find($0.value.pane), !identified.contains(String(p.id)) else { return false }
            return p.agent == $0.value.agent || (p.agent.isEmpty && starting(p))
        }
    }

    private static var saved: [String]?
    /// Every few seconds and at the end, so a power cut does not bring back an older list.
    static func save() {
        keepNames()
        _ = previous // read before it is replaced
        let ids = openHere().keys.sorted()
        // Nothing found since the app opened: the list from last time still counts.
        guard ids != saved, !(ids.isEmpty && saved == nil) else { return }
        do { try JSONEncoder().encode(ids).write(to: file, options: .atomic); saved = ids }
        catch { NSLog("Ghostdesk could not save the list of chats.") }
    }

    static func load(_ done: @escaping ([Chat]) -> Void) {
        queue.async {
            if cache == nil || Date().timeIntervalSince(cache!.0) > 10 {
                let rows = Archive.load()
                cache = (Date(), rows)
            }
            let rows = cache?.1 ?? []
            DispatchQueue.main.async {
                done(names.isEmpty ? rows : rows.map { var c = $0; if let n = names[c.id] { c.name += " · " + n }; return c })
            }
        }
    }

    static func matches(_ c: Chat, _ words: [Substring]) -> Bool {
        // The launcher's spelling also finds a chat labelled "Claude 2".
        let words = c.isClaude2 ? words.filter { $0 != "claude2" } : words
        let hay = "\(c.id) \(c.name) \(c.agent) \(c.title) \(c.task) \(c.state) \(c.files.joined(separator: " ")) \(c.cwd) \(c.place)".lowercased()
        return words.allSatisfy { word in
            if c.place != "Saved", word.first == "#", word.count > 1 {
                let key = word.dropFirst()
                let digits = key.first == "g" ? key.dropFirst() : key
                if !digits.isEmpty && digits.allSatisfy(\.isNumber) { return key == c.id }
            }
            return hay.contains(word)
        }
    }

    /// Only a validated ID goes into the terminal. Titles, paths and message text never do.
    private static func command(_ c: Chat) -> String? {
        if c.agent == "OpenCode" {
            guard c.id.range(of: #"\Ases_[a-zA-Z0-9_-]{1,100}\z"#, options: .regularExpression) != nil else { return nil }
            return "opencode --session " + c.id
        }
        guard c.id.utf8.count == 36, UUID(uuidString: c.id) != nil else { return nil }
        switch c.agent {
        case "Claude": return c.launcher + " --resume " + c.id
        case "Codex": return c.launcher + " resume " + c.id
        case "Grok": return "grok --resume " + c.id
        case "Antigravity": return "agy --conversation " + c.id
        case "Cursor": return "cursor-agent --resume " + c.id
        default: return nil
        }
    }

    static func resume(_ c: Chat, preview: Bool = false, focus: Bool, _ reply: @escaping Server.Reply) {
        guard let cmd = command(c) else { reply(["error": "This chat has no usable session ID."]); return }
        if preview { reply(["ok": cmd]); return }
        let origin = Desk.shared.front?.focused?.id
        Scan.shared.everyone { all in
            let focus = focus && (Desk.hidden || (NSApp.isActive && Desk.shared.front?.focused?.id == origin))
            prune()
            if let existing = all.first(where: { session($0) == c.id }) {
                closed.removeAll { $0 == c.id }
                if let p = Int(existing.id).flatMap(Desk.shared.find) {
                    if focus { p.focus() }
                } else if focus, let g = existing.ghosttyId {
                    Scan.shared.ghostty("focus t", [g]) { ok in
                        reply(ok ? ["ok": existing.id] : ["error": "That chat is already in Ghostty. I couldn't bring it forward."])
                    }
                    return
                } else if focus { reply(["error": "Already open in \(existing.place) as \(existing.name)."]); return }
                reply(["ok": existing.id]); return
            }
            if let id = pending[c.id]?.pane, let p = Desk.shared.find(id) {
                if focus { p.focus() }
                reply(["ok": String(id)]); return
            }
            var dir: ObjCBool = false
            guard c.cwd.hasPrefix("/"), FileManager.default.fileExists(atPath: c.cwd, isDirectory: &dir), dir.boolValue else {
                reply(["error": "The original folder is missing. \(c.cwd)"]); return
            }
            if let path = c.log, path.hasPrefix("opencode:") ? !Archive.hasOpenCode(c.id) : !FileManager.default.fileExists(atPath: path) {
                reply(["error": "This saved conversation is no longer available."]); return
            }
            // A hidden test must never launch an AI, even if a test calls resume without --show.
            let p = Desk.shared.terminal(input: (Desk.hidden ? "echo TEST " : "") + cmd + "\n", cwd: c.cwd)
            closed.removeAll { $0 == c.id }
            pending[c.id] = (p.id, c.agent, Date())
            if let name = names[c.id] { Nickname.set(p, name) }
            Desk.shared.open(p, focus: focus)
            reply(["ok": String(p.id)])
        }
    }

    /// One after another, so a shared folder or a slow start can't mix them up. Gives back what went wrong.
    static func resumeAll(_ chats: [Chat], failed: [String] = [], _ done: @escaping ([String]) -> Void) {
        guard let c = chats.first else { done(failed); return }
        resume(c, focus: false) { r in
            let why = (r["error"] as? String).map { "\(c.title.isEmpty ? c.agent : c.title): \($0)" }
            resumeAll(Array(chats.dropFirst()), failed: failed + (why.map { [$0] } ?? []), done)
        }
    }

    static func handle(_ r: [String: Any], _ reply: @escaping Server.Reply) {
        let text = (r["text"] as? String ?? "").lowercased()
        let op = r["op"] as? String ?? ""
        if op == "reopen" { reopen(focus: false, reply); return }
        func setPin(_ c: Chat) {
            do {
                try pin(c, on: op == "pin")
                reply(["ok": op == "pin" ? "Pinned" : "Unpinned"])
            } catch { reply(["error": error.localizedDescription]) }
        }
        if (op == "pin" || op == "unpin"), text.range(of: #"^#?g?[0-9]+$"#, options: .regularExpression) != nil {
            Server.shared.resolve(text) { _, c, error in
                guard let c else { reply(["error": error ?? "That is not a chat."]); return }
                setPin(c)
            }
            return
        }
        load { rows in
            if op != "history" {
                let exact = rows.filter { $0.id == (r["text"] as? String) }
                let hits = exact.isEmpty ? rows.filter { $0.id.lowercased().hasPrefix(text) } : exact
                guard !text.isEmpty, hits.count == 1, let c = hits.first else {
                    reply(["error": hits.isEmpty ? "No saved chat with that ID." : "Use a longer ID. More than one saved chat matches."]); return
                }
                if op == "pin" || op == "unpin" { setPin(c); return }
                resume(c, preview: r["show"] as? Bool ?? false, focus: false, reply)
            } else {
                let words = text.split(separator: " "), last = r["last"] as? Bool == true
                let onlyPins = r["pinned"] as? Bool == true, open = openHere()
                let source = r["closed"] as? Bool == true ? recentlyClosed(rows) : rows
                let hits = source.filter { (!last || previous.contains($0.id)) && (!onlyPins || isPinned($0)) && matches($0, words) }
                reply(["ok": hits.map { c -> [String: Any] in
                    var d = c.dict
                    d["pinned"] = isPinned(c)
                    d["openID"] = open[c.id]
                    d["updated"] = c.modified.timeIntervalSince1970
                    return d
                }])
            }
        }
    }

    static func test(_ r: [String: Any], _ reply: Server.Reply) {
        guard Desk.hidden else { return }
        if r["text"] as? String == "save" {
            save()
            previous = readIDs(file)
        }
        if let i = r["section"] as? Int, (0...4).contains(i) { Finder.shared.open(i) }
        reply(["ok": previous.sorted()])
    }
}
