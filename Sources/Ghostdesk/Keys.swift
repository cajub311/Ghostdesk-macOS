import AppKit

/// Hold ⌃⌘ to see the shortcuts. Help and `gdesk keys` use the same list, read from the menus at that moment.
enum Keys {
    private static var panel: NSPanel?
    private static var ticket = 0
    private static var stay = false
    private static var monitors: [Any] = []
    private static let menu = Menu()
    static var columns = 1
    static var text: String { labels() }

    private final class Menu: NSObject {
        @objc func open() { Keys.help() }
    }
    private final class Sheet: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    static func start() {
        helpMenu()
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in hide() }
        guard !Desk.hidden else { return } // a test copy must not watch their keys
        let watch: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addLocalMonitorForEvents(matching: watch, handler: { e in see(e); return e }) { monitors.append(m) }
    }

    static func list() -> String {
        groups().map { g in ([g.0] + g.1.map { "\($0.0)  \($0.1)" }).joined(separator: "\n") }.joined(separator: "\n\n")
    }

    static func handle(_ reply: Server.Reply) { reply(["ok": list()]) }

    static func test(_ r: [String: Any], _ reply: Server.Reply) {
        let what = r["text"] as? String ?? ""
        if what == "hide" { stay = false; hide() }
        else if what == "help" {
            let found = NSApp.mainMenu?.items.contains { $0.submenu?.items.contains { $0.title == "Keyboard Shortcuts" } == true } == true
            if !found { reply(["error": "Help > Keyboard Shortcuts is missing"]); return }
            help(test: true)
        } else { show(stay: true, test: true) }
        let f = panel?.frame ?? .zero
        let s = (Desk.shared.front?.window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        reply(["ok": ["text": labels(), "open": panel?.isVisible == true, "key": panel?.isKeyWindow == true,
                      "columns": columns, "frame": [f.minX, f.minY, f.width, f.height].map { Double($0) },
                      "screen": [s.minX, s.minY, s.width, s.height].map { Double($0) }] as [String: Any]])
    }

    static func help(test: Bool = false) {
        if Desk.hidden && !test { return }
        show(stay: true, test: test)
    }

    private static func helpMenu() {
        guard let bar = NSApp.mainMenu else { return }
        let help = bar.items.first(where: { $0.submenu?.title == "Help" || $0.title == "Help" })?.submenu ?? {
            let m = NSMenu(title: "Help")
            let top = NSMenuItem(); top.submenu = m; bar.addItem(top); NSApp.helpMenu = m
            return m
        }()
        if help.items.contains(where: { $0.title == "Keyboard Shortcuts" }) { return }
        let i = NSMenuItem(title: "Keyboard Shortcuts", action: #selector(Menu.open), keyEquivalent: "")
        i.target = menu
        help.addItem(i)
    }

    private static func see(_ e: NSEvent) {
        if stay, panel != nil {
            if e.type == .keyDown, e.keyCode == 53 { hide() }
            if e.type == .leftMouseDown || e.type == .rightMouseDown { hide() }
            return
        }
        if e.type == .keyDown {
            ticket += 1
            if panel != nil { hide() }
            return
        }
        guard e.type == .flagsChanged else { return }
        if panel != nil {
            if !held(e.modifierFlags) { hide() }
            return
        }
        if held(e.modifierFlags), NSApp.isActive { arm() } else { ticket += 1 }
    }

    private static func held(_ f: NSEvent.ModifierFlags) -> Bool {
        f.intersection([.shift, .control, .option, .command]) == [.control, .command]
    }

    private static func arm() {
        ticket += 1
        let t = ticket
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard ticket == t, held(NSEvent.modifierFlags), NSApp.isActive, !Desk.hidden else { return }
            show(stay: false)
        }
    }

    private static func show(stay hold: Bool, test: Bool = false) {
        if Desk.hidden && !test { return }
        if !test, !NSApp.isActive { return }
        stay = hold
        ticket += 1
        let bits = groups()
        let screen = (Desk.shared.front?.window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1470, height: 890)
        let row: CGFloat = 26, head: CGFloat = 28, pad: CGFloat = 22, colW: CGFloat = 320
        let lines = bits.reduce(0) { $0 + 1 + $1.1.count }
        var cols = 2
        while cols < 4, CGFloat((lines + cols - 1) / cols) * row + pad * 2 + 36 > screen.height - 24 { cols += 1 }
        columns = cols
        let per = max(1, (lines + cols - 1) / cols)
        var buckets: [[(String, [(String, String)])]] = Array(repeating: [], count: cols)
        var n = 0, c = 0
        for g in bits {
            let need = 1 + g.1.count
            if n > 0, n + need > per, c < cols - 1 { c += 1; n = 0 }
            buckets[c].append(g)
            n += need
        }
        let used = buckets.filter { !$0.isEmpty }
        columns = max(1, used.count)
        let colH = used.map { col in col.reduce(CGFloat(0)) { $0 + head + CGFloat($1.1.count) * row } }.max() ?? row
        let size = NSSize(width: min(screen.width - 24, pad * 2 + CGFloat(columns) * colW),
                          height: min(screen.height - 24, pad * 2 + colH + 8))
        let p = panel ?? Sheet(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.styleMask = [.borderless, .nonactivatingPanel]
        p.isFloatingPanel = true
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.backgroundColor = NSColor(white: 0.08, alpha: 0.96)
        p.isOpaque = false
        p.hasShadow = true
        p.contentView?.wantsLayer = true
        p.contentView?.layer?.cornerRadius = 12
        p.contentView?.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.96).cgColor
        p.contentView?.subviews.forEach { $0.removeFromSuperview() }
        p.setContentSize(size)
        for (i, col) in used.enumerated() {
            var y = size.height - pad
            let x = pad + CGFloat(i) * colW
            for g in col {
                y -= head
                label(g.0, on: p, at: NSRect(x: x, y: y, width: colW - 16, height: 22), size: 13, weight: .semibold, dim: true)
                for row_ in g.1 {
                    y -= row
                    label("\(row_.0)  \(row_.1)", on: p, at: NSRect(x: x, y: y, width: colW - 16, height: 22), size: 17, weight: .regular, dim: false)
                }
            }
        }
        var f = NSRect(origin: .zero, size: size)
        if let w = Desk.shared.front?.window ?? Desk.shared.windows.last?.window {
            f.origin = NSPoint(x: w.frame.midX - size.width / 2, y: w.frame.midY - size.height / 2)
        } else {
            f.origin = NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        }
        f.origin.x = min(max(f.minX, screen.minX + 8), screen.maxX - size.width - 8)
        f.origin.y = min(max(f.minY, screen.minY + 8), screen.maxY - size.height - 8)
        p.setFrame(f, display: true)
        panel = p
        p.orderFrontRegardless()
        if Desk.hidden { p.alphaValue = 0; p.ignoresMouseEvents = true }
    }

    private static func hide() {
        stay = false
        ticket += 1
        panel?.orderOut(nil)
        panel = nil
    }

    private static func label(_ s: String, on p: NSPanel, at r: NSRect, size: CGFloat, weight: NSFont.Weight, dim: Bool) {
        let t = NSTextField(labelWithString: s)
        t.font = .systemFont(ofSize: size, weight: weight)
        t.textColor = dim ? NSColor(white: 1, alpha: 0.55) : .white
        t.lineBreakMode = .byTruncatingTail
        t.frame = r
        p.contentView?.addSubview(t)
    }

    private static func labels() -> String {
        guard let v = panel?.contentView else { return "" }
        return v.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func groups() -> [(String, [(String, String)])] {
        var out: [(String, [(String, String)])] = []
        for top in NSApp.mainMenu?.items ?? [] {
            guard let menu = top.submenu else { continue }
            let name = menu.title.isEmpty ? top.title : menu.title
            if skip(name) { continue }
            var rows: [(String, String)] = []
            collect(menu, into: &rows)
            if !rows.isEmpty { out.append((name, rows)) }
        }
        return out
    }

    private static func collect(_ menu: NSMenu, into rows: inout [(String, String)]) {
        for item in menu.items {
            if item.isSeparatorItem || item.isHidden { continue }
            if skip(item.title) { continue }
            if let sub = item.submenu {
                if skip(sub.title) { continue }
                collect(sub, into: &rows)
                continue
            }
            if item.keyEquivalent.isEmpty { continue }
            rows.append((glyphs(item), item.title))
        }
    }

    private static func skip(_ title: String) -> Bool {
        let t = title.replacingOccurrences(of: "…", with: "").trimmingCharacters(in: .whitespaces)
        if t == "Services" || t == "Show All" || t.hasPrefix("Hide") || t.hasPrefix("About") { return true }
        if t.contains("Dictation") || t.contains("Emoji") { return true }
        return false
    }

    private static func glyphs(_ item: NSMenuItem) -> String {
        var mask = item.keyEquivalentModifierMask
        var key = item.keyEquivalent
        if key.count == 1, let c = key.first, c.isLetter, c.isUppercase { mask.insert(.shift); key = key.lowercased() }
        var s = ""
        if mask.contains(.control) { s += "⌃" }
        if mask.contains(.option) { s += "⌥" }
        if mask.contains(.shift) { s += "⇧" }
        if mask.contains(.command) { s += "⌘" }
        return s + name(of: key)
    }

    private static func name(of key: String) -> String {
        let named = ["\r": "↩", "\u{3}": "↩", "\t": "⇥", "\u{19}": "⇤", " ": "Space", "\u{1b}": "⎋",
                     "\u{8}": "⌫", "\u{7f}": "⌫", "\u{f700}": "↑", "\u{f701}": "↓", "\u{f702}": "←", "\u{f703}": "→"]
        if let n = named[key] { return n }
        if key.count == 1, let c = key.first, c.isLetter { return String(c).uppercased() }
        return key
    }
}
