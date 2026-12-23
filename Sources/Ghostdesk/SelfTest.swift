import AppKit

/// Pretend mouse and keyboard for check.sh. Only works in a test copy (GHOSTDESK_HOME set).
/// Events go straight to this app's own windows: the real mouse, keyboard and clipboard are never touched.
enum SelfTest {
    private static var held: NSView?       // the view that got the mouse button
    private static var opened: [String] = []

    static func handle(_ r: [String: Any], _ reply: @escaping ([String: Any]) -> Void) -> Bool {
        guard Desk.hidden, let op = r["op"] as? String, op.hasPrefix("test-") else { return false }
        TermView.opener = { opened.append($0.absoluteString) }
        TermView.revealer = { opened.append("show " + $0.path) }
        let text = r["text"] as? String ?? ""
        let pane = (r["to"] as? Int).flatMap(Desk.shared.find)
        let win = pane?.win
        func ok(_ v: Any = "ok") { reply(["ok": v]) }
        func num(_ k: String, _ d: Double = 0) -> CGFloat { CGFloat(r[k] as? Double ?? d) }
        let mods = NSEvent.ModifierFlags(rawValue: UInt(r["mods"] as? Int ?? 0))

        switch op {
        case "test-tools": DeskTools.shared.test(r, pane, reply)
        case "test-state": ok(state())
        case "test-terminal-geometry":
            guard let term = pane?.term, let cell = term.cell, let w = term.window else {
                reply(["error": "no terminal grid"])
                return true
            }
            let rect = w.convertToScreen(term.convert(term.bounds, to: nil))
            ok([rect.minX, rect.maxY, cell.width, cell.height])
        case "test-ink":
            guard let web = pane?.web, let ink = web.browserInk else { return false }
            func fail(_ why: String) { reply(["error": why]) }
            if text == "capture" {
                ink.command("selection") { value, error in
                    guard let mark = value as? NSDictionary, let id = mark["id"] as? Int
                    else { fail(error ?? "No selection"); return }
                    InkCapture.save(in: web.view, world: ink.world, markID: id) { result in
                        switch result {
                        case .success(let path):
                            let url = URL(string: "https://user:pass@example.org/news?key=PRIVATE#PRIVATE")!
                            ok(BrowserInk.message(mark: mark, url: url, path: path))
                        case .failure(let e): fail(e.localizedDescription)
                        }
                    }
                }
            } else {
                web.view.callAsyncJavaScript(text, arguments: [:], in: nil, in: ink.world) { result in
                    switch result {
                    case .success(let value): ok(value ?? NSNull())
                    case .failure(let e): fail(e.localizedDescription)
                    }
                }
            }
        case "test-history": History.test(r, reply)
        case "test-peek": Peek.shared.open(); ok(Peek.shared.tiles)
        case "test-screen": // what a kept chat passes on, and what it would show a new window
            var s = Screen()
            let now = s.take(ArraySlice(text.utf8))
            ok([String(decoding: now, as: UTF8.self), String(decoding: s.replay(), as: UTF8.self)])
        case "test-raw-screen": // the same for any bytes at all, in pieces as they would arrive
            var s = Screen(), now: [UInt8] = []
            for piece in r["pieces"] as? [String] ?? [] { now += s.take(ArraySlice(Data(base64Encoded: piece) ?? Data())) }
            ok([Data(now).base64EncodedString(), Data(s.replay()).base64EncodedString()])
        case "test-grid":
            let g = Peek.grid(Int(num("n")), in: NSSize(width: num("w"), height: num("h")), tile: NSSize(width: 342, height: 104))
            ok([g.across, g.down])
        case "test-team":
            if let s = Team.testing(r, text) { ok(s) }
            else { Team.start(r["ais"] as? [String] ?? [], text, in: r["cwd"] as? String ?? NSHomeDirectory()); ok() }
        case "test-gdesk": // run a gdesk add-on the way the menu does, and give back what it printed
            AppDelegate.gdesk(text.components(separatedBy: " "), title: nil, forFront: false) { ok($0) }
            return true
        case "test-gdesk-fails": // the same for one that ends in an error message. A test copy writes that in its log
            AppDelegate.gdesk(text.components(separatedBy: " "), title: "It failed", forFront: false) { _ in }
            ok()
        case "test-box": // "open" puts up a box like an error message, except that nobody can see it. "close" answers it
            if text == "close" { NSApp.stopModal() }
            if text == "open" {
                AppDelegate.box {
                    let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true)
                    p.isReleasedWhenClosed = false
                    p.alphaValue = 0; p.ignoresMouseEvents = true
                    NSApp.runModal(for: p)
                    p.close()
                }
            }
            ok(NSApp.modalWindow != nil)
        case "test-keys": Keys.test(r, reply)
        case "test-limits": // the Chat menu after the Limits add-on has answered with `text`
            guard let m = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { $0.title == "Chat" }) else { return false }
            Limits.shared.read(text, m)
            ok(m.items.filter { $0.badge != nil }.map { [$0.title, $0.badge?.stringValue ?? "", $0.toolTip ?? ""] })
        case "test-jump": Peek.shared.jump(Int(text) ?? 0); ok()
        case "test-hand": // send what would be selected from one chat to another
            Handoff.send(text, to: r["into"] as? Int ?? 0) { ok($0 ?? "sent") }

