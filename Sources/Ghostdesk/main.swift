import AppKit

// The same program also holds chats and relays them to their windows.
Keep.helper()
OneCopy.check()

// Started from inside an AI chat, the app would pass that chat's identity to every terminal it opens.
for k in ProcessInfo.processInfo.environment.keys
where k.hasPrefix("CLAUDE") || k.hasPrefix("CODEX_") || k.hasPrefix("GHOSTTY_") || k.hasPrefix("CMUX_") || k.hasPrefix("ORCA_")
    || ["GHOSTDESK_COLOR_SLOT", "AI_AGENT", "GROK_AGENT", "CURSOR_AGENT", "GEMINI_CLI", "TMUX", "DESK_PANE", "GDESK_NAME", "OPENCODE_SESSION_ID", "NO_COLOR"].contains(k) { unsetenv(k) }
// Holding a key repeats it, instead of offering accents.
UserDefaults.standard.register(defaults: ["ApplePressAndHoldEnabled": false])
setenv("GHOSTTY_RESOURCES_DIR", Bundle.main.resourcePath! + "/ghostty", 1)
if Desk.hidden { // a test copy types hundreds of commands, which must not end up in their own shell history
    let shell = WebPane.support.appendingPathComponent("shell").path
    try? FileManager.default.createDirectory(atPath: shell, withIntermediateDirectories: true)
    FileManager.default.createFile(atPath: shell + "/.zshrc", contents: Data("PROMPT='%~ %# '\n".utf8))
    setenv("SHELL", "/bin/zsh", 1)
    setenv("ZDOTDIR", shell, 1)
}

