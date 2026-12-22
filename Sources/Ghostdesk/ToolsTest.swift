import AppKit

extension DeskTools {
    /// All actions stay inside a hidden test instance. The normal socket never
    /// exposes this panel, its selections or its buttons.
    func test(_ r: [String: Any], _ p: Pane?, _ reply: @escaping Server.Reply) {
        guard Desk.hidden else { reply(["error": "test only"]); return }
        let action = r["text"] as? String ?? ""
        if busy && action != "state" { reply(["error": "busy"]); return }
        let index = r["index"] as? Int ?? 0
        if let name = r["tool"] as? String, let t = Tool(rawValue: name) { tool = t }
        if let value = r["value"] as? String { prompts[tool] = value }
        if let quote = r["quote"] as? String { selected = quote }
        if let want = r["expected"] as? String { expected = want }
        let d = queue.indices.contains(index) ? queue[index] : nil
        let menu = NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "Show" }?.item(withTitle: "Tools…")
        switch action {
        case "menu":
            guard let item = menu, let action = item.action, NSApp.sendAction(action, to: item.target, from: item),
                  panel != nil else { reply(["error": "Tools menu unavailable"]); return }
        case "picture":
            guard let v = panel?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else {
                reply(["error": "Tools view unavailable"]); return
            }
            v.layoutSubtreeIfNeeded()
            v.cacheDisplay(in: v.bounds, to: rep)
            guard let png = rep.representation(using: .png, properties: [:]) else { reply(["error": "No picture"]); return }
            reply(["ok": WebPane.save(png)]); return
        case "open":
            guard let p else { reply(["error": "missing pane"]); return }
            open(p)
        case "launch": launch()
        case "next": launch(true)
        case "refresh": refresh()
        case "load": loadAnswer()
        case "pick": if let p { pick(p.id) }
        case "save": saveDraft()
        case "edit": if let d { editing = d.id; prompts[.queue] = d.text }
        case "up": if let d { shift(d.id, by: -1) }
        case "drop": if let d { discard(d.id) }
        case "send": sendFirst()
        case "quiet": quiet()
        case "wake": wake(all: true)
        case "inspect": inspect()
        case "start": record(true)
        case "stop": record(false)
        case "replay": replay()
        case "clear": clearRecording()
        case "close": panel?.close()
        case "state": break
        default: reply(["error": "unknown test"]); return
        }
        var info: [String: Any] = ["notice": notice, "busy": busy, "tool": tool.rawValue, "selection": selected,
                                   "drafts": queue.map(\.text), "sleeping": sleeping.count, "evidence": evidence,
                                   "recording": recording, "clicks": clicks, "report": report, "note": bugNote,
                                   "origin": origin, "menu": menu != nil]
        if let r = current {
            info["ids"] = r.answers.map(\.id)
            info["step"] = r.step
            info["winner"] = r.winner ?? 0
            info["complete"] = r.complete
            info["folders"] = r.answers.map(\.folder)
        }
        reply(["ok": info])
    }
}
