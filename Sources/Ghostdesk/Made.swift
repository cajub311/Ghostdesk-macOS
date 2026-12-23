import AppKit
import Darwin

/// What an AI made for them. `gdesk made PATH` names it; Chat → Open What It Made shows the newest one.
enum Made {
    private struct Saved: Codable { var lists: [String: [String]]; var used: [String] }
    private static let file = WebPane.support.appendingPathComponent("made.json")
    private static var lists: [String: [String]] = [:]
    private static var used: [String] = []
    private static var loaded = false
    private static var opened: [String] = []
    private static let pages: Set<String> = ["html", "htm", "xhtml"]
    private static let pics: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "icns", "svg"]
    private static let safe: Set<String> = pics.union([
        "aac", "aiff", "aif", "caf", "flac", "m4a", "mp3", "wav", "ogg", "opus",
        "mp4", "m4v", "mov", "avi", "mkv", "webm", "mpg", "mpeg",
        "pdf", "txt", "text", "log", "md", "markdown", "csv",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "pages", "numbers", "key", "app",
    ])

    static func handle(_ r: [String: Any], _ from: Pane?, _ reply: @escaping Server.Reply) {
        load()
        let text = r["text"] as? String ?? "", to = r["to"] as? String ?? ""
        func with(_ p: Pane) {
            if text.isEmpty { reply(["ok": shown(p)]); return }
            switch record(text, for: p) {
            case .success(let path): reply(["ok": path])
            case .failure(let e): reply(["error": e.localizedDescription])
            }
        }
        if !to.isEmpty {
            Server.shared.resolve(to) { p, _, e in
                guard let p, p.kind == .chat else { reply(["error": e ?? "That chat is not in Ghostdesk."]); return }
                with(p)
            }
            return
        }
        guard let p = from, p.kind == .chat else {
            reply(["error": "Could not tell which chat this came from. Use --in with a chat number."]); return
        }
        with(p)
    }

    /// Drop pane lists of chats that did not come back, so a reused chat number starts empty.
    static func awake() {
        load()
        promote()
        let live = Set(Desk.shared.chats.map { "pane:\($0.id)" })
        lists = lists.filter { !$0.key.hasPrefix("pane:") || live.contains($0.key) }
        used.removeAll { $0.hasPrefix("pane:") && !live.contains($0) }
        trim()
        save()
    }

    static func keep() { load(); promote(); trim(); save() }

    static func open() {
        load()
        promote()
        guard let p = chatInFront() else {
            tell("Select a chat first."); return
        }
        bump(keys(p))
        let named = items(for: p)
        guard let path = named.last ?? fallback(p) else {
            tell("This chat has not made anything you can open."); return
        }
        show(path, from: p)
    }

    private static func shown(_ p: Pane) -> String {
        promote()
        bump(keys(p))
        let list = items(for: p).suffix(10).reversed()
        return list.isEmpty ? "Nothing named yet for this chat." : list.joined(separator: "\n")
    }

    private static func record(_ raw: String, for p: Pane) -> Result<String, NSError> {
        func fail(_ s: String) -> Result<String, NSError> {
            .failure(NSError(domain: "Ghostdesk", code: 1, userInfo: [NSLocalizedDescriptionKey: s]))
        }
        let path: String
        if let addr = address(raw) { path = addr }
        else {
            path = resolve(raw, cwd: p.cwd)
            guard FileManager.default.fileExists(atPath: path) else { return fail("There is nothing at \(path).") }
        }
        var list = items(for: p)
        list.removeAll { $0 == path }
        list.append(path)
        if list.count > 10 { list.removeFirst(list.count - 10) }
        store(p, list)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { promote() }
        return .success(path)
    }

    private static func show(_ path: String, from p: Pane) {
        if address(path) != nil {
            browse(path, from: p); return
        }
        guard FileManager.default.fileExists(atPath: path) else { tell("That file is no longer there."); return }
        let named = URL(fileURLWithPath: path)
        let real = named.resolvingSymlinksInPath()
        if page(path) || page(real.path) {
            browse(path, from: p); return
        }
        if openable(named) && openable(real) {
            note("open " + path)
            if !Desk.hidden { NSWorkspace.shared.open(named) }
            return
        }
        note("show " + path)
        if !Desk.hidden { NSWorkspace.shared.activateFileViewerSelecting([named]) }
    }

    private static func browse(_ path: String, from p: Pane) {
        let target = address(path) ?? path
        note("browser " + target)
        let owner = String(p.id)
        let pane: Pane
        if let existing = WebPane.browser(for: owner) { pane = existing }
        else {
            pane = WebPane.make(.browser, owner: owner)
            Desk.shared.open(pane, near: p.win, focus: false)
        }
        pane.web?.go(target)
        pane.focus()
    }

    private static func fallback(_ p: Pane) -> String? {
        for f in p.files {
            if let addr = address(f) { return addr }
            let path = resolve(f, cwd: p.cwd)
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if page(path) || picture(path) || app(path) { return path }
        }
        return nil
    }

    private static func chatInFront() -> Pane? {
        guard let f = Desk.shared.front?.focused else { return Desk.shared.chats.last }
        if f.kind == .chat { return f }
        return f.win?.panes.first { $0.kind == .chat }
    }

    private static func items(for p: Pane) -> [String] {
        keys(p).reversed().compactMap { lists[$0] }.first ?? []
    }

    private static func keys(_ p: Pane) -> [String] {
        var k = ["pane:\(p.id)"]
        if let c = Scan.shared.local.first(where: { $0.id == String(p.id) }), let s = History.session(c) { k.append(s) }
        return k
    }

    private static func store(_ p: Pane, _ list: [String]) {
        let k = keys(p)
        for key in k { lists[key] = list }
        bump(k)
        trim()
        save()
    }

    /// Keep the list on the conversation, the way a nickname is, so it comes back with the chat.
    private static func promote() {
        var changed = false
        for p in Desk.shared.chats {
            let pane = "pane:\(p.id)"
            guard let c = Scan.shared.local.first(where: { $0.id == String(p.id) }), let s = History.session(c) else { continue }
            let list = lists[s] ?? lists[pane]
            guard let list else { continue }
            if lists[s] != list { lists[s] = list; changed = true }
            if lists[pane] != list { lists[pane] = list; changed = true }
            bump([s, pane])
        }
        if changed { trim(); save() }
    }

    private static func bump(_ keys: [String]) {
        for k in keys where lists[k] != nil || k.hasPrefix("pane:") {
            used.removeAll { $0 == k }
            used.append(k)
        }
    }

    private static func trim() {
        let live = Set(Desk.shared.chats.compactMap { p -> String? in
            Scan.shared.local.first(where: { $0.id == String(p.id) }).flatMap(History.session)
        })
        var conv = used.filter { !$0.hasPrefix("pane:") && lists[$0] != nil }
        for k in lists.keys where !k.hasPrefix("pane:") && !conv.contains(k) { conv.append(k) }
        var i = 0
        while conv.count > 200, i < conv.count {
            let old = conv[i]
            if live.contains(old) { i += 1; continue }
            conv.remove(at: i)
            lists[old] = nil
            used.removeAll { $0 == old }
        }
        used.removeAll { lists[$0] == nil && !$0.hasPrefix("pane:") }
    }

    private static func load() {
        guard !loaded else { return }
        loaded = true
        guard let data = try? Data(contentsOf: file) else { return }
        if let s = try? JSONDecoder().decode(Saved.self, from: data) { lists = s.lists; used = s.used }
        else if let d = try? JSONDecoder().decode([String: [String]].self, from: data) { lists = d; used = Array(d.keys) }
    }

    private static func save() {
        try? JSONEncoder().encode(Saved(lists: lists, used: used)).write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }

    private static func tell(_ s: String) {
        note("nothing " + s)
        AppDelegate.sorry(s, title: "Nothing to open")
    }

    private static func note(_ s: String) {
        guard Desk.hidden else { return }
        opened.append(s)
        let f = WebPane.support.appendingPathComponent("made-opened")
        try? (opened.joined(separator: "\n") + "\n").write(to: f, atomically: true, encoding: .utf8)
    }

    private static func address(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = t.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") { return t }
        if low == "localhost" || low.hasPrefix("localhost:") || low.hasPrefix("localhost/") { return "http://" + t }
        return nil
    }

    private static func resolve(_ raw: String, cwd: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("~") { t = (t as NSString).expandingTildeInPath }
        if !t.hasPrefix("/") { t = URL(fileURLWithPath: cwd).appendingPathComponent(t).path }
        return URL(fileURLWithPath: t).standardizedFileURL.path
    }

    private static func ext(_ path: String) -> String { URL(fileURLWithPath: path).pathExtension.lowercased() }
    private static func page(_ path: String) -> Bool { pages.contains(ext(path)) }
    private static func picture(_ path: String) -> Bool { pics.contains(ext(path)) }
    private static func app(_ path: String) -> Bool { ext(path) == "app" }

    /// Only kinds on the safe list open. Everything else, including .webloc, .terminal and .jar, goes to Finder.
    private static func openable(_ url: URL) -> Bool {
        if safe.contains(url.pathExtension.lowercased()) { return true }
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }
}
