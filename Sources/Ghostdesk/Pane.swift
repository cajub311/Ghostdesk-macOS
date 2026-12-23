import AppKit
import WebKit

/// One thing in a window: a chat, the canvas, a browser or a changes view.
final class Pane {
    enum Kind: String { case chat, canvas, browser, changes }
    private static var last = 0

    let id: Int
    let kind: Kind
    let content: NSView
    var term: TermView? { content as? TermView }
    var isAddon = false
    var web: WebPane?
    lazy var box = PaneBox(self)
    weak var win: ChatWindow?

    var title: String
    var cwd: String
    var color = Engine.shared.background

    // Filled in by Scan
    var agent = ""        // "Claude", "Codex", … or "" for a plain shell
    var task = ""         // what it is working on
    var files: [String] = []
    var status = ""       // working, done, needs you, paused, failed, interrupted, or ""
    var until = ""        // when a paused chat is set to continue
    var note: String?     // set by the AI itself: gdesk doing "…"
    var pinged = false    // rang the bell since the user last looked
    var unseen = false    // finished since the user last looked
    var said: String?     // what it said when it rang
    var opener: String?   // the AI that opened it, which may answer and close it. Nil when the user did
    var job = false       // started with a job it has not begun yet
    var began: Date?      // when it started working on what it is doing now
    var since: Date?      // when its status began. Nil when that is not known
    var drawn = ""        // the status as last written in its window
    var screenHash = 0
    var screenChanged = Date.distantPast

    var nick = ""         // their own name for it
    var shared = ""       // a file another open chat is changing too

    init(kind: Kind, content: NSView, title: String, cwd: String? = nil, id kept: Int? = nil) {
        Self.last = max(Self.last + (kept == nil ? 1 : 0), kept ?? 0)
        id = kept ?? Self.last
        self.kind = kind
        self.content = content
        self.title = title
        self.cwd = cwd ?? NSHomeDirectory()
        (content as? TermView)?.pane = self
    }

    var name: String { nick.isEmpty ? Scan.name(self) : Scan.name(self) + " · " + nick }
    /// The user has it in front of them right now.
    var isWatched: Bool { win?.isKey == true && win?.focused === self }
    var warning: String { shared.isEmpty ? "" : "⚠ also being changed elsewhere: " + shared }
    var isBusy: Bool { status == "working" || status == "paused" }
    var statusText: String {
        if status == "paused" { return until.isEmpty ? "paused" : "paused until " + until }
        let m = since.map { Int(Date().timeIntervalSince($0) / 60) } ?? 0
        return status + (unseen ? ", new" : "") + (status.isEmpty || m < 1 ? "" : m < 60 ? " \(m)m" : " \(m / 60)h \(m % 60)m")
    }
    var label: String { [name, statusText, warning].filter { !$0.isEmpty }.joined(separator: "  ·  ") }

    func close() {
        if kind == .chat, win != nil { History.closing(self) }
        term?.shutdown()
        if kind == .chat { Keep.stop(id) }
        web?.stop()
        Alerts.shared.clear(id, ended: true)
        if opener != nil { Owners.handOver(self) }
        win?.remove(self)
    }

    func didFocus() {
        guard let win else { return }
        win.focused = self
        if win.isKey || Desk.hidden { Recent.picked(self) }
        if win.isKey, !Desk.shared.joining { // the user is looking at it now
            Desk.shared.front = win
            pinged = false
            unseen = false
            if status == "needs you", agent.isEmpty { status = "" }
            Desk.shared.badge()
            Alerts.shared.clear(id)
        }
        win.refreshLabels()
    }

    func focus() {
        if !Desk.hidden { win?.window.makeKeyAndOrderFront(nil) }
        takeKeyboard()
    }
    /// Gets the typing inside its window, without bringing the window forward.
    func takeKeyboard() {
        guard let w = win else { return }
        if let z = w.zoomed, z !== self { w.toggleZoom(z) }
        if box.isHidden { w.window.contentView?.layoutSubtreeIfNeeded() }
        w.window.makeFirstResponder(web?.view ?? content)
    }

    // Search bar (⌘F, driven by the Ghostty engine)
    private var search: SearchBar?
    func showSearch() {
        guard let term else { return }
        if search == nil {
            let s = SearchBar(term)
            search = s
            box.addSubview(s)
        }
        box.needsLayout = true
        box.layoutSubtreeIfNeeded()
        search?.isHidden = false
        term.window?.makeFirstResponder(search?.field)
    }
    func hideSearch() {
        guard let search, !search.isHidden else { return }
        search.isHidden = true
        term?.window?.makeFirstResponder(term)
    }
    func placeSearch(in r: NSRect) { search?.frame = NSRect(x: r.maxX - 290, y: r.maxY - 44, width: 276, height: 32) }
}