        // Where the mouse is (screen points) and what the button does: down, drag, up, move
        case "test-mouse":
            let at = NSPoint(x: num("x"), y: num("y"))
            guard let w = win?.window ?? held?.window else { reply(["error": "no window"]); return true }
            let kind: NSEvent.EventType = ["down": .leftMouseDown, "drag": .leftMouseDragged, "up": .leftMouseUp][text] ?? .mouseMoved
            Mouse.pretend = (at, text == "down" || text == "drag")
            let p = w.convertPoint(fromScreen: at)
            guard let e = NSEvent.mouseEvent(with: kind, location: p, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: Int(num("clicks", 1)), pressure: 1)
            else { reply(["error": "no event"]); return true }
            let hit = w.contentView?.superview?.hitTest(p)
            switch text {
            case "down":
                if let b = hit as? NSButton { b.performClick(nil); ok("button"); return true }
                if let win, !win.isKey, Desk.shared.windows.contains(where: \.isKey) {
                    for o in Desk.shared.windows where o.isKey && o !== win { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: o.window) }
                    win.window.orderBack(nil)
                    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: win.window)
                    if hit?.acceptsFirstMouse(for: e) != true { ok(hit.map { String(describing: type(of: $0)) } ?? "nothing"); return true }
                }
                held = hit; hit?.mouseDown(with: e)
            case "drag": held?.mouseDragged(with: e)
            case "up": let v = held; held = nil; v?.mouseUp(with: e)
            default: hit?.mouseMoved(with: e)
            }
            ok(hit.map { String(describing: type(of: $0)) } ?? "nothing")

        // Title bar drag: the button is held while the window moves, just as macOS reports it
        case "test-window":
            Mouse.pretend = (NSPoint(x: num("x") + 100, y: num("y") - 10), text == "drag")
            win?.window.setFrameTopLeftPoint(NSPoint(x: num("x"), y: num("y")))
            ok()
        case "test-size": win?.window.setContentSize(NSSize(width: num("w"), height: num("h"))); ok()

        // A key press, offered in the same order AppKit does: window, menu bar, then the typing view
        case "test-key":
            guard let w = win?.window else { reply(["error": "no window"]); return true }
            let plain = r["plain"] as? String ?? text
            guard let e = NSEvent.keyEvent(with: r["up"] == nil ? .keyDown : .keyUp, location: .zero, modifierFlags: mods,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                           characters: text, charactersIgnoringModifiers: plain, isARepeat: r["repeat"] != nil, keyCode: UInt16(num("code")))
            else { reply(["error": "no event"]); return true }
            if e.type == .keyUp { w.firstResponder?.keyUp(with: e); ok("released"); return true }
            if !mods.isDisjoint(with: [.command, .control]) {
                if w.performKeyEquivalent(with: e) { ok("window"); return true }
                if NSApp.mainMenu?.performKeyEquivalent(with: e) == true { ok("menu"); return true }
            }
            w.firstResponder?.keyDown(with: e)
            ok("typed")
        case "test-dead": // built the way the system builds them, so accents combine
            guard let t = pane?.term else { return false }
            t.inputContext?.activate()
            for (code, flags) in [(14, CGEventFlags(rawValue: 0x80140)), (14, [])] {
                let c = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: true)
                c?.flags = flags
                if let e = c.flatMap(NSEvent.init(cgEvent:)) { t.keyDown(with: e) }
            }
            ok(t.hasMarkedText())
        case "test-ime": // text "" with a mark = still composing
            guard let t = pane?.term else { return false }
            if let m = r["mark"] as? String { t.setMarkedText(m, selectedRange: NSRange(), replacementRange: NSRange()) }
            else { t.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            ok(t.hasMarkedText())
        case "test-scroll":
            let c = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(num("y")), wheel2: 0, wheel3: 0)
            if let e = c.flatMap(NSEvent.init(cgEvent:)) { pane?.content.scrollWheel(with: e) }
            ok()

        // Clicking from one window to another, as the windows hear about it
        case "test-front":
            win?.window.orderBack(nil)
            front(win)
            ok()
        case "test-ping": if let pane { Desk.shared.ping(pane); pane.status = pane.pinged ? "needs you" : ""; win?.refreshLabels() }; ok()
        case "test-label": if let pane { pane.status = text; pane.title = r["name"] as? String ?? pane.title; pane.task = r["task"] as? String ?? pane.task; win?.refreshLabels() }; ok()

        case "test-alerts": // the notifications a real copy would have up. "click" clicks one
            if text == "click", let pane { Alerts.shared.clicked(pane.id) }
            ok(Alerts.shared.pretend)

        case "test-worked": pane?.began = Date() - Double(num("x")); ok() // as if it had been at it for x seconds
        case "test-draft": pane?.term?.draft.age(num("x")); ok()

        case "test-launchers":
            var launchers = [String: String]()
            for item in NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "Chat" })?.submenu?.items ?? [] {
                if item.action != nil, let command = item.representedObject as? String { launchers[item.title] = command }
            }
            ok(launchers)
        case "test-copy-reply":
            let items = NSApp.mainMenu?.items.flatMap { $0.submenu?.items ?? [] } ?? []
            guard let item = items.first(where: { $0.title == "Copy Last AI Reply" }), let action = item.action else {
                reply(["error": "missing menu item"]); return true
            }
            guard NSApp.sendAction(action, to: item.target, from: item) else {
                reply(["error": "menu action unavailable"]); return true
            }
            ok(Desk.shared.front?.focused?.id ?? 0)

        case "test-clip": // set it with text or files, or just read it
            let c = Engine.clipboard
            if let f = r["files"] as? [String] { c.clearContents(); c.writeObjects(f.map { NSURL(fileURLWithPath: $0) }) }
            else if r["text"] != nil { c.clearContents(); c.setString(text, forType: .string) }
            ok(c.string(forType: .string) ?? "")
        case "test-sheet": // is a question showing? "allow" or "cancel" answers it
            guard let s = win?.window.attachedSheet else { ok(false); return true }
            if !text.isEmpty { win?.window.endSheet(s, returnCode: text == "allow" ? .alertFirstButtonReturn : .alertSecondButtonReturn) }
            ok(true)
        case "test-drop": ok(pane?.term?.drop(Engine.clipboard) ?? false)
        case "test-clip-request": pane?.term?.askToWriteClipboard(text); ok()
        case "test-read": // what other Mac tools find in this chat's window, walking it the way they do
            var chats: [[String: Any]] = [], parts = 0
            func walk(_ e: Any, _ depth: Int) {
                guard let e = e as? NSAccessibilityProtocol, depth < 40, parts < 6000 else { return }
                parts += 1
                if e.accessibilityRole() == .textArea {
                    chats.append(["id": e.accessibilityIdentifier() ?? "", "name": e.accessibilityLabel() ?? "", "text": e.accessibilityValue() as? String ?? "",
                                  "set": e.isAccessibilitySelectorAllowed(#selector(NSView.setAccessibilityValue(_:)))])
                }
                for c in e.accessibilityChildren() ?? [] { walk(c, depth + 1) }
            }
            if let w = win?.window { walk(w, 0) }
            ok(["chats": chats, "parts": parts])
        case "test-hover": ok(pane?.term?.linkPreview ?? "")
        case "test-open": opened = []; pane?.term?.open(text); ok(opened)
        case "test-opened": ok(opened)

        case "test-find": // open, type, pick
            let f = Finder.shared
            if text == "open" { f.open(); ok(); return true }
            if let q = r["query"] as? String { f.field.stringValue = q; f.filter() }
            if text == "pin", let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: f.panel.windowNumber, context: nil,
                characters: "d", charactersIgnoringModifiers: "d", isARepeat: false, keyCode: 2) {
                ok(f.panel.performKeyEquivalent(with: e)); return true
            }
            if text == "all" { f.reopenAll(); ok(); return true }
            if text == "pick" { _ = f.control(f.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))) }
            if text == "shot", let v = f.panel.contentView, let b = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: b)
                ok(b.representation(using: .png, properties: [:]).map(WebPane.save) ?? ""); return true
            }
            ok(["open": f.panel.isVisible, "names": f.names, "ids": f.shownIDs, "selected": f.selected?.id ?? ""])
        case "test-newer":
            if let m = NSApp.mainMenu?.items.first?.submenu { Newer.shared.menuWillOpen(m) }
            let titles = NSApp.mainMenu?.items.first?.submenu?.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title) ?? []
            let (head, info, buttons) = Newer.words()
            if text == "cancel" { ok(["menu": titles, "ask": [head, info], "buttons": buttons]); return true }
            if text == "choose" {
                ok(["menu": titles, "ask": [head, info], "buttons": buttons])
                DispatchQueue.main.async { Newer.shared.choose() }
                return true
            }
            ok(["menu": titles, "ask": [head, info], "buttons": buttons, "newer": Newer.ready])
        default: return false
        }
        return true
    }

    /// Tells the windows that `win` has the keyboard now. A test copy never really gets it.
    static func front(_ win: ChatWindow?) {
        for w in Desk.shared.windows where w.isKey && w !== win { NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: w.window) }
        if let win { NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: win.window) }
    }
    private static func box(_ r: NSRect) -> [Double] { [r.minX, r.minY, r.width, r.height].map { Double($0) } }
    private static func state() -> [String: Any] {
        ["following": Desk.shared.watch != nil, "active": NSApp.isActive,
         "screen": box(NSScreen.main?.visibleFrame ?? .zero), "windows": Desk.shared.windows.map { w -> [String: Any] in
            ["title": w.window.title, "subtitle": w.window.subtitle, "number": w.window.windowNumber, "frame": box(w.window.frame), "glow": w.glows, "key": w.isKey,
             "focused": w.focused?.id ?? 0, "zoomed": w.zoomed?.id ?? 0, "tabs": w.window.tabGroup?.windows.count ?? 1,
             "panes": w.panes.map { p -> [String: Any] in
                 ["id": p.id, "kind": p.kind.rawValue, "status": p.status, "pinged": p.pinged, "unseen": p.unseen, "opener": p.opener ?? "", "cwd": p.cwd, "shown": !p.box.isHidden,
                  "typing": (w.window.firstResponder as? NSView)?.isDescendant(of: p.box) == true,
                  "box": box(w.window.convertToScreen(p.box.convert(p.box.bounds, to: nil))),
                  "next": Queue.shared.shown(p.id), "nextWhy": Queue.shared.why(p.id), "nextH": Double(Queue.shared.height(p)),
                  "nextDrop": box(p.win?.window.convertToScreen(Queue.shared.dropFrame(p)) ?? .zero),
                  "nextSend": box(p.win?.window.convertToScreen(Queue.shared.sendFrame(p)) ?? .zero)]
             }]
        }]
    }
}
