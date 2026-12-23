import AppKit
import Carbon

/// ⌃⌥G from any app: show every Ghostdesk window, or hide them all.
enum ShowKey {
    private static var key: EventHotKeyRef?
    private(set) static var taken = false // by another app
    static let row = Keys.Row(keys: "⌃⌥G", said: "Control Option G", title: "Show or Hide All Chats (from any app)")
    static func start() {
        guard !Desk.hidden else { return } // a test copy must not take a key from them
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in DispatchQueue.main.async { ShowKey.toggle() }; return noErr }, 1, &kind, nil, nil)
        let id = EventHotKeyID(signature: 0x67646b31, id: 1)
        if RegisterEventHotKey(UInt32(kVK_ANSI_G), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &key) != noErr {
            taken = true
            NSLog("Ghostdesk: another app already uses control-option-G")
        }
    }
    static func toggle() {
        if NSApp.isActive && !NSApp.isHidden { NSApp.hide(nil); return }
        NSApp.unhide(nil)
        if Desk.shared.windows.isEmpty { Desk.shared.newChat() }
        for w in Desk.shared.windows where w.window.isMiniaturized { w.window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// The two chats the user picked last, so one key can go back and forth.
enum Recent {
    private static weak var now: Pane?
    private static weak var before: Pane?
    static func picked(_ p: Pane) {
        guard p.kind == .chat, p !== now else { return }
        before = now
        now = p
    }
    static func back() {
        // From the canvas or a web page, "back" is the chat the user just left.
        let here = Desk.shared.front?.focused
        let chat = here == nil || here === now ? before : now
        if let chat, chat.win != nil { chat.focus() }
    }
}

/// Two open chats that lately changed the same file.
enum SameFile {
    static func mark() {
        var owners: [String: [Int]] = [:]
        for p in Desk.shared.chats where !p.agent.isEmpty && Scan.shared.active(p) {
            let paths = Set(p.files.map { f -> String in
                let url = f.hasPrefix("/") ? URL(fileURLWithPath: f) : URL(fileURLWithPath: p.cwd).appendingPathComponent(f)
                return url.standardizedFileURL.resolvingSymlinksInPath().path
            })
            for path in paths { owners[path, default: []].append(p.id) }
        }
        for p in Desk.shared.chats {
            let mine = owners.filter { $0.value.count > 1 && $0.value.contains(p.id) }.keys.map { ($0 as NSString).lastPathComponent }.sorted()
            let text = mine.isEmpty ? "" : mine[0] + (mine.count > 1 ? " +\(mine.count - 1)" : "")
            if text != p.shared { p.shared = text; p.win?.refreshLabels() }
        }
    }
}

/// Puts a name of their own on a chat, such as "Maps".
enum Nickname {
    static func set(_ p: Pane, _ text: String) {
        let name = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        p.nick = name.count > 30 ? name.prefix(29) + "…" : name
        if p.kind == .chat { Keep.setName(p.id, p.nick) } // a browser gives its number up when the app quits
        p.win?.refreshLabels()
    }
    static func ask() {
        guard !Desk.hidden else { return }
        AppDelegate.box { askNow() }
    }
    private static func askNow() {
        guard let p = Desk.shared.front?.focused, p.kind == .chat else { return }
        let a = NSAlert()
        a.messageText = "Name this chat"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = p.nick
        field.placeholderString = "Maps (leave empty to remove)"
        a.accessoryView = field
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        if a.runModal() == .alertFirstButtonReturn { set(p, field.stringValue) }
    }
}

/// Sends the selected text to another chat, after showing who gets what.
enum Handoff {
    static func targets(from p: Pane) -> [Pane] { Desk.shared.chats.filter { $0 !== p && !$0.agent.isEmpty } }
    static func ask() {
        guard !Desk.hidden else { return }
        AppDelegate.box { askNow() }
    }
    private static func askNow() {
        guard let p = Desk.shared.front?.focused, let text = (p.term?.selection).map(Server.clean), !text.isEmpty else {
            AppDelegate.sorry("Select some text in a chat first.", title: "Nothing is selected"); return
        }
        let others = targets(from: p)
        guard !others.isEmpty else { AppDelegate.sorry("There is no other AI chat open.", title: "Nowhere to send it"); return }
        let a = NSAlert()
        a.messageText = "Send this to which chat?"
        a.informativeText = "\(text.count) letters, sent with Return:"
        let list = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        for q in others { list.menu?.addItem(withTitle: "#\(q.id)  \(q.name)", action: nil, keyEquivalent: "").tag = q.id }
        let shown = NSTextView.scrollableTextView()
        shown.frame = NSRect(x: 0, y: 34, width: 420, height: 180)
        if let v = shown.documentView as? NSTextView {
            v.string = text
            v.isEditable = false
            v.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        }
        let both = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 214))
        both.addSubview(shown); both.addSubview(list)
        a.accessoryView = both
        a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Send")
        guard a.runModal() == .alertSecondButtonReturn else { return }
        send(text, to: list.selectedTag())
    }
    static func send(_ text: String, to id: Int, _ done: ((String?) -> Void)? = nil) {
        Server.shared.deliver(text, to: String(id)) { why in
            if let done { done(why) } else if let why { AppDelegate.sorry(why, title: "That was not sent") }
        }
    }
}