/// ⌃⌘F: find a chat you lost, here or in regular Ghostty.
final class Finder: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    static let shared = Finder()
    private var all: [Chat] = [], shown: [Chat] = []
    let field = NSTextField(), table = NSTableView(), scroll = NSScrollView()
    private let tabs = NSSegmentedControl(labels: ["Open", "Saved", "Last Quit", "Pinned", "Closed"], trackingMode: .selectOne, target: nil, action: nil)
    private let hint = NSTextField(labelWithString: "")
    private let pinButton = NSButton(), allButton = NSButton()
    private var openIDs: [String: String] = [:]
    private var generation = 0
    private var loading = false
    private let dates: DateFormatter = {
        let d = DateFormatter()
        d.dateStyle = .short; d.timeStyle = .short; d.doesRelativeDateFormatting = true
        return d
    }()
    lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 498), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.appearance = NSAppearance(named: .darkAqua)
        p.isReleasedWhenClosed = false
        p.delegate = self
        p.level = .floating
        if Desk.hidden { p.alphaValue = 0; p.ignoresMouseEvents = true }
        tabs.target = self; tabs.action = #selector(switchTab)
        tabs.frame = NSRect(x: 18, y: 446, width: 428, height: 28)
        tabs.segmentDistribution = .fillEqually
        pinButton.bezelStyle = .rounded
        pinButton.frame = NSRect(x: 454, y: 444, width: 128, height: 32)
        pinButton.target = self; pinButton.action = #selector(togglePin)
        pinButton.keyEquivalent = "d"; pinButton.keyEquivalentModifierMask = [.command]
        p.contentView!.addSubview(pinButton)
        allButton.title = "Reopen All"
        allButton.bezelStyle = .rounded
        allButton.frame = NSRect(x: 454, y: 2, width: 128, height: 28)
        allButton.target = self; allButton.action = #selector(reopenAll)
        p.contentView!.addSubview(allButton)
        NotificationCenter.default.addObserver(self, selector: #selector(pinsChanged), name: History.pinsChanged, object: nil)
        hint.frame = NSRect(x: 22, y: 9, width: 428, height: 18)
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        p.contentView!.addSubview(tabs); p.contentView!.addSubview(hint)
        field.frame = NSRect(x: 22, y: 398, width: 556, height: 32)
        field.font = .systemFont(ofSize: 22)
        field.placeholderString = "Find a chat by color, AI or what it is doing"
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.delegate = self
        scroll.frame = NSRect(x: 0, y: 32, width: 600, height: 352)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        let c = NSTableColumn(identifier: .init("c")); c.width = 590
        table.addTableColumn(c)
        table.headerView = nil
        table.rowHeight = 56
        table.backgroundColor = .clear
        table.style = .inset
        table.dataSource = self; table.delegate = self
        table.target = self; table.action = #selector(pick)
        p.contentView!.addSubview(field); p.contentView!.addSubview(scroll)
        return p
    }()

    func open(_ section: Int = 0) {
        field.stringValue = ""
        panel.center()
        tabs.selectedSegment = section
        panel.makeKeyAndOrderFront(nil)
        switchTab()
    }
    @objc private func switchTab() {
        generation += 1
        let ticket = generation, section = tabs.selectedSegment
        loading = true
        field.placeholderString = section == 0 ? "Find by #number, color, title, file or task" : "Find by AI, conversation, folder or ID"
        all = []; filter()
        panel.makeFirstResponder(field)
        if section == 0 {
            Scan.shared.everyone { [self] l in
                guard generation == ticket else { return }
                let order = ["needs you", "failed", "interrupted", "failed, new", "interrupted, new", "paused", "done, new", "done", "working"]
                func rank(_ c: Chat) -> Int { order.firstIndex(of: c.state) ?? order.count }
                all = l.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
                loading = false; filter()
            }
        } else {
            History.load { [self] rows in
                guard generation == ticket else { return }
                openIDs = History.openHere()
                switch section {
                case 2: all = rows.filter { History.previous.contains($0.id) }
                case 4: all = History.recentlyClosed(rows)
                default: all = rows
                }
                loading = false; filter()
            }
        }
    }
    func filter(keeping row: Int = 0) {
        let words = field.stringValue.lowercased().split(separator: " ")
        let section = tabs.selectedSegment
        let source = section == 3 ? all.filter(History.isPinned) : all
        shown = words.isEmpty ? source : source.filter { History.matches($0, words) }
        if section == 0, words.count == 1, let i = shown.firstIndex(where: { $0.id == words[0] }), i > 0 {
            shown.insert(shown.remove(at: i), at: 0)
        }
        table.reloadData()
        if !shown.isEmpty { move(min(max(0, row), shown.count - 1)) }
        updateSelection()
    }
    var selected: Chat? { shown.indices.contains(table.selectedRow) ? shown[table.selectedRow] : nil }
    func tableViewSelectionDidChange(_ notification: Notification) { updateSelection() }
    private var closedOnes: [Chat] { shown.filter { openIDs[$0.id] == nil } }
    @objc func reopenAll() {
        let these = closedOnes
        panel.close()
        History.resumeAll(these) { failed in
            if !failed.isEmpty { AppDelegate.sorry(failed.joined(separator: "\n"), title: "\(failed.count) of \(these.count) could not be reopened") }
        }
    }
    private func updateSelection() {
        allButton.isHidden = tabs.selectedSegment != 2 || closedOnes.count < 2
        pinButton.isEnabled = selected.flatMap(History.session) != nil
        pinButton.title = selected.map(History.isPinned) == true ? "Unpin  ⌘D" : "Pin  ⌘D"
        pinButton.toolTip = pinButton.isEnabled ? "Keep this conversation in Pinned or remove it" : "Choose a chat with a saved conversation"
        if loading { hint.stringValue = "Looking for chats…" }
        else if let c = selected {
            let action = c.place != "Saved" ? "jump" : openIDs[c.id].map { "jump to #\($0)" } ?? "reopen"
            hint.stringValue = "\(shown.count) found   ·   ↑ ↓ select   ↵ \(action)   ·   Tab switch list"
        } else if tabs.selectedSegment == 2 && all.isEmpty { hint.stringValue = "No saved chats from last time" }
        else if tabs.selectedSegment == 1 && all.isEmpty { hint.stringValue = "No saved chats yet" }
        else if tabs.selectedSegment == 4 && all.isEmpty { hint.stringValue = "No saved conversations closed this run" }
        else if tabs.selectedSegment == 3 && !all.contains(where: History.isPinned) {
            hint.stringValue = "Choose a chat in Open or Saved and press ⌘D to pin it."
        } else { hint.stringValue = "No matching chats" }
    }
    @objc private func pinsChanged() {
        if panel.isVisible { filter(keeping: table.selectedRow) }
    }
    @objc private func togglePin() {
        guard let c = selected else { return }
        do { try History.pin(c, on: !History.isPinned(c)) }
        catch { hint.stringValue = error.localizedDescription }
        panel.makeFirstResponder(field)
    }
    var names: [String] { shown.map(\.name) }
    var shownIDs: [String] { shown.map(\.id) }
    func controlTextDidChange(_ n: Notification) { filter() }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        let r = table.selectedRow
        switch s {
        case #selector(NSResponder.moveDown(_:)): move(min(shown.count - 1, r + 1))
        case #selector(NSResponder.moveUp(_:)): move(max(0, r - 1))
        case #selector(NSResponder.insertNewline(_:)): pick()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            let step = s == #selector(NSResponder.insertTab(_:)) ? 1 : -1
            tabs.selectedSegment = (tabs.selectedSegment + step + tabs.segmentCount) % tabs.segmentCount
            switchTab()
        case #selector(NSResponder.cancelOperation(_:)): panel.close()
        default: return false
        }
        return true
    }
    private func move(_ i: Int) { if i >= 0 { table.selectRowIndexes([i], byExtendingSelection: false); table.scrollRowToVisible(i) } }
    @objc private func pick() {
        guard let c = selected else { return }
        panel.close()
        if c.place == "Saved" {
            History.resume(c, focus: true) { if let error = $0["error"] as? String { AppDelegate.sorry(error, title: "Cannot reopen this chat") } }
        } else if let p = Int(c.id).flatMap(Desk.shared.find) { p.focus() }
        else if let g = c.ghosttyId { Scan.shared.ghostty("focus t", [g]) { _ in } }
    }
    func windowDidResignKey(_ n: Notification) { panel.close() }
    func numberOfRows(in t: NSTableView) -> Int { shown.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let x = shown[row], v = NSView()
        let saved = x.place == "Saved"
        let where_ = saved ? "  ·  " + x.title : "  ·  #" + x.id + (x.place == "Ghostdesk" ? "" : "  ·  in " + x.place)
        let star = History.isPinned(x) ? "★ " : ""
        let here = saved ? openIDs[x.id].map { "  ·  Open #\($0)" } ?? "" : ""
        let a = NSTextField(labelWithString: star + x.name + here + (x.state.isEmpty ? "" : "  ·  " + x.state) + where_)
        a.font = .systemFont(ofSize: 15, weight: .semibold)
        a.lineBreakMode = .byTruncatingTail
        let names = ["blue", "green", "red", "purple", "teal", "brown", "pink", "olive", "indigo", "gray"]
        let hex: [UInt32] = [0x5fb0ff, 0x5fdc8c, 0xff7a86, 0xc08bff, 0x4fd8d2, 0xffb45c, 0xff85d5, 0xbccf5a, 0x8d9bff, 0xc4c9cf]
        if let i = names.firstIndex(where: x.name.lowercased().contains) {
            a.textColor = NSColor(srgbRed: CGFloat(hex[i] >> 16) / 255, green: CGFloat(hex[i] >> 8 & 255) / 255, blue: CGFloat(hex[i] & 255) / 255, alpha: 1)
        }
        let folder = (x.cwd as NSString).abbreviatingWithTildeInPath
        let detail = saved ? dates.string(from: x.modified) + "  ·  " + folder : (x.task.isEmpty ? folder : x.task)
        let b = NSTextField(labelWithString: detail)
        v.toolTip = [x.title, x.task, folder, x.id].filter { !$0.isEmpty }.joined(separator: "\n")
        b.font = .systemFont(ofSize: 13); b.textColor = .secondaryLabelColor; b.lineBreakMode = .byTruncatingTail
        a.frame = NSRect(x: 8, y: 28, width: 550, height: 20); b.frame = NSRect(x: 8, y: 8, width: 550, height: 18)
        v.addSubview(a); v.addSubview(b)
        return v
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let ais = [("Claude Chat", "claude"), ("Claude 2 Chat", "claude2"),
                      ("Codex Chat", "codex"), ("Codex 2 Chat", "codex2"), ("Grok Chat", "grok"),
                      ("Antigravity Chat", "agy"), ("Cursor Chat", "cursor-agent"), ("OpenCode Chat", "opencode")]
    private var front: ChatWindow? { Desk.shared.front ?? Desk.shared.windows.last }

    func applicationDidFinishLaunching(_ n: Notification) {
        _ = Engine.shared
        if Desk.hidden { // a test copy must not flash anything on their screen, questions and panels included
            NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: nil) { n in
                if let w = n.object as? NSWindow, w.alphaValue != 0 { w.alphaValue = 0; w.ignoresMouseEvents = true }
            }
        }
        NSWindow.allowsAutomaticWindowTabbing = false
        menu()
        Keys.start()
        Server.shared.start()
        Scan.shared.start()
        Alerts.shared.start()
        ShowKey.start()
        let kept = Keep.alive().map { id, cwd in
            let p = Desk.shared.terminal(cwd: cwd, id: id)
            p.nick = Keep.name(id)
            return p
        }
        Layout.restore(kept)
        Made.awake() // before a new launch chat is made, so only chats that came back keep their lists
        Queue.shared.start()
        if kept.isEmpty {
            Desk.shared.newChat()
            if !Desk.shared.quiet, !History.previous.isEmpty { Finder.shared.open(2) }
        }
        Desk.shared.quiet = Desk.hidden
    }
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows v: Bool) -> Bool {
        if Desk.shared.windows.isEmpty { Desk.shared.newChat() }
        return true
    }
    func applicationDidBecomeActive(_ n: Notification) { ghostty(true); Newer.shared.look() }
    func applicationDidResignActive(_ n: Notification) { ghostty(false) }
    private func ghostty(_ on: Bool) { ghosttyFocus(on) }
    func applicationWillTerminate(_ n: Notification) { Newer.leaving = true; History.save(); Layout.save(); Made.keep() }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        let chats = Desk.shared.chats
        func starting(_ p: Pane) -> Bool { p.job || History.starting(p) }
        let n = Newer.working()
        // Empty shells are not worth keeping. Looked at again, because one can have started something while the question was up.
        func tidy() {
            guard Keep.on else { return }
            let now = Proc.all()
            for p in chats where p.agent.isEmpty && !starting(p) && Keep.idle(p.id, now) { Keep.stop(p.id) }
        }
        guard n > 0, !Desk.hidden, !Newer.restarting else { tidy(); return .terminateNow }
        let q = NSAlert()
        let s = n == 1 ? "" : "s"
        if Keep.on {
            q.messageText = "Quit Ghostdesk?"
            q.informativeText = "\(n) chat\(s) can keep running in the background and come back when you open Ghostdesk again."
            q.addButton(withTitle: "Keep running"); q.addButton(withTitle: "Cancel"); q.addButton(withTitle: "End chat\(s)")
            switch q.runModal() {
            case .alertFirstButtonReturn: tidy(); return .terminateNow
            case .alertThirdButtonReturn: chats.forEach { Keep.stop($0.id) }; return .terminateNow
            default: return .terminateCancel
            }
        }
        q.messageText = "Quit and end \(n) AI chat\(s)?"
        q.informativeText = "Running jobs will stop. Next time you open Ghostdesk, you can choose which saved conversations to resume."
        q.addButton(withTitle: "Cancel"); q.addButton(withTitle: "Quit")
        return q.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    private func menu() {
        let bar = NSMenu()
        func sub(_ t: String) -> NSMenu { let i = NSMenuItem(), m = NSMenu(title: t); i.submenu = m; bar.addItem(i); return m }
        func item(_ m: NSMenu, _ t: String, _ s: Selector, _ k: String = "", _ f: NSEvent.ModifierFlags = .command, _ o: Any? = nil, me: Bool = true) {
            let i = NSMenuItem(title: t, action: s, keyEquivalent: k)
            i.keyEquivalentModifierMask = f; i.representedObject = o
            if me { i.target = self }
            m.addItem(i)
        }
        let cc: NSEvent.ModifierFlags = [.control, .command]
        let app = sub("Ghostdesk")
        Newer.shared.attach(app)
        item(app, "Ghostty Settings…", #selector(settings), ",")
        item(app, "Hide Ghostdesk", #selector(NSApplication.hide(_:)), "h", me: false)
        item(app, "Quit Ghostdesk", #selector(NSApplication.terminate(_:)), "q", me: false)
        let c = sub("Chat")
        c.delegate = Limits.shared
        item(c, "New Window", #selector(newWindow), "n")
        item(c, "New Tab", #selector(newTab), "t")
        item(c, "Find a Chat…", #selector(find), "f", cc)
        item(c, "Reopen Saved Chat…", #selector(saved))
        item(c, "Reopen Last Closed Chat", #selector(reopenClosed), "T", [.command, .shift])
        item(c, "Copy Last AI Reply", #selector(copyReply))
        item(c, "Next Chat to Look At", #selector(nextWaiting), "y")
        c.addItem(.separator())
        for (n, cmd) in Self.ais { item(c, "New \(n)", #selector(newAI(_:)), "", .command, cmd) }
        item(c, "Ask Several AIs…", #selector(askSeveral), "a", cc)
        c.addItem(.separator())
        item(c, "Join All Windows", #selector(joinAll), "j", cc)
        item(c, "Split Off This Chat", #selector(splitOff), "u", cc)
        item(c, "Undo Last Join", #selector(undoJoin), "z", cc)
        item(c, "Previous Chat", #selector(previous), "p", cc)
        item(c, "Peek at All Chats", #selector(peek), "o", cc)
        item(c, "Name This Chat…", #selector(nameChat))
        item(c, "Open What It Made", #selector(openMade), "e", cc)
        item(c, "Do This Next…", #selector(doThisNext))
        item(c, "Send Selection to a Chat…", #selector(handOff), "s", cc)
        item(c, "Carry On With Another AI…", #selector(carryOn))
        c.addItem(.separator())
        item(c, "Close", #selector(closePane), "w")
        let e = sub("Edit") // the terminal ignores the first three; web pages and text boxes need them
        item(e, "Undo", Selector(("undo:")), "z", me: false)
        item(e, "Redo", Selector(("redo:")), "z", [.command, .shift], me: false)
        item(e, "Cut", #selector(NSText.cut(_:)), "x", me: false)
        item(e, "Copy", #selector(NSText.copy(_:)), "c", me: false)
        item(e, "Paste", #selector(NSText.paste(_:)), "v", me: false)
        item(e, "Select All", #selector(NSResponder.selectAll(_:)), "a", me: false)
        let s = sub("Show")
        item(s, "Tools…", #selector(showTools))
        item(s, "Canvas", #selector(canvas), "k", cc)
        item(s, "Browser", #selector(browser), "b", cc)
        item(s, "Toggle Browser Drawing Tools", #selector(markBrowser), "m", cc)
        item(s, "Code Changes", #selector(changes), "g", cc)
        // Add-ons with a panel show up here by themselves.
        for m in ((try? FileManager.default.contentsOfDirectory(atPath: Self.project + "/modules")) ?? []).sorted()
        where FileManager.default.fileExists(atPath: "\(Self.project)/modules/\(m)/panel.html") {
            item(s, m == "search" ? "Search Open Chats…" : m.capitalized, #selector(addOn(_:)), "", .command, m)
        }
        let w = sub("Window")
        item(w, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", me: false)
        item(w, "Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "", me: false)
        item(w, "Spread Out Windows", #selector(spreadOut), "t", cc)
        NSApp.mainMenu = bar
        NSApp.windowsMenu = w
    }
    @objc private func settings() { NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.config/ghostty/config")) }
    @objc private func newWindow() { Desk.shared.newChat() }
    @objc private func newTab() { Desk.shared.newChat(tabOf: front) }
    @objc private func newAI(_ i: NSMenuItem) { Desk.shared.newChat(run: i.representedObject as? String) }
    @objc private func askSeveral() { Team.ask() }
    @objc private func find() { Finder.shared.open() }
    @objc private func saved() { Finder.shared.open(1) }
    @objc func reopenClosed() {
        History.reopen(focus: true) {
            if let error = $0["error"] as? String { Self.sorry(error, title: "Cannot reopen this chat") }
        }
    }
    @objc private func copyReply() {
        guard let p = front?.focused, let c = Scan.shared.local.first(where: { $0.id == String(p.id) }), !p.agent.isEmpty else {
            Self.sorry("Select a chat with an AI first.", title: "No reply to copy")
            return
        }
        Scan.shared.reply(c) { text, error in
            if let text { Engine.copy(text) }
            else { Self.sorry(error ?? "", title: "No reply to copy") }
        }
    }
    @objc private func nextWaiting() { Desk.shared.nextWaiting() }
    @objc private func joinAll() {
        guard let f = front else { return }
        let current = f.focused
        Desk.shared.together { for w in Desk.shared.windows where w !== f { Desk.shared.join(w, into: f) } }
        current?.focus()
    }
    @objc private func undoJoin() { Desk.shared.undoJoin() }
    @objc private func previous() { Recent.back() }
    @objc private func peek() { Peek.shared.open() }
    @objc private func nameChat() { Nickname.ask() }
    @objc private func openMade() { Made.open() }
    @objc private func doThisNext() { Queue.shared.ask() }
    @objc private func handOff() { Handoff.ask() }
    @objc private func carryOn() { Story.ask() }
    @objc private func splitOff() { if let p = front?.focused { Desk.shared.popOut(p, focus: true) } }
    @objc private func spreadOut() { Desk.shared.spread() }
    @objc private func closePane() {
        if let p = NSApp.keyWindow as? NSPanel { p.close(); return } // ⌘W in the Find panel must not end a chat
        if let f = front?.focused { if ChatWindow.mayClose([f]) { f.close() } } else { NSApp.keyWindow?.close() }
    }
    private func show(_ k: Pane.Kind, cwd: String? = nil) {
        if let p = Desk.shared.panes.last(where: { $0.kind == k && !$0.isAddon }) {
            if k == .changes, let cwd, p.cwd != cwd { p.cwd = cwd; p.web?.loadChanges(force: true) }
            p.focus(); return
        }
        Desk.shared.open(WebPane.make(k, cwd: cwd), near: front)
    }
    @objc private func markBrowser() {
        Desk.shared.front?.activeInk?.toggle()
    }
    @objc private func showTools() { DeskTools.shared.open(front?.focused) }
    @objc private func canvas() {
        guard let win = front, let chat = win.focused, chat.kind == .chat else { show(.canvas); return }
        if let board = win.panes.first(where: { $0.kind == .canvas }) { board.focus(); return }
        let board = WebPane.make(.canvas)
        win.addPreview(board, beside: chat)
        board.focus()
    }
    @objc private func browser() {
        let current = front?.focused
        if current?.kind == .browser, current?.isAddon == false { current?.focus(); return }
        let owner = current?.kind == .chat ? current.map { String($0.id) } : nil
        if let existing = WebPane.browser(for: owner) { existing.focus(); return }
        let p = WebPane.make(.browser, owner: owner)
        if let chat = current, let win = chat.win, chat.kind == .chat {
            win.addPreview(p, beside: chat)
            p.focus()
        } else { Desk.shared.open(p, near: front) }
    }
    private static let project = Bundle.main.object(forInfoDictionaryKey: "GhostdeskProject") as? String ?? ""
    /// `gdesk panel` does the work in its own process, so a broken add-on can't hang or crash the app.
    @objc private func addOn(_ i: NSMenuItem) {
        let origin = front?.focused?.id
        Self.gdesk(["panel", i.representedObject as? String ?? ""]) { id in
            if let pane = Int(id).flatMap(Desk.shared.find), pane.isAddon, NSApp.isActive, self.front?.focused?.id == origin { pane.focus() }
        }
    }
    /// Runs a gdesk command and gives back what it printed. `title` heads the message if it fails, nil keeps quiet.
    /// It runs for the chat in front, unless it is the user's own: an AI may answer and close what it opened itself.
    static func gdesk(_ args: [String], title: String? = "That add-on did not open", forFront: Bool = true, _ done: @escaping (String) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: project + "/gdesk")
        p.arguments = args
        p.environment = ProcessInfo.processInfo.environment.merging(["DESK_PANE": forFront ? Desk.shared.front?.focused.map { String($0.id) } ?? "" : ""]) { $1 }
        do {
            try PipeRead.run(p) { status, said, why in
                DispatchQueue.main.async {
                    if status == 0 { done(said) } else if let title { sorry(why, title: title) }
                }
            }
        } catch { if let title { sorry(error.localizedDescription, title: title) } }
    }
    static func sorry(_ why: String, title: String = "That add-on did not open") {
        let why = ending(why)
        box {
            if Desk.hidden { NSLog("%@: %@", title, why); return }
            let a = NSAlert()
            a.messageText = title
            a.informativeText = why
            a.runModal()
        }
    }
    /// Shows a box. Never from inside a main-queue block: every chat and gdesk call would stop until the user answers.
    /// It waits for an open box or menu to go first, so an error can't take the keys the user is typing there.
    static func box(_ show: @escaping () -> Void) { RunLoop.main.perform(inModes: [.default], block: show) }
    /// The last lines, where programs say what went wrong. A long message would push the OK button off the screen.
    private static func ending(_ why: String) -> String {
        let all = why.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = all.split(separator: "\n", omittingEmptySubsequences: false).suffix(12).joined(separator: "\n").suffix(700)
        return end.count < all.count ? "…" + end : all
    }
    @objc private func changes() { show(.changes, cwd: front?.focused?.cwd) }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(Desk.hidden ? .prohibited : .regular) // a test copy must never take the keyboard
NSApplication.shared.run()
