import AppKit
import WebKit

/// Lets the `gdesk` command drive the app. Private socket: only the user's own account can open it.
final class Server {
    static let shared = Server()
    typealias Reply = ([String: Any]) -> Void
    /// What this app was built from. Read at launch, because an install can swap the file while it runs.
    private let built = Bundle.main.infoDictionary ?? [:]

    func start() {
        let path = WebPane.support.appendingPathComponent("gdesk.sock").path
        guard path.utf8.count < 104 else { NSLog("Ghostdesk: folder name too long for the command socket"); return }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { b in path.utf8.enumerated().forEach { b[$0] = $1 } }
        let ok = withUnsafePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0, chmod(path, 0o600) == 0, listen(fd, 128) == 0 else { NSLog("Ghostdesk: command socket failed"); return }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { usleep(50_000); continue }
                // New terminals must not inherit this connection, or the caller waits for them to end.
                _ = fcntl(c, F_SETFD, FD_CLOEXEC)
                var on: Int32 = 1, limit = timeval(tv_sec: 10, tv_usec: 0)
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, 4)
                setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
                // Its own thread, so callers that hang cannot use up the shared ones.
                Thread.detachNewThread { self.serve(c) }
            }
        }
    }

    private func serve(_ c: Int32) {
        var data = Data(), buf = [UInt8](repeating: 0, count: 65536)
        while data.last != 10 {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(contentsOf: buf[0..<n])
            if data.count > 40_000_000 { break }
        }
        var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
        getsockopt(c, SOL_LOCAL, LOCAL_PEERPID, &pid, &size)
        // CLI callers outside recognized chats may have neither a pane nor a
        // conversation ID. Keep independent login sessions in separate browsers.
        let sid = pid > 0 ? getsid(pid) : -1
        let terminal = sid > 0 ? "terminal:\(sid)" : "peer:\(pid)"
        var answered = false
        let reply: Reply = { r in // always called on the main thread
            if answered { return }
            answered = true
            let sender = Thread { // so a huge answer doesn't hold up typing
                var left = 2_000_000
                let safe = Self.jsonReady(r, &left) // anything else would end the app, and `try?` can't stop that
                let out = (left < 0 ? Data("{\"error\":\"That answer is too big. Ask for a smaller part of it.\"}".utf8)
                    : (JSONSerialization.isValidJSONObject(safe) ? try? JSONSerialization.data(withJSONObject: safe) : nil) ?? Data("{\"error\":\"unreadable reply\"}".utf8)) + [10]
                out.withUnsafeBytes { p in
                    var i = 0
                    while i < p.count { let n = write(c, p.baseAddress! + i, p.count - i); if n <= 0 { break }; i += n }
                }
                close(c)
            }
            sender.stackSize = 64 << 20 // letting go of a list 20,000 deep needs more than the usual half MB
            sender.start()
        }
        guard let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            DispatchQueue.main.async { reply(["error": "That was not a complete request."]) }
            return
        }
        DispatchQueue.main.async {
            Scan.shared.caller(Int(pid), session: req["session"] as? String ?? "", pane: req["from"] as? Int) { self.handle(req, $0, terminal, reply) }
        }
    }

    // MARK: Finding a chat by number, color or name

    func resolve(_ s: String, for me: String? = nil, fuzzy: Bool = false, _ done: @escaping (Pane?, Chat?, String?) -> Void) {
        let raw = s.trimmingCharacters(in: .whitespaces).lowercased()
        let q = raw.range(of: "^#g?[0-9]+$", options: .regularExpression) == nil ? raw : String(raw.dropFirst())
        if q.isEmpty { done(nil, nil, "Which chat? Run: gdesk who"); return }
        if let p = Int(q).flatMap(Desk.shared.find), p.kind != .chat { done(p, nil, nil); return }
        Scan.shared.everyone { all in
            var hits = all.filter { $0.id == q }
            if ["claude", "claude2", "claude 2", "codex", "codex2"].contains(q) {
                // A request for a specific login must not fall through to a different one by title.
                hits = all.filter { $0.id != me && $0.place != "another Ghostdesk" && $0.launcher == q.replacingOccurrences(of: " ", with: "") }
            } else if hits.isEmpty, q.range(of: "^g?[0-9]+$", options: .regularExpression) == nil {
                // Closest kind of match first. Someone looking for "claude" never means itself.
                let others = all.filter { $0.id != me && $0.place != "another Ghostdesk" }
                // A task mentioning Cursor must never receive a message or a close meant for Cursor.
                var kinds: [(Chat) -> Bool] = [
                    { $0.name.lowercased() == q && $0.name != $0.agent }, { $0.color.lowercased() == q || Scan.means(q, $0.agent) },
                ]
                if fuzzy {
                    kinds += [{ $0.name.lowercased().contains(q) }, { $0.title.lowercased().contains(q) }, { $0.task.lowercased().contains(q) }]
                }
                hits = kinds.lazy.map { others.filter($0) }.first { !$0.isEmpty } ?? all.filter { $0.name.lowercased() == q }
            }
            guard hits.count == 1, let h = hits.first else {
                done(nil, nil, hits.isEmpty ? "No chat called \(s). Run: gdesk who"
                    : "\(s) matches \(hits.map { "\($0.id) \($0.name)" }.joined(separator: ", ")). Use the number.")
                return
            }
            done(h.place == "Ghostdesk" ? Int(h.id).flatMap(Desk.shared.find) : nil, h, nil)
        }
    }

    /// Messages to one chat go in one at a time, or their text would run together.
    private var lines: [String: [(@escaping () -> Void) -> Void]] = [:]
    private func inTurn(_ id: String, _ work: @escaping (@escaping () -> Void) -> Void) {
        lines[id, default: []].append(work)
        if lines[id]!.count == 1 { next(id) }
    }
    private func next(_ id: String) {
        lines[id]?.first? { [self] in
            lines[id]?.removeFirst()
            if lines[id]?.isEmpty == true { lines[id] = nil } else { next(id) }
        }
    }

    private static let noGhostty = "Ghostty did not take the message. Allow Ghostdesk to control Ghostty in System Settings > Privacy & Security > Automation."

    /// Control characters would press keys instead of being text.
    static func clean(_ text: String) -> String {
        String(text.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control })
    }

    /// Types text into a chat and presses Return. Works here and in regular Ghostty.
    /// `ready` can stop it at the last moment, with a reason. `late` can still stop the Return once the text is in.
    private func deliver(_ text: String, _ p: Pane?, _ c: Chat, enter: Bool, ready: (() -> String?)? = nil, late: ((Chat, Typed) -> String?)? = nil, _ done: @escaping (String?) -> Void) {
        let text = Self.clean(text)
        // Give the AI's input box a moment to take the paste before Return. Long ones need longer.
        let pause = 0.25 + min(1.5, Double(text.utf8.count) / 20_000)
        let typedOnly = " The text is typed there, but Return was not pressed."
        inTurn(c.id) { [self] free in
            let end = { (e: String?) in done(e); DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: free) }
            func running() -> Bool {
                guard ready != nil else { return true }
                return c.pid > 0 && kill(pid_t(c.pid), 0) == 0 && (p == nil || p?.agent == c.agent)
            }
            if let no = ready?() { end(no); return }
            guard running() else { end("That AI has stopped."); return }
            if let p {
                guard let t = p.term, t.surface != nil else { end("That chat has closed."); return }
                let before = t.live
                t.paste(text)
                DispatchQueue.main.asyncAfter(deadline: .now() + pause) {
                    guard t.surface != nil, running() else { end("That chat has closed."); return }
                    // A question can come up while the text goes in, and Return would answer it.
                    if enter, let no = late?(c, Typed(text: text, before: before)) { end(no + typedOnly); return }
                    if enter { _ = t.press("enter") }
                    Scan.shared.sent(to: c.id); end(nil)
                }
            } else if let g = c.ghosttyId {
                func finish(_ ok: Bool) {
                    if ok { Scan.shared.sent(to: c.id) }
                    end(ok ? nil : Self.noGhostty)
                }
                Scan.shared.ghostty("input text (item 2 of argv) to t", [g, text]) { ok in
                    guard ok, enter else { finish(ok); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [self] in
                        // Its screen can't be read, so ask again how that chat is doing.
                        resolve(c.id) { _, now, _ in
                            guard running() else { end("That AI has stopped."); return }
                            if let no = late?(now ?? c, Typed(text: text)) { end(no + typedOnly); return }
                            Scan.shared.ghostty("send key \"enter\" to t", [g], finish)
                        }
                    }
                }
            } else if c.place == "Ghostty" { end(Self.noGhostty) } else { end("That chat is in \(c.place), so it can be read but not typed into.") }
        }
    }

    /// Something the user sends, such as their drawing. It may go along with what the user has half typed, unless it must go `alone`.
    func deliver(_ text: String, to: String, alone: Bool = false, _ done: @escaping (String?) -> Void) {
        resolve(to) { [self] p, c, err in
            guard let c else { done(err ?? "That is not a chat."); return }
            deliver(Scan.fit(text, c.agent), p, c, enter: true, ready: { Self.held(p, c, alone: alone) }, late: { Self.held(p, $0, $1, alone: alone) }, done)
        }
    }
    private static func held(_ p: Pane?, _ c: Chat, _ typed: Typed? = nil, alone: Bool = true) -> String? {
        if c.agent == "shell" { return "No AI is running in that terminal." }
        if alone, let no = Draft.blocks(p) { return no }
        guard typed?.hides(p, c) ?? waiting(p, c) else { return nil }
        return "\(c.name) is waiting for the user to answer a question, and a message now could answer it by accident. Try again later."
    }
    private static func waiting(_ p: Pane?, _ c: Chat) -> Bool { c.status == "needs you" || p.map(Scan.shared.isAsking) == true }

    /// An AI runs the chats it opened itself. A question or unfinished work in any other chat is the user's.
    /// `ai` holds every name that AI goes by. It is empty when the user asks.
    private static func notYours(_ ai: [String], _ p: Pane?, _ c: Chat, closing: Bool) -> String? {
        guard !ai.isEmpty, !ai.contains(c.id), p?.opener.map(ai.contains) != true else { return nil }
        if c.agent == "shell" {
            guard closing, let p, Owners.busy(p) else { return nil }
            return "\(c.name) \(p.status == "needs you" ? "needs the user" : "is still working"), and you did not open it. Only if the user told you to: add --asked."
        }
        let asks = waiting(p, c)
        guard asks || (closing && (c.status == "working" || c.status == "paused")) else { return nil }
        return "\(c.name) is \(asks ? "waiting for the user to answer a question" : "still working"), and you did not open it. Only if the user told you to: add --asked."
    }

    private var greeted = Set<String>()
    private var recent: [String: [Date]] = [:]

    /// One AI writes to another. Says who it is from, and never answers a question meant for the user.
    func tell(_ text: String, to: String, from: Chat?, name: String, _ done: @escaping (String?, String) -> Void) {
        resolve(to, for: from?.id) { [self] p, c, err in
            guard let c else { done(err ?? "That is not a chat.", ""); return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { done("The message is empty.", ""); return }
            if c.id == from?.id { done("That is this chat.", ""); return }
            if c.agent == "shell" { done("No AI is running in \(c.name) (yet). To type into the terminal: gdesk type \(c.id) \"text\"", ""); return }
            // Two AIs being polite to each other could go on all night.
            let pair = "\(from?.id ?? name)>\(c.id)"
            recent[pair] = (recent[pair] ?? []).filter { Date().timeIntervalSince($0) < 600 } + [Date()]
            if recent[pair]!.count > 20 { done("20 messages to \(c.name) in 10 minutes. Stop and check with the user first.", ""); return }
            var head = from.map { "\($0.name), chat \($0.id)" } ?? name
            if let from, greeted.insert(pair).inserted { head += ". Only if it asks something, answer once with: gdesk tell \(from.id) \"...\"" }
            deliver(Scan.fit("[From \(head)] " + text, c.agent), p, c, enter: true, ready: { Self.held(p, c) }, late: { Self.held(p, $0, $1) }) { done($0, c.name) }
        }
    }

    // MARK: Commands

    private func web(_ kind: Pane.Kind, _ from: Pane?, cwd: String? = nil, fresh: Bool = false, owner: String = "") -> Pane {
        let mine = from?.win?.panes.first { $0.kind == kind }, all = Desk.shared.panes.filter { $0.kind == kind }
        let old: Pane?
        switch kind {
        case .browser: old = WebPane.browser(for: owner)
        // One that shows this folder already, or else the one this chat opened. Never another chat's.
        case .changes: old = all.last { $0.cwd == cwd } ?? all.last { $0.opener == owner }
        case .canvas where from?.win != nil: old = mine
        default: old = mine ?? all.last
        }
        if !fresh, let p = old {
            if let cwd, p.cwd != cwd { p.cwd = cwd; p.web?.loadChanges() }
            return p
        }
        let p = WebPane.make(kind, cwd: cwd, owner: owner)
        if kind == .changes { p.opener = owner }
        // Opens beside whoever asked, without stealing the keyboard.
        if !fresh, let from, let win = from.win, kind == .browser || kind == .canvas {
            win.addPreview(p, beside: from)
        } else { Desk.shared.open(p, near: from?.win ?? Desk.shared.windows.last, focus: false) }
        return p
    }

    private func handle(_ r: [String: Any], _ me: Chat?, _ terminal: String, _ reply: @escaping Reply) {
        let from = me.flatMap { Int($0.id) }.flatMap(Desk.shared.find) // nil for chats outside Ghostdesk
        let to = r["to"] as? String ?? "", text = r["text"] as? String ?? ""
        // A shared server can supply a session ID before we know its terminal.
        let session = r["session"] as? String ?? ""
        let owner = me?.id ?? (session.isEmpty ? terminal : "external:" + session)
        // The AI that is asking: by its chat, and by its conversation in case the chat can't be found.
        let ai = Owners.ai(me, from, session: session)
        func fail(_ s: String) { reply(["error": s]) }
        func pane(_ f: @escaping (Pane) -> Void) {
            resolve(to, for: me?.id) { p, _, e in if let p { f(p) } else { fail(e ?? "That chat is not in Ghostdesk.") } }
        }
        /// For typing into a chat, or for what could stop its work: a key or closing it.
        func hands(closing: Bool = false, _ f: @escaping (Pane?, Chat?, _ stop: @escaping () -> String?) -> Void) {
            resolve(to, for: me?.id) { p, c, e in
                if p == nil, c == nil { fail(e ?? "That is not a chat."); return }
                let stop = { r["asked"] as? Bool == true ? nil : c.flatMap { Self.notYours(ai, p, $0, closing: closing) } }
                if let no = stop() { fail(no); return }
                f(p, c, stop)
            }
        }
        func page(_ p: Pane, _ js: String, _ a: [String: Any] = [:]) {
            p.web!.call(js, a) { v, e in if let e { fail(e) } else { reply(["ok": v ?? ""]) } }
        }
        func picture(_ p: Pane) {
            let finish = { (d: Data?) in d.map { reply(["ok": WebPane.save($0)]) } ?? fail("No picture yet. The window may be hidden.") }
            if let t = p.term { finish(t.png()) } else { p.web!.picture(finish) }
        }

        switch r["op"] as? String ?? "" {
        case "history", "resume", "pin", "unpin", "reopen": History.handle(r, reply)
        case "about":
            reply(["ok": ["commit": built["GhostdeskCommit"] ?? "", "edits": built["GhostdeskEdits"] ?? "",
                          "project": built["GhostdeskProject"] ?? "", "pid": Int(getpid()), "newer": Newer.ready] as [String: Any]])
        case "me":
            guard let me else { fail("Could not identify the calling chat. Run gdesk who."); return }
            reply(["ok": me.dict])
        case "who":
            Scan.shared.everyone { all in
                reply(["ok": all.map { c in
                    var d = c.dict
                    d["me"] = me?.id == c.id
                    if let w = Desk.shared.windows.firstIndex(where: { $0.panes.contains { String($0.id) == c.id } }) { d["window"] = w + 1 }
                    return d
                }])
            }
        case "views": reply(["ok": Desk.shared.panes.filter { $0.kind != .chat }.map { ["id": String($0.id), "kind": $0.kind.rawValue, "title": $0.title] }])
        case "replies":
            // One scan for a whole team. Preserve request order even if answers arrive out of order.
            guard let ids = r["ids"] as? [String], (1...24).contains(ids.count), Set(ids).count == ids.count,
                  ids.allSatisfy({ $0.range(of: #"\Ag?[1-9][0-9]{0,11}\z"#, options: .regularExpression) != nil })
            else { fail("Use 1 to 24 distinct chat numbers from gdesk who."); return }
            Scan.shared.everyone { all in
                var rows: [[String: String]] = ids.map { ["id": $0, "status": "missing"] }
                let group = DispatchGroup()
                for (i, id) in ids.enumerated() {
                    guard let c = all.first(where: { $0.id == id }) else { continue }
                    rows[i]["name"] = c.name
                    rows[i]["status"] = c.status.isEmpty ? "open" : c.status
                    group.enter()
                    Scan.shared.reply(c) { text, why in
                        rows[i]["reply"] = text
                        rows[i]["error"] = why
                        group.leave()
                    }
                }
                group.notify(queue: .main) { reply(["ok": rows]) }
            }
        case "reply":
            resolve(to, for: me?.id, fuzzy: true) { _, c, e in
                guard let c else { fail(e ?? "That is not a chat."); return }
                Scan.shared.reply(c) { text, why in
                    if let text { reply(["ok": text]) } else { fail(why ?? "No reply yet.") }
                }
            }
        case "spread":
            let n = Desk.shared.spread()
            reply(["ok": "Spread \(n) window\(n == 1 ? "" : "s")"])
        case "keys": Keys.handle(reply)
        case "read":
            resolve(to, for: me?.id, fuzzy: true) { p, c, e in
                if let t = p?.term { reply(["ok": t.text(scrollback: r["all"] as? Bool ?? false)]) }
                else if let log = c?.log { Scan.shared.tail(log) { reply(["ok": $0]) } }
                else { fail(e ?? "This one keeps no log that can be read from here, and Ghostty does not show other apps its screen.") }
            }
        case "tell":
            tell(text, to: to, from: me, name: r["name"] as? String ?? "another chat") { e, who in e.map(fail) ?? reply(["ok": "sent to \(who)"]) }
        case "next":
            Queue.shared.handle(r, me, reply)
        case "send":
            hands { p, c, stop in
                guard let c else { fail("That is not a chat."); return }
                self.deliver(text, p, c, enter: r["enter"] as? Bool ?? true, late: { _, _ in stop() }) { $0.map(fail) ?? reply(["ok": "sent"]) }
            }
        case "find": resolve(to, for: me?.id, fuzzy: true) { _, c, e in c.map { reply(["ok": $0.dict]) } ?? fail(e ?? "That is not a chat.") }
        case "pull":
            resolve(to, for: me?.id) { p, c, e in
                guard let c, p == nil else { fail(e ?? "That chat is already in Ghostdesk."); return }
                if c.agent == "shell" { fail("No AI is running there."); return }
                if c.status == "working" || c.status == "paused", r["show"] as? Bool != true { fail("\(c.name) is still working. Pull it when it is done: gdesk wait \(c.id)"); return }
                Scan.shared.copy(of: c) { run, folder, why in
                    guard let run else { fail(why); return }
                    if r["show"] as? Bool == true { reply(["ok": "cd \(Scan.quote(folder)) && \(run)"]); return }
                    let n = Desk.shared.terminal(input: run + "\n", cwd: folder)
                    n.opener = ai.first
                    Desk.shared.open(n, near: from?.win, focus: false)
                    reply(["ok": String(n.id)])
                }
            }
        case "key":
            hands(closing: true) { p, _, _ in
                guard let p else { fail("That chat is not in Ghostdesk."); return }
                p.term?.press(text) == true ? reply(["ok": "pressed"]) : fail("Unknown key \(text)")
            }
        case "new":
            let run = r["run"] as? String
            let from = (r["beside"] as? Int).flatMap(Desk.shared.find) ?? from
            let p = Desk.shared.terminal(input: run.map { $0 + "\n" }, cwd: r["cwd"] as? String)
            p.opener = ai.first
            p.job = r["job"] as? Bool == true
            if r["join"] as? Bool == true, let w = from?.win { Desk.shared.keepingKeyboard { w.add(p, beside: from); w.makeRoom() } }
            else { Desk.shared.open(p, near: from?.win, tabOf: r["tab"] as? Bool == true ? from?.win : nil, focus: false) }
            reply(["ok": String(p.id)])
        case "join":
            pane { p in
                self.resolve(text) { q, _, e in
                    guard p.win != nil, let q, let w = q.win else { fail(e ?? "That chat is not in Ghostdesk."); return }
                    if p === q { fail("Those are the same chat."); return }
                    if !ai.isEmpty, p === Desk.shared.keyboard, !Desk.inView(w.window) {
                        fail("the user is typing in \(p.name), and the user can't see the window it would move to. Try again later."); return
                    }
                    Desk.shared.join(p, into: w); reply(["ok": "joined"])
                }
            }
        case "split-off": pane { Desk.shared.popOut($0); reply(["ok": "on its own"]) }
        case "show":
            resolve(to) { p, c, e in
                if let p { p.focus(); NSApp.activate(ignoringOtherApps: true); reply(["ok": "shown"]) }
                else if let g = c?.ghosttyId { Scan.shared.ghostty("focus t", [g]) { $0 ? reply(["ok": "shown"]) : fail("Ghostty did not answer.") } }
                else { fail(e ?? "That chat is in another app.") }
            }
        case "close":
            hands(closing: true) { p, _, _ in
                guard let p else { fail("That chat is not in Ghostdesk."); return }
                Desk.shared.keepingKeyboard(ai.isEmpty) { p.close() }; reply(["ok": "closed"])
            }
        case "doing": if let me { Scan.shared.note(text, me); reply(["ok": "noted"]) } else { fail("Could not tell which chat this came from.") }
        case "shot": pane(picture)
        case "canvas": let p = web(.canvas, from); reply(["ok": String(p.id)])
        case "draw":
            let preview = web(.canvas, from)
            // Route automatic placement through one view, even if two windows show the board.
            let canvas = Desk.shared.panes.filter { $0.kind == .canvas }.min { $0.id < $1.id } ?? preview
            page(canvas, "return draw(items, by)", ["items": r["items"] ?? [], "by": me?.name ?? r["by"] as? String ?? "AI"])
        case "canvas-read": page(web(.canvas, from), "return read()")
        case "canvas-clear": page(web(.canvas, from), "return wipe()")
        case "canvas-shot":
            let p = web(.canvas, from), ids = r["ids"] as? [String] ?? []
            if ids.isEmpty { picture(p) }
            else { p.web!.picture(of: ids) { d, e in d.map { reply(["ok": WebPane.save($0)]) } ?? fail(e ?? "No picture yet. The window may be hidden.") } }
        case "browse":
            let addon = r["addon"] as? Bool == true
            let p = web(.browser, from, fresh: addon || r["fresh"] as? Bool == true, owner: owner)
            p.isAddon = addon
            p.web!.go(text) { error in
                if let error { fail(error); return }
                reply(["ok": ["id": String(p.id), "title": p.title, "url": p.web!.view.url?.absoluteString ?? ""]])
            }
        case "page":
            guard let p = to.isEmpty ? WebPane.browser(for: owner) : Int(to).flatMap(Desk.shared.find), p.kind == .browser
            else { fail(to.isEmpty ? "No browser open. Run: gdesk browse ADDRESS" : "No browser with that number."); return }
            switch text {
            case "shot": picture(p)
            case "back":
                let view = p.web!.view
                guard view.canGoBack else { fail("There is no page to go back to."); return }
                let was = view.backForwardList.currentItem, end = Date() + 10
                view.goBack()
                func look() {
                    let item = view.backForwardList.currentItem
                    if view.isLoading || item === was, Date() < end { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: look); return }
                    // The list moves at once, so only the page itself knows whether it was replaced.
                    page(p, """
                        if (late && location.href !== late) throw new Error('The page before is still loading after 10 seconds. Still showing: ' + location.href);
                        return 'back\\nNow on: ' + document.title + '\\n' + location.href;
                        """, ["what": "text", "late": view.isLoading ? item?.url.absoluteString ?? "" : ""])
                }
                look()
            case "js": page(p, r["js"] as? String ?? "")
            default: page(p, Self.pageJS, ["what": text, "ref": r["ref"] as? String ?? "", "value": r["value"] as? String ?? ""])
            }
        case "name": pane { Nickname.set($0, text); reply(["ok": $0.name]) }
        case "made": Made.handle(r, from, reply)
        case "changes": reply(["ok": String(web(.changes, from, cwd: r["cwd"] as? String, owner: owner).id)])
        // Used by the self-check: runs the same "are these stacked?" rule the mouse drag uses.
        case "stack-test" where Desk.hidden:
            pane { p in
                self.resolve(text) { q, _, _ in
                    guard let a = p.win, let b = q?.win else { fail("missing"); return }
                    let f = b.window.frame, dx = r["dx"] as? Double ?? 0, dy = r["dy"] as? Double ?? 0
                    a.window.setFrameOrigin(NSPoint(x: f.minX + dx, y: f.maxY - a.window.frame.height + dy))
                    let hit = Desk.stacked(a.window.frame, on: f)
                    if hit { Desk.shared.join(a, into: b) }
                    reply(["ok": hit])
                }
            }
        case "story":
            resolve(to, for: me?.id, fuzzy: true) { _, c, e in
                guard let c else { fail(e ?? "That is not a chat."); return }
                Story.of(c) { d, why in if let d { reply(["ok": d]) } else { fail(why ?? "No story.") } }
            }
        default: if !SelfTest.handle(r, reply) { fail("Unknown command") }
        }
    }

    private static let dates: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions.insert(.withFractionalSeconds); return f }()
    /// Turns what JSON can't hold into text: NaN, Infinity, dates, half an emoji, and a value inside itself.
    /// `left` is how many more values may go in. A small loop of shared lists can stand for billions.
    private static func jsonReady(_ v: Any, _ left: inout Int, _ above: [AnyObject] = []) -> Any {
        left -= 1
        if left < 0 { return "" }
        if let s = v as? String { return String(decoding: s.utf16, as: UTF16.self) }
        if let n = v as? NSNumber {
            let x = n.doubleValue
            if x.isFinite { return n }
            return x.isNaN ? "NaN" : x > 0 ? "Infinity" : "-Infinity"
        }
        if let d = v as? Date { return d.timeIntervalSince1970.isNaN ? "Invalid Date" : dates.string(from: d) }
        let me = v as AnyObject
        if above.contains(where: { $0 === me }) { return "[Circular]" }
        if above.count > 100 { return "…" }
        if let a = v as? [Any] { return a.map { jsonReady($0, &left, above + [me]) } }
        if let m = v as? [String: Any] {
            return Dictionary(m.map { (String(decoding: $0.utf16, as: UTF16.self), jsonReady($1, &left, above + [me])) }) { a, _ in a }
        }
        return v
    }

    /// Reads and works a web page by numbered elements.
    private static let pageJS = #"""
    const short = (s, n) => (s = String(s ?? '').trim().replace(/\s+/g, ' ')).length > n ? s.slice(0, n) + '…' : s;
    const vis = e => { const r = e.getBoundingClientRect(), s = getComputedStyle(e); return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.display !== 'none'; };
    const where = () => { const d = document.scrollingElement; return d && d.scrollHeight > innerHeight + 5 ? `scrolled ${Math.round(d.scrollTop)} of ${d.scrollHeight - innerHeight}` : ''; };
    const secret = e => e.type === 'password' || /passw|one-time-code|cc-(number|csc)/i.test([e.name, e.id, e.autocomplete].join(' '));
    const label = e => short(e.getAttribute('aria-label') || (e.labels && e.labels[0] && e.labels[0].innerText) || (e.tagName === 'SELECT' || e.isContentEditable ? '' : e.innerText ?? e.textContent) || e.placeholder || e.getAttribute('data-placeholder') || e.title || (e.querySelector && e.querySelector('img[alt]') || {}).alt || e.name || e.id, 90);
    // Frames from the same site and open shadow roots count as part of the page.
    const roots = [document], closed = [];
    for (let i = 0; i < roots.length; i++) for (const e of roots[i].querySelectorAll('*')) {
      if (e.shadowRoot) roots.push(e.shadowRoot);
      if (e.tagName === 'IFRAME' && (vis(e) || what === 'errors')) { let d = null; try { d = e.contentDocument; } catch {} if (d) roots.push(d); else closed.push(e.src); }
    }
    if (what === 'text') {
      // innerText of a part that is not drawn gives its hidden words. What fills a slot is in the page's own text already.
      const bare = e => getComputedStyle(e).display === 'contents';
      const drawn = e => !e || (bare(e) ? drawn(e.parentElement || e.getRootNode().host) : e.getClientRects().length > 0);
      const words = n => [...n.childNodes].map(c => c.nodeType === 3 ? c.data : c.nodeType !== 1 ? '' : bare(c) ? (c.assignedNodes?.().length ? '' : words(c))
        : drawn(c) ? c.innerText ?? c.textContent : '').filter(t => t.trim()).join('\n');
      const shown = r => r.body ? r.body.innerText : drawn(r.host) ? words(r) : '';
      const t = roots.map(shown).filter(Boolean).join('\n\n');
      return document.title + '\n' + location.href + '\n\n' + t.slice(0, 30000) + (t.length > 30000 ? `\n… ${t.length - 30000} more letters` : '');
    }
    if (what === 'errors') {
      const all = roots.flatMap(r => r.defaultView?.__gdeskErrors || []);
      const unread = closed.slice(0, 5).map(u => 'A frame could not be checked' + (u ? ': ' + short(u, 200) : ''));
      if (closed.length > 5) unread.push(`… and ${closed.length - 5} more frames`);
      if (!all.length) return unread.length ? [...unread, 'The rest of the page has no errors: ' + location.href].join('\n') : 'No errors since this page loaded: ' + location.href;
      const out = all.map((e, i) => `${i + 1}. ${e.what.trim().replace(/\n/g, '\n   ')}` + (e.where && !e.what.includes(e.where) ? '\n   ' + e.where : '') + (e.times > 1 ? `\n   ${e.times} times` : ''));
      if (location.protocol === 'file:' && all.some(e => e.what === 'Script error.')) {
        const path = decodeURIComponent(location.pathname), cut = path.lastIndexOf('/');
        out.push('', '"Script error." is all the Mac tells about a page opened as a file. To see the real error, run this in the background:',
          `  python3 -m http.server 8123 --bind 127.0.0.1 --directory '${path.slice(0, cut).replace(/'/g, `'\\''`)}'`,
          `Then: gdesk browse '127.0.0.1:8123/${location.pathname.slice(location.pathname.lastIndexOf('/') + 1)}' and gdesk page errors. Stop the server when done.`);
      }
      if (unread.length) out.push(...unread);
      return out.join('\n');
    }
    if (what === 'look') {
      const pick = 'a[href],button,input,textarea,select,summary,[role=button],[role=link],[role=tab],[role=checkbox],[role=radio],[role=switch],[role=menuitem],[role=option],[role=combobox],[role=textbox],[contenteditable=""],[contenteditable=true],[contenteditable=plaintext-only],[onclick]';
      const all = window.__gdesk = [], out = []; let more = 0; all.said = [];
      for (const r of roots) for (const e of r.querySelectorAll(pick)) {
        // A file or check box is often hidden behind a nicer label.
        if (e.type === 'hidden' || !(vis(e) || e.type === 'file' || [...(e.labels || [])].some(vis))) continue;
        if (all.length >= 300) { more++; continue; }
        all.push(e);
        const tag = e.tagName, box = /^(checkbox|radio)$/.test(e.type), typed = 'value' in e && !/^(BUTTON|LI)$/.test(tag) && !box;
        const kind = tag === 'INPUT' ? e.type : tag === 'A' ? 'link' : e.isContentEditable ? 'textbox' : short(e.getAttribute('role'), 30) || tag.toLowerCase();
        const name = label(e); all.said.push(name);
        let s = `[${all.length}] ${kind} ${name}`;
        if (secret(e)) s += e.value ? ' (filled, hidden)' : ' (empty)';
        else if (tag === 'SELECT') s += ` = ${short([...e.selectedOptions].map(o => o.text).join(', '), 60)} (choices: ${[...e.options].slice(0, 12).map(o => short(o.text, 30)).join(' | ')}${e.options.length > 12 ? ' | …' : ''})`;
        else if (typed && e.value && e.value !== name) s += ' = ' + short(e.value.replace(/^.*\\/, ''), 60);
        else if (e.isContentEditable && e.innerText.trim()) s += ' = ' + short(e.innerText, 60);
        if (tag === 'A' && e.getAttribute('href') && !e.getAttribute('href').startsWith('javascript:')) s += ' → ' + short(e.host === location.host && e.protocol === location.protocol ? e.pathname.replace(location.protocol === 'file:' ? /^.*\// : /^$/, '') + e.search + e.hash : e.href, 80);
        if (e.checked || e.getAttribute('aria-checked') === 'true') s += ' (on)'; else if (box) s += ' (off)';
        if (e.getAttribute('aria-selected') === 'true') s += ' (selected)';
        if (e.getAttribute('aria-expanded') === 'true') s += ' (open)';
        if (e.disabled || e.getAttribute('aria-disabled') === 'true') s += ' (disabled)';
        out.push(s);
      }
      if (more) out.push(`… ${more} more. Use: gdesk page js`);
      for (const u of closed.filter(Boolean).slice(0, 5)) out.push('A frame from another site, open it on its own to use it: ' + short(u, 200));
      if (!out.length) out.push('Nothing to click or fill. Read it with: gdesk page text');
      return [document.title, location.href, where(), ...out].filter(Boolean).join('\n');
    }
    if (what === 'scroll') {
      const by = value === 'up' ? -0.85 : 0.85, d = document.scrollingElement;
      let e = document.elementFromPoint(innerWidth / 2, innerHeight / 2);
      // Many apps scroll a part in the middle, not the page itself.
      while (e && e !== d && e !== document.body && !(e.scrollHeight > e.clientHeight + 5 && /auto|scroll/.test(getComputedStyle(e).overflowY))) e = e.parentElement;
      if (!e || e === document.body) e = d;
      e.scrollBy({top: e.clientHeight * by, behavior: 'instant'});
      return `scrolled, at ${Math.round(e.scrollTop)} of ${e.scrollHeight - e.clientHeight}`;
    }
    const all = window.__gdesk || [], e = all[ref - 1], w = e?.ownerDocument.defaultView; // no window: its frame is gone
    if (!e?.isConnected || !w) throw new Error(`No item ${ref} on this page now. Run: gdesk page look`);
    if (e.disabled) throw new Error(`Item ${ref} is disabled`);
    // Pages reuse a button for something else, so "Keep" can be "Delete" by now. Only the first use is checked: using it may change what it says.
    const said = all.said[ref - 1], now = label(e);
    all.said[ref - 1] = null;
    if (said != null && now !== said) throw new Error(`Item ${ref} was "${said}" and now says "${now}", so nothing was done. If that is right, do it again. If not, run: gdesk page look`);
    e.scrollIntoView({block: 'center', behavior: 'instant'});
    const click = () => {
      const r = e.getBoundingClientRect(), o = {bubbles: true, cancelable: true, composed: true, view: w, clientX: r.x + r.width / 2, clientY: r.y + r.height / 2, button: 0};
      e.dispatchEvent(new w.PointerEvent('pointerdown', {...o, buttons: 1, isPrimary: true, pointerType: 'mouse'})); e.dispatchEvent(new w.MouseEvent('mousedown', {...o, buttons: 1}));
      e.focus({preventScroll: true});
      e.dispatchEvent(new w.PointerEvent('pointerup', {...o, isPrimary: true, pointerType: 'mouse'})); e.dispatchEvent(new w.MouseEvent('mouseup', o));
      if (typeof e.click === 'function') e.click(); else e.dispatchEvent(new w.MouseEvent('click', o));
    };
    if (what === 'click') { click(); return 'clicked'; }
    if (what === 'fill') {
      if (e.type === 'file') { const was = e.files[0]; e.click(); await new Promise(r => setTimeout(r, 300)); if (!e.files.length || e.files[0] === was) throw new Error('No file was chosen. Check the path.'); return 'chose ' + e.files[0].name; }
      if (/^(checkbox|radio)$/.test(e.type)) { const on = !/^(off|no|false|0|)$/i.test(value); if (e.checked !== on) e.click(); return e.checked ? 'on' : 'off'; }
      if (e.readOnly) throw new Error(`Item ${ref} can't be changed`);
      e.focus({preventScroll: true});
      if (e.isContentEditable) {
        const d = e.ownerDocument, s = w.getSelection(); s.selectAllChildren(e);
        if (!d.execCommand(value ? 'insertText' : 'delete', false, value)) { e.textContent = value; e.dispatchEvent(new w.InputEvent('input', {bubbles: true, inputType: 'insertText', data: value})); }
        return 'filled';
      }
      let v = value;
      if (e.tagName === 'SELECT') {
        const o = [...e.options], q = v.trim().toLowerCase(), hit = o.find(x => x.value === v) || o.find(x => x.text.trim().toLowerCase() === q) || o.find(x => q && x.text.toLowerCase().includes(q));
        if (!hit) throw new Error('No such choice. Choices: ' + o.slice(0, 40).map(x => x.text.trim()).join(' | '));
        v = hit.value;
      }
      const p = e.tagName === 'TEXTAREA' ? w.HTMLTextAreaElement : e.tagName === 'SELECT' ? w.HTMLSelectElement : e.tagName === 'INPUT' ? w.HTMLInputElement : null;
      if (!p) throw new Error(`Item ${ref} is not something to fill in. Try: gdesk page click ${ref}`);
      // React and friends only notice a change made through the browser's own setter.
      Object.getOwnPropertyDescriptor(p.prototype, 'value').set.call(e, v);
      e.dispatchEvent(new w.InputEvent('input', {bubbles: true, inputType: 'insertText', data: v})); e.dispatchEvent(new w.Event('change', {bubbles: true}));
      if (secret(e)) return 'filled';
      return e.tagName === 'SELECT' ? 'chose ' + e.selectedOptions[0].text.trim() : e.value === v ? 'filled' : `filled, but the box now says "${short(e.value, 80)}"`;
    }
    if (what === 'enter') {
      e.focus({preventScroll: true});
      const key = t => e.dispatchEvent(new w.KeyboardEvent(t, {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true}));
      const go = key('keydown') && key('keypress');
      if (go && (e.tagName === 'TEXTAREA' || e.isContentEditable)) e.ownerDocument.execCommand('insertText', false, '\n');
      else if (go && e.tagName === 'INPUT' && e.form) { const b = [...e.form.elements].find(x => x.type === 'submit' || x.type === 'image'); if (b) b.click(); else e.form.requestSubmit(); }
      else if (go && /^(A|BUTTON|SUMMARY)$/.test(e.tagName)) e.click();
      key('keyup'); return 'pressed Enter';
    }
    throw new Error('Unknown page command ' + what);
    """#
}