/// ⌃⌘O: every chat as a tile with its last few lines. Click one to jump. Holding the keys and letting go closes it again.
final class Peek: NSObject, NSWindowDelegate {
    static let shared = Peek()
    private var panel: NSPanel?
    private var watch: Any?
    private var opened = Date()

    static func lastLines(_ p: Pane) -> String {
        let lines = (p.term?.text(scrollback: false) ?? "").split(separator: "\n")
        // Borders and empty input boxes say nothing.
        return lines.filter { $0.contains { $0.isLetter || $0.isNumber } }.suffix(3).map { Scan.short(String($0), 44) }.joined(separator: "\n")
    }

    /// Three tiles across, and more only when they would run off the bottom of the screen.
    static func grid(_ n: Int, in screen: NSSize, tile: NSSize) -> (across: Int, down: Int) {
        var across = min(3, n)
        func down() -> Int { (n + across - 1) / across }
        while across < n, CGFloat(down()) * tile.height > screen.height - 40, CGFloat(across + 1) * tile.width < screen.width { across += 1 }
        return (across, down())
    }

    func open() {
        if panel != nil { shut(); return }
        func asks(_ p: Pane) -> Bool { p.status == "needs you" }
        let chats = Desk.shared.chats.filter(asks) + Desk.shared.chats.filter { !asks($0) }
        guard !chats.isEmpty else { return }
        let w: CGFloat = 330, h: CGFloat = 92, gap: CGFloat = 12
        let (across, down) = Self.grid(chats.count, in: (Desk.shared.front?.window.screen ?? NSScreen.main)?.visibleFrame.size ?? .zero, tile: NSSize(width: w + gap, height: h + gap))
        let size = NSSize(width: CGFloat(across) * (w + gap) + gap, height: CGFloat(down) * (h + gap) + gap)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.isReleasedWhenClosed = false
        p.level = .floating
        p.delegate = self
        if Desk.hidden { p.alphaValue = 0; p.ignoresMouseEvents = true }
        for (i, chat) in chats.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(pick(_:)))
            b.tag = chat.id
            b.isBordered = false
            b.wantsLayer = true
            b.layer?.backgroundColor = chat.color.bright(0.25).cgColor
            b.layer?.cornerRadius = 10
            if asks(chat) { b.layer?.borderWidth = 2; b.layer?.borderColor = NSColor.systemOrange.cgColor }
            let t = NSMutableAttributedString(string: chat.label + "\n", attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white])
            t.append(NSAttributedString(string: Self.lastLines(chat), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor(white: 1, alpha: 0.75)]))
            b.attributedTitle = t
            b.cell?.wraps = true
            b.frame = NSRect(x: gap + CGFloat(i % across) * (w + gap), y: size.height - CGFloat(i / across + 1) * (h + gap), width: w, height: h)
            p.contentView!.addSubview(b)
        }
        panel = p
        opened = Date()
        p.center()
        p.makeKeyAndOrderFront(nil)
        watch = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown, e.keyCode == 53 { shut(); return nil }
            if e.type == .flagsChanged, Date().timeIntervalSince(opened) > 0.6, !e.modifierFlags.contains(.command) { shut() }
            return e
        }
    }
    var tiles: [String] { panel?.contentView?.subviews.compactMap { ($0 as? NSButton)?.attributedTitle.string } ?? [] }
    @objc private func pick(_ b: NSButton) { jump(b.tag) }
    func jump(_ id: Int) { shut(); Desk.shared.find(id)?.focus() }
    func shut() {
        if let watch { NSEvent.removeMonitor(watch) }
        watch = nil
        let p = panel
        panel = nil
        p?.close()
    }
    func windowDidResignKey(_ n: Notification) { shut() }
}