final class SearchBar: NSView, NSTextFieldDelegate {
    let field = NSTextField()
    private weak var term: TermView?
    init(_ t: TermView) {
        term = t
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.13, alpha: 1).cgColor
        layer?.cornerRadius = 8
        field.placeholderString = "Find in this chat"
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.textColor = .white
        field.font = .systemFont(ofSize: 14)
        field.frame = NSRect(x: 12, y: 6, width: 252, height: 20)
        field.delegate = self
        addSubview(field)
    }
    required init?(coder: NSCoder) { fatalError() }
    func controlTextDidChange(_ n: Notification) { term?.action("search:" + field.stringValue) }
    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if s == #selector(cancelOperation(_:)) { term?.action("end_search"); return true }
        if s == #selector(insertNewline(_:)) {
            term?.action(NSEvent.modifierFlags.contains(.shift) ? "navigate_search:previous" : "navigate_search:next")
            return true
        }
        return false
    }
}

/// A pane plus its colored bar. The bar only shows when a window holds more than one thing.
final class PaneBox: NSView {
    static let bar: CGFloat = 28
    unowned let pane: Pane
    private let header: PaneHeader
    var showsBar = false { didSet { needsLayout = true } }

    init(_ p: Pane) {
        pane = p
        header = PaneHeader(p)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        addSubview(p.content)
        addSubview(header)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let h = showsBar ? Self.bar : 0
        header.isHidden = !showsBar
        header.frame = NSRect(x: 0, y: bounds.height - Self.bar, width: bounds.width, height: Self.bar)
        let n = Queue.shared.height(pane)
        let r = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - h - n))
        if pane.content.frame != r { pane.content.frame = r }
        Queue.shared.place(pane, in: NSRect(x: 0, y: r.maxY, width: bounds.width, height: n))
        pane.placeSearch(in: r)
    }

    func refresh(focused: Bool) { header.refresh(focused: focused) }
}

/// Drag this bar out of the window to give the chat its own window again, or onto another window to join it.
final class PaneHeader: NSView {
    weak var pane: Pane? // a chat can end in the middle of a drag
    private let label = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let x = NSButton(title: "✕", target: nil, action: nil)
    private var start: NSPoint?

    init(_ p: Pane) {
        pane = p
        super.init(frame: .zero)
        wantsLayer = true
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        x.isBordered = false
        x.contentTintColor = .white
        x.target = self
        x.action = #selector(closeIt)
        x.toolTip = "Close"
        toolTip = "Drag out to give this its own window"
        status.font = .systemFont(ofSize: 12, weight: .semibold)
        status.alignment = .center
        status.wantsLayer = true
        status.layer?.backgroundColor = NSColor(white: 0, alpha: 0.45).cgColor
        status.layer?.cornerRadius = 9
        addSubview(label)
        addSubview(status)
        addSubview(x)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = status.stringValue.isEmpty ? 0 : status.intrinsicContentSize.width + 16
        status.frame = NSRect(x: bounds.width - 36 - w, y: 5, width: w, height: 18)
        label.frame = NSRect(x: 12, y: 5, width: max(0, status.frame.minX - 20), height: 18)
        x.frame = NSRect(x: bounds.width - 28, y: 4, width: 20, height: 20)
    }
    func refresh(focused: Bool) {
        guard let pane else { return }
        label.stringValue = pane.shared.isEmpty ? pane.name : "⚠ \(pane.name) · \(pane.shared)"
        label.toolTip = pane.label
        status.stringValue = pane.status.isEmpty ? "" : "● " + pane.statusText
        status.textColor = ["working": NSColor.systemYellow, "done": .systemGreen, "failed": .systemRed, "interrupted": .systemOrange, "paused": .systemOrange, "needs you": .systemRed.blended(withFraction: 0.35, of: .white)!][pane.status] ?? .white
        needsLayout = true
        label.textColor = NSColor(white: 1, alpha: focused ? 1 : 0.72)
        layer?.backgroundColor = pane.color.bright(focused ? 0.34 : 0.14).cgColor
    }
    @objc private func closeIt() { if let pane, ChatWindow.mayClose([pane]) { pane.close() } }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let v = super.hitTest(p)
        return v === label || v === status ? self : v
    }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { start = Mouse.at; pane?.focus() }
    override func mouseDragged(with e: NSEvent) {
        guard let pane, start != nil else { return }
        NSCursor.closedHand.set()
        Desk.shared.glow(Desk.shared.windowUnder(Mouse.at, except: pane.win))
    }
    override func mouseUp(with e: NSEvent) {
        NSCursor.arrow.set()
        Desk.shared.glow(nil)
        guard let s = start, let pane, let window else { return }
        start = nil
        let p = Mouse.at
        guard hypot(p.x - s.x, p.y - s.y) > 40 else { return }
        if let other = Desk.shared.windowUnder(p, except: pane.win) { Desk.shared.join(pane, into: other, focus: true); return }
        // Letting go back on its own bar means the user changed their mind.
        if !window.convertToScreen(convert(bounds, to: nil)).contains(p) { Desk.shared.popOut(pane, at: p, focus: true) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil, start != nil { start = nil; Desk.shared.glow(nil); NSCursor.arrow.set() }
    }
}

extension NSColor {
    func bright(_ f: CGFloat) -> NSColor { usingColorSpace(.sRGB)?.blended(withFraction: f, of: vivid) ?? self }
    /// The same hue, turned up. Used for bars and glows.
    var vivid: NSColor {
        guard let c = usingColorSpace(.sRGB) else { return self }
        return NSColor(hue: c.hueComponent, saturation: c.saturationComponent < 0.12 ? 0.05 : 0.6, brightness: 0.95, alpha: 1)
    }
}
