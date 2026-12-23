import AppKit

/// What is held down right now, whichever app it is meant for. A test puts in its own.
struct Hands {
    var flags: NSEvent.ModifierFlags, button: Bool, keys: UInt32, front: Bool
    static var pretend: Hands?
    static var now: Hands {
        pretend ?? Hands(flags: NSEvent.modifierFlags, button: NSEvent.pressedMouseButtons != 0,
                         keys: CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown), // how many so far
                         front: NSApp.isActive && NSApp.modalWindow == nil)
    }
}

/// Hold ⌃⌘ to see the shortcuts. Help and `gdesk keys` use the same list, read from the menus at that moment.
enum Keys {
    struct Row { let keys, said, title: String }
    typealias Group = (name: String, rows: [Row])
    private static var panel: NSPanel?
    private static var ticket = 0
    private static var stay = false // opened from Help, so nothing has to be held
    private static var monitor: Any?
    private static let menu = Menu()

    private final class Menu: NSObject {
        @objc func open() { if (!Desk.hidden || Hands.pretend != nil), Hands.now.front { show(stay: true) } }
    }
    private final class Sheet: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    static func start() {
        helpMenu()
        for n in [NSApplication.didResignActiveNotification, NSMenu.didBeginTrackingNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in hide() }
        }
        guard !Desk.hidden else { return } // a test copy must not watch their keys
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { see($0) ? $0 : nil }
    }

    static func list() -> String {
        groups().map { g in ([g.name] + g.rows.map { "\($0.keys)  \($0.title)" }).joined(separator: "\n") }.joined(separator: "\n\n")
    }

    static func handle(_ reply: Server.Reply) { reply(["ok": list()]) }

    private static func helpMenu() {
        guard let bar = NSApp.mainMenu else { return }
        let help = NSMenu(title: "Help"), top = NSMenuItem()
        let i = NSMenuItem(title: "Keyboard Shortcuts", action: #selector(Menu.open), keyEquivalent: "")
        i.target = menu
        help.addItem(i)
        top.submenu = help
        bar.addItem(top)
        NSApp.helpMenu = help
    }

    /// Every key and click in this app comes past here first. False keeps it from what is under the list.
    private static func see(_ e: NSEvent) -> Bool {
        if e.type == .flagsChanged {
            if stay { return true }
            if !held(e.modifierFlags) { hide() } else if panel == nil { arm() }
            return true
        }
        // Escape would stop the AI in the chat, and ⌘W would close the chat.
        let forList = stay && e.type == .keyDown && (e.keyCode == 53
            || e.modifierFlags.intersection(four) == .command && e.charactersIgnoringModifiers == "w")
        hide()
        return !forList
    }

    private static let four: NSEvent.ModifierFlags = [.shift, .control, .option, .command]
    private static func held(_ f: NSEvent.ModifierFlags) -> Bool { f.intersection(four) == [.control, .command] }
    /// Still only ⌃⌘: no drag, no other app in front, and no key since then, not even one another app took.
    private static func waiting(_ keys: UInt32) -> Bool {
        let h = Hands.now
        return held(h.flags) && !h.button && h.keys == keys && h.front
    }

    private static func arm() {
        ticket += 1
        let mine = ticket, keys = Hands.now.keys
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard ticket == mine, waiting(keys) else { return }
            show(stay: false)
            // Letting go while Spotlight or the lock screen has the keyboard is never heard here, so look. Only while it shows.
            let shown = ticket
            let look = Timer(timeInterval: 0.1, repeats: true) { t in
                if ticket != shown { t.invalidate() } else if !waiting(keys) { hide() }
            }
            RunLoop.main.add(look, forMode: .common)
        }
    }

    private static func hide() {
        stay = false
        ticket += 1
        panel?.orderOut(nil)
        panel = nil
    }

    /// The biggest text that fits, in as few columns as that takes. Groups stay whole and in order.
    struct Layout {
        var size: CGFloat = 15, columns: [[Group]] = [], keysWide: CGFloat = 0, wide: CGFloat = 0, box = NSSize.zero
        var row: CGFloat { (size * 1.5).rounded() }
        var head: CGFloat { (size * 1.6).rounded() }
        var gap: CGFloat { (size * 0.7).rounded() }
        static let pad: CGFloat = 24
        func tall(_ c: [Group]) -> CGFloat { c.reduce(-gap) { $0 + gap + head + CGFloat($1.rows.count) * row } }

        init(_ all: [Group], in screen: NSSize) {
            for s in stride(from: CGFloat(20), through: 15, by: -1) {
                size = s
                let font = NSFont.systemFont(ofSize: s), rows = all.flatMap(\.rows)
                func widest(_ t: [String]) -> CGFloat { (t.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0).rounded(.up) }
                keysWide = widest(rows.map(\.keys)) + s
                wide = keysWide + widest(rows.map(\.title)) + s * 2
                for n in 2...4 {
                    var most = all.map { tall([$0]) }.max() ?? 0
                    repeat {
                        columns = []
                        for g in all {
                            if let last = columns.last, tall(last + [g]) <= most { columns[columns.count - 1].append(g) } else { columns.append([g]) }
                        }
                        most += row / 2
                    } while columns.count > n
                    box = NSSize(width: CGFloat(columns.count) * wide + Self.pad * 2 - s, height: (columns.map(tall).max() ?? 0) + Self.pad * 2)
                    if box.width <= screen.width - 24, box.height <= screen.height - 24 { return }
                }
            }
        }
    }

    private static func show(stay hold: Bool) {
        hide()
        stay = hold
        let over = (Desk.shared.front ?? Desk.shared.windows.last)?.window
        let screen = (over?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1470, height: 890)
        let l = Layout(groups(), in: screen.size)
        let p = Sheet(contentRect: NSRect(origin: .zero, size: l.box), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.title = "Keyboard Shortcuts"
        p.level = .floating
        p.hidesOnDeactivate = true
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.isReleasedWhenClosed = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.backgroundColor = .clear // the rounded view below is what shows
        p.isOpaque = false
        p.hasShadow = true
        if Desk.hidden { p.alphaValue = 0; p.ignoresMouseEvents = true }
        let v = p.contentView!
        v.wantsLayer = true
        v.layer?.cornerRadius = 14
        v.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.98).cgColor
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor(white: 1, alpha: 0.25).cgColor
        let tab = NSMutableParagraphStyle()
        tab.tabStops = [NSTextTab(textAlignment: .left, location: l.keysWide)]
        for (i, column) in l.columns.enumerated() {
            var y = l.box.height - Layout.pad
            func label(_ s: String, _ font: NSFont, _ white: CGFloat, high: CGFloat, said: String) {
                y -= high
                let t = NSTextField(labelWithAttributedString: NSAttributedString(string: s, attributes: [
                    .font: font, .foregroundColor: NSColor(white: white, alpha: 1), .paragraphStyle: tab]))
                t.frame = NSRect(x: Layout.pad + CGFloat(i) * l.wide, y: y, width: l.wide - l.size, height: high)
                t.cell?.setAccessibilityValue(said) // VoiceOver has no good word for ⌃ or ⌘
                v.addSubview(t)
            }
            for g in column {
                label(g.name, .systemFont(ofSize: max(15, l.size - 3), weight: .semibold), 0.72, high: l.head, said: g.name)
                for r in g.rows { label(r.keys + "\t" + r.title, .systemFont(ofSize: l.size), 1, high: l.row, said: r.said + ", " + r.title) }
                y -= l.gap
            }
        }
        let at = over?.frame ?? screen
        p.setFrameOrigin(NSPoint(x: min(max(at.midX - l.box.width / 2, screen.minX + 8), screen.maxX - l.box.width - 8),
                                 y: min(max(at.midY - l.box.height / 2, screen.minY + 8), screen.maxY - l.box.height - 8)))
        panel = p
        p.orderFrontRegardless()
    }

    private static func groups() -> [Group] {
        var out: [Group] = []
        for m in (NSApp.mainMenu?.items ?? []).compactMap(\.submenu) {
            var rows: [Row] = []
            collect(m, into: &rows)
            if m === NSApp.windowsMenu, !ShowKey.taken { rows.append(ShowKey.row) }
            if !rows.isEmpty { out.append((m.title, rows)) }
        }
        return Array(out.dropFirst() + out.prefix(1)) // Settings and Quit last
    }

    private static func collect(_ menu: NSMenu, into rows: inout [Row]) {
        for item in menu.items where !item.isHidden && !skip(item.title) {
            if let sub = item.submenu { collect(sub, into: &rows); continue }
            // Keys with 🌐 are the Mac's own, such as Fill and Center. macOS adds them to the Window menu.
            if item.keyEquivalent.isEmpty || item.keyEquivalentModifierMask.contains(.function) { continue }
            // Undo, Redo and Cut are for the canvas, web pages and text boxes. A terminal has no such thing.
            let elsewhere = menu.title == "Edit" && item.target == nil && item.action.map(TermView.instancesRespond(to:)) == false
            let k = keys(item)
            rows.append(Row(keys: k.shown, said: k.said, title: item.title + (elsewhere ? " (not in a chat)" : "")))
        }
    }

    private static func skip(_ t: String) -> Bool {
        t == "Services" || t == "Show All" || t.hasPrefix("Hide") || t.hasPrefix("About") || t.contains("Dictation") || t.contains("Emoji")
    }

    private static func keys(_ item: NSMenuItem) -> (shown: String, said: String) {
        var mask = item.keyEquivalentModifierMask
        let key = item.keyEquivalent
        if key != key.lowercased() { mask.insert(.shift) } // a capital letter means Shift
        let named = ["\r": "↩", "\u{3}": "↩", "\t": "⇥", "\u{19}": "⇤", " ": "Space", "\u{1b}": "⎋",
                     "\u{8}": "⌫", "\u{7f}": "⌫", "\u{f700}": "↑", "\u{f701}": "↓", "\u{f702}": "←", "\u{f703}": "→"]
        let last = named[key] ?? key.uppercased()
        let mods = [(NSEvent.ModifierFlags.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command")].filter { mask.contains($0.0) }
        return (mods.map(\.1).joined() + last, (mods.map(\.2) + [last]).joined(separator: " "))
    }

    /// What the user would do, in a test copy: `mods`, `button`, `keys` and `away` are how things stand, `text` is what this app hears of it.
    static func test(_ r: [String: Any], _ reply: Server.Reply) {
        let what = r["text"] as? String ?? ""
        let mods = NSEvent.ModifierFlags(rawValue: UInt(r["mods"] as? Int ?? 0))
        Hands.pretend = Hands(flags: mods, button: r["button"] != nil, keys: UInt32(r["keys"] as? Int ?? 0), front: r["away"] == nil)
        var passed = true
        func key(_ t: NSEvent.EventType) -> NSEvent? {
            let c = r["key"] as? String ?? ""
            return NSEvent.keyEvent(with: t, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                                    characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: UInt16(r["code"] as? Int ?? 0))
        }
        switch what {
        case "flags": if let e = key(.flagsChanged) { passed = see(e) }
        case "key": if let e = key(.keyDown) { passed = see(e) }
        case "click":
            if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: 0, context: nil,
                                          eventNumber: 0, clickCount: 1, pressure: 1) { passed = see(e) }
        case "menu": NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSApp.mainMenu)
        case "help":
            guard let i = NSApp.helpMenu?.items.first(where: { $0.title == "Keyboard Shortcuts" }), let a = i.action, NSApp.sendAction(a, to: i.target, from: i)
            else { reply(["error": "Help > Keyboard Shortcuts is missing"]); return }
        case "mac": // an item the way macOS adds its own
            guard let mine = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first(where: { $0.keyEquivalentModifierMask.contains(.function) }),
                  let i = mine.copy() as? NSMenuItem else { reply(["error": "macOS added no keys of its own"]); return }
            i.title = "Fill"; i.isHidden = false
            NSApp.windowsMenu?.addItem(i)
        case "fit":
            let l = Layout(groups(), in: NSSize(width: r["w"] as? Double ?? 0, height: r["h"] as? Double ?? 0))
            reply(["ok": ["size": Double(l.size), "columns": l.columns.count, "w": Double(l.box.width), "h": Double(l.box.height)]])
            return
        case "shot":
            guard let v = panel?.contentView, let b = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width) * 2, pixelsHigh: Int(v.bounds.height) * 2,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let c = NSGraphicsContext(bitmapImageRep: b) else { reply(["error": "nothing to see"]); return }
            c.cgContext.scaleBy(x: 2, y: 2)
            v.layer?.render(in: c.cgContext)
            reply(["ok": b.representation(using: .png, properties: [:]).map(WebPane.save) ?? ""])
            return
        default: break
        }
        let labels = (panel?.contentView?.subviews ?? []).compactMap { $0 as? NSTextField }
        func box(_ f: NSRect?) -> [Double] { [f?.minX, f?.minY, f?.width, f?.height].map { Double($0 ?? 0) } }
        reply(["ok": ["open": panel?.isVisible == true, "key": panel?.isKeyWindow == true, "passed": passed,
                      "text": labels.map { $0.stringValue.replacingOccurrences(of: "\t", with: "  ") }.joined(separator: "\n"),
                      "said": labels.map { $0.cell?.accessibilityValue() ?? "" },
                      "smallest": Double(labels.compactMap { ($0.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize }.min() ?? 0),
                      "cut": labels.filter { $0.attributedStringValue.size().width > $0.frame.width || !$0.superview!.bounds.contains($0.frame) }.map(\.stringValue),
                      "frame": box(panel?.frame), "screen": box((panel?.screen ?? NSScreen.main)?.visibleFrame)] as [String: Any]])
    }
}
