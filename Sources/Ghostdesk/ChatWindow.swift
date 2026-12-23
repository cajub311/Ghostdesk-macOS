import AppKit
import GhosttyKit

/// How the panes in one window are divided up.
final class Node {
    var pane: Pane?
    var a: Node?, b: Node?
    var sideBySide = true
    var ratio: CGFloat = 0.5
    var frame = NSRect.zero
    init(_ p: Pane) { pane = p }
    var panes: [Pane] { pane.map { [$0] } ?? (a!.panes + b!.panes) }
    func find(_ p: Pane) -> Node? { pane === p ? self : a?.find(p) ?? b?.find(p) }
    func parent(of n: Node) -> Node? { a === n || b === n ? self : a?.parent(of: n) ?? b?.parent(of: n) }
    func become(_ o: Node) { pane = o.pane; a = o.a; b = o.b; sideBySide = o.sideBySide; ratio = o.ratio }

    var all: [Node] { [self] + (a?.all ?? []) + (b?.all ?? []) }
    func copy() -> Node {
        let n = Node(panes[0])
        n.become(self)
        n.a = a?.copy(); n.b = b?.copy()
        return n
    }
    /// Puts `p` next to everything in here.
    func split(_ p: Pane, sideBySide side: Bool, before: Bool = false) {
        let old = Node(p), new = Node(p)
        old.become(self)
        pane = nil; sideBySide = side; ratio = 0.5
        a = before ? new : old
        b = before ? old : new
    }
    /// Gives every part of the row or column that `n` is in the same room.
    func even(around n: Node) {
        var top = n
        while let up = parent(of: top), up.sideBySide == n.sideBySide { top = up }
        func parts(_ m: Node) -> CGFloat { m.pane == nil && m.sideBySide == n.sideBySide ? parts(m.a!) + parts(m.b!) : 1 }
        func go(_ m: Node) {
            guard m.pane == nil, m.sideBySide == n.sideBySide else { return }
            m.ratio = parts(m.a!) / parts(m); go(m.a!); go(m.b!)
        }
        go(top)
    }
    func divide(_ r: NSRect) {
        frame = r
        guard let a, let b else { return }
        let g = min(SplitArea.gap, max(0, (sideBySide ? r.width : r.height) - 2))
        if sideBySide {
            let w = ((r.width - g) * ratio).rounded()
            a.divide(NSRect(x: r.minX, y: r.minY, width: w, height: r.height))
            b.divide(NSRect(x: r.minX + w + g, y: r.minY, width: r.width - w - g, height: r.height))
        } else { // a is on top
            let h = ((r.height - g) * ratio).rounded()
            a.divide(NSRect(x: r.minX, y: r.maxY - h, width: r.width, height: h))
            b.divide(NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height - h - g))
        }
    }
}

final class SplitArea: NSView {
    weak var owner: ChatWindow? // the window can outlive its owner for a moment while it closes
    private var dragging: Node?
    let glow = NSView()
    init(_ o: ChatWindow) {
        owner = o
        super.init(frame: .zero)
        wantsLayer = true
        glow.wantsLayer = true
        glow.layer?.borderWidth = 6
        glow.layer?.zPosition = 100
        glow.isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    static let gap: CGFloat = 5

    override func layout() {
        super.layout()
        glow.frame = bounds
        guard let owner, let root = owner.root else { return }
        window?.invalidateCursorRects(for: self)
        if let z = owner.zoomed {
            for p in root.panes { p.box.isHidden = p !== z }
            z.box.frame = bounds
            return
        }
        root.divide(bounds)
        for n in root.all { if let p = n.pane { p.box.isHidden = false; p.box.frame = n.frame } }
    }
    private func each(_ n: Node?, _ f: (Node, NSRect) -> Void) {
        guard let n, n.pane == nil, let b = n.b?.frame, let a = n.a?.frame else { return }
        f(n, n.sideBySide ? NSRect(x: a.maxX - 2, y: n.frame.minY, width: Self.gap + 4, height: n.frame.height)
                          : NSRect(x: n.frame.minX, y: b.maxY - 2, width: n.frame.width, height: Self.gap + 4))
        each(n.a, f); each(n.b, f)
    }
    override func resetCursorRects() {
        guard let owner, owner.zoomed == nil else { return }
        each(owner.root) { addCursorRect($1, cursor: $0.sideBySide ? .resizeLeftRight : .resizeUpDown) }
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let q = convert(p, from: superview)
        var hit = false
        if let owner, owner.zoomed == nil { each(owner.root) { if $1.contains(q) { hit = true } } }
        return hit ? self : super.hitTest(p)
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        dragging = nil
        each(owner?.root) { if $1.contains(p) { dragging = $0 } }
        if e.clickCount == 2 { dragging?.ratio = 0.5; needsLayout = true }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let n = dragging else { return }
        let p = convert(e.locationInWindow, from: nil)
        let f = n.sideBySide ? (p.x - n.frame.minX) / n.frame.width : (n.frame.maxY - p.y) / n.frame.height
        n.ratio = min(0.9, max(0.1, f))
        needsLayout = true
    }
    override func mouseUp(with e: NSEvent) { dragging = nil }
}

// WebKit can claim a shortcut for a page's key handler before the Show menu sees it.
private final class DeskWindow: NSWindow {
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if e.type == .keyDown,
           e.modifierFlags.intersection([.command, .control, .option, .shift]) == [.command, .control],
           e.charactersIgnoringModifiers?.lowercased() == "m",
           let ink = (delegate as? ChatWindow)?.activeInk {
            if !e.isARepeat { ink.toggle() }
            return true
        }
        return super.performKeyEquivalent(with: e)
    }
}

final class ChatWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private(set) var root: Node?
    var zoomed: Pane?
    weak var focused: Pane?
    private lazy var area = SplitArea(self)
    var panes: [Pane] { root?.panes ?? [] }
    private(set) var isKey = false
    var activeInk: BrowserInk? {
        guard isKey else { return nil }
        let visible = panes.filter { $0.kind == .browser && !$0.isAddon && !$0.box.isHiddenOrHasHiddenAncestor }
        if let browser = visible.first(where: { $0 === focused }) { return browser.web?.browserInk }
        guard focused?.kind == .chat, visible.count == 1 else { return nil }
        return visible.first?.web?.browserInk
    }
    private var responder: NSKeyValueObservation?
    var glows: Bool { !area.glow.isHidden }

    init(_ first: Pane, frame: NSRect) {
        window = DeskWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        if Desk.hidden { window.alphaValue = 0; window.ignoresMouseEvents = true }
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.tabbingIdentifier = "chat"
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 320, height: 200)
        window.contentView = area
        root = Node(first)
        focused = first
        attach(first)
        area.addSubview(area.glow)
        refreshLabels()
        // Whatever holds the keyboard decides which pane is current, web pages and search boxes too.
        responder = window.observe(\.firstResponder) { [weak self] w, _ in
            guard let v = w.firstResponder as? NSView else { return }
            self?.panes.first { v.isDescendant(of: $0.box) }?.didFocus()
        }
    }

    private func attach(_ p: Pane) {
        p.win = self
        area.addSubview(p.box, positioned: .below, relativeTo: area.glow)
        area.needsLayout = true
        for q in panes { q.box.showsBar = panes.count > 1 }
    }

    func add(_ p: Pane, beside q: Pane? = nil, sideBySide: Bool? = nil, before: Bool = false) {
        guard let root else { return }
        area.layoutSubtreeIfNeeded() // sizes are stale when several join in a row
        if let q, let sideBySide {
            guard let n = root.find(q) else { return }
            n.split(p, sideBySide: sideBySide, before: before)
        } else {
            guard let (n, side) = bestSpot(for: p, near: q) else { return }
            n.split(p, sideBySide: side, before: before)
            root.even(around: n)
        }
        zoomed = nil
        attach(p)
        refreshLabels()
    }

    /// Keep a chat's browser and canvas in one column without taking the keyboard.
    func addPreview(_ p: Pane, beside source: Pane) {
        guard p.win == nil, let root, let chat = root.find(source) else { return }
        if let pair = root.parent(of: chat), pair.sideBySide, pair.a === chat,
           let column = pair.b, let other = column.pane, !other.isAddon,
           other.kind == .canvas || other.kind == .browser,
           other.opener == nil || other.opener == String(source.id) {
            column.split(p, sideBySide: false)
            if zoomed === other { zoomed = nil }
        } else {
            chat.split(p, sideBySide: true)
            chat.ratio = 0.6
        }
        if zoomed === source { zoomed = nil }
        attach(p)
        refreshLabels()
        makeRoom()
    }

    // MARK: Room to read

    /// What a chat needs to be easy to read: 80 letters by 24 lines, like a normal terminal.
    private var wanted: NSSize {
        let cell = panes.lazy.compactMap { $0.term?.cell }.first ?? NSSize(width: 9, height: 20)
        return NSSize(width: 80 * cell.width, height: 24 * cell.height + PaneBox.bar)
    }
    /// How much of that each pane gets, the tightest first.
    private func room(_ n: Node, in size: NSSize) -> [CGFloat] {
        n.divide(NSRect(origin: .zero, size: size))
        let want = wanted
        return n.all.filter { $0.pane != nil }.map { min($0.frame.width / want.width, $0.frame.height / want.height) }.sorted()
    }
    /// The biggest this window may get.
    private var most: NSSize {
        let now = area.bounds.size
        guard let s = window.screen?.visibleFrame, !window.styleMask.contains(.fullScreen) else { return now }
        return NSSize(width: max(now.width, s.width), height: max(now.height, s.height - (window.frame.height - now.height)))
    }
    /// Tries every place `p` could go and picks the one where the tightest pane has the most room.
    private func bestSpot(for p: Pane, near q: Pane?) -> (Node, Bool)? {
        guard let root else { return nil }
        for size in [area.bounds.size, most] {
            var best: (node: Node, side: Bool, room: [CGFloat])?
            for (i, n) in root.all.enumerated() where q == nil || n.find(q!) != nil {
                for side in [true, false] {
                    let t = root.copy(), m = t.all[i]
                    m.split(p, sideBySide: side)
                    t.even(around: m)
                    let r = room(t, in: size)
                    if best == nil || best!.room.lexicographicallyPrecedes(r) { best = (n, side, r) }
                }
            }
            // Good enough without growing, or as good as it gets.
            if let best, best.room[0] >= 1 || size == most { return (best.node, best.side) }
        }
        return nil
    }
    /// Grows the window when a pane is hard to read, only as far as needed and never past the screen.
    func makeRoom(animate: Bool = false) {
        guard let root, panes.count > 1, let s = window.screen?.visibleFrame, !window.styleMask.contains(.fullScreen) else { return }
        let now = area.bounds.size, want = wanted, limit = most
        root.divide(area.bounds)
        let all = root.all.filter { $0.pane != nil }.map(\.frame)
        let w = min(limit.width, now.width * max(1, want.width / max(1, all.map(\.width).min()!)))
        let h = min(limit.height, now.height * max(1, want.height / max(1, all.map(\.height).min()!)))
        guard w > now.width + 1 || h > now.height + 1 else { return }
        var f = window.frame
        let top = f.maxY
        f.size.width += (w - now.width).rounded(); f.size.height += (h - now.height).rounded()
        f.origin.x = max(s.minX, min(f.minX, s.maxX - f.width))
        f.origin.y = max(s.minY, min(top, s.maxY) - f.height)
        window.setFrame(f, display: true, animate: animate)
    }

    /// Takes the pane out without ending it. Closes the window if it was the last one.
    func remove(_ p: Pane) {
        guard let root, let n = root.find(p) else { return }
        p.box.removeFromSuperview()
        p.win = nil
        zoomed = nil
        var next: Pane?
        if let up = root.parent(of: n) { up.become(up.a === n ? up.b! : up.a!); next = up.panes.first } else { self.root = nil }
        for q in panes { q.box.showsBar = panes.count > 1 }
        area.needsLayout = true
        if panes.isEmpty { Desk.shared.drop(self); window.close(); return }
        if focused == nil || focused === p {
            focused = next // the one that took over the space
            next?.takeKeyboard()
        }
        refreshLabels()
    }

    /// How it is divided right now, so a join can be undone.
    func shape() -> Shape? {
        func go(_ n: Node) -> Shape { n.pane.map { .one($0.id) } ?? .two(n.sideBySide, n.ratio, go(n.a!), go(n.b!)) }
        return root.map(go)
    }
    /// Divides this window as `s` says. `free` has every pane in it, by the number it had then.
    func adopt(_ s: Shape, _ free: [Int: Pane]) {
        func build(_ s: Shape) -> Node? {
            switch s {
            case .one(let id): return free[id].map(Node.init)
            case .two(let side, let ratio, let a, let b):
                guard let x = build(a) else { return build(b) }
                guard let y = build(b) else { return x }
                let n = Node(x.panes[0])
                n.pane = nil; n.a = x; n.b = y; n.sideBySide = side; n.ratio = ratio
                return n
            }
        }
        let had = panes
        guard let tree = build(s) else { return }
        root = tree
        for p in tree.panes where !had.contains(where: { $0 === p }) { attach(p) }
        area.needsLayout = true
        refreshLabels()
    }

    func tab(after host: ChatWindow) {
        host.window.tabbingMode = .preferred
        window.tabbingMode = .preferred
        host.window.addTabbedWindow(window, ordered: .above)
    }

    func closeAll() { panes.forEach { $0.close() } }

    func refreshLabels() {
        guard let f = focused ?? panes.first else { return }
        window.title = panes.count == 1 ? f.label : panes.map { ($0.shared.isEmpty ? "" : "⚠ ") + $0.name + ($0.status == "needs you" ? " (needs you)" : "") }.joined(separator: "  +  ")
        window.subtitle = panes.count == 1 && f.kind == .chat ? f.task : ""
        window.backgroundColor = panes.count == 1 ? f.color : f.color.bright(0.08)
        area.layer?.backgroundColor = NSColor(white: 0.03, alpha: 1).cgColor
        for p in panes { p.box.refresh(focused: p === f); p.drawn = p.statusText }
    }

    func glow(_ on: Bool) {
        area.glow.isHidden = !on
        area.glow.layer?.borderColor = (focused?.color.vivid ?? .white).cgColor
    }

    // Shortcuts from the Ghostty config land here
    func toggleZoom(_ p: Pane) { zoomed = zoomed == nil && panes.count > 1 ? p : nil; area.needsLayout = true }
    func equalize() {
        func go(_ n: Node?) {
            guard let n, n.pane == nil else { return }
            let a = CGFloat(n.a!.panes.count), b = CGFloat(n.b!.panes.count)
            n.ratio = a / (a + b); go(n.a); go(n.b)
        }
        go(root); area.needsLayout = true
    }
    func focusNeighbor(of p: Pane, _ d: ghostty_action_goto_split_e) {
        let all = panes
        guard all.count > 1, let i = all.firstIndex(where: { $0 === p }) else { return }
        if zoomed != nil { zoomed = nil; area.needsLayout = true; area.layoutSubtreeIfNeeded() }
        if d == GHOSTTY_GOTO_SPLIT_NEXT { all[(i + 1) % all.count].focus(); return }
        if d == GHOSTTY_GOTO_SPLIT_PREVIOUS { all[(i + all.count - 1) % all.count].focus(); return }
        let f = p.box.frame
        let ok = all.filter { q in
            let r = q.box.frame
            switch d {
            case GHOSTTY_GOTO_SPLIT_LEFT: return r.maxX <= f.minX
            case GHOSTTY_GOTO_SPLIT_RIGHT: return r.minX >= f.maxX
            case GHOSTTY_GOTO_SPLIT_UP: return r.minY >= f.maxY
            default: return r.maxY <= f.minY
            }
        }
        ok.min { hypot($0.box.frame.midX - f.midX, $0.box.frame.midY - f.midY) < hypot($1.box.frame.midX - f.midX, $1.box.frame.midY - f.midY) }?.focus()
    }
    func nudge(_ p: Pane, _ d: ghostty_action_resize_split_direction_e, _ amount: CGFloat) {
        let wide = d == GHOSTTY_RESIZE_SPLIT_LEFT || d == GHOSTTY_RESIZE_SPLIT_RIGHT
        guard let root, var n = root.find(p) else { return }
        while let up = root.parent(of: n) {
            if up.sideBySide == wide {
                let step = amount / max(1, wide ? up.frame.width : up.frame.height)
                up.ratio = min(0.9, max(0.1, up.ratio + (d == GHOSTTY_RESIZE_SPLIT_LEFT || d == GHOSTTY_RESIZE_SPLIT_UP ? -step : step)))
                area.needsLayout = true
                return
            }
            n = up
        }
    }
    func gotoTab(_ n: Int) {
        guard let g = window.tabGroup, g.windows.count > 1, let i = g.windows.firstIndex(of: window) else { return }
        let c = g.windows.count
        let to = n == -1 ? (i + c - 1) % c : n == -2 ? (i + 1) % c : n == -3 ? c - 1 : min(max(n - 1, 0), c - 1)
        g.windows[to].makeKeyAndOrderFront(nil)
    }

    // NSWindowDelegate
    func windowDidMove(_ n: Notification) { Desk.shared.moved(self) }
    func windowDidBecomeKey(_ n: Notification) {
        isKey = true
        guard let f = focused else { return }
        // Leave a search box or web page alone if that is where the user was typing.
        if (window.firstResponder as? NSView)?.isDescendant(of: f.box) != true { f.takeKeyboard() }
        f.term?.syncFocus()
        f.didFocus()
    }
    func windowDidResignKey(_ n: Notification) {
        isKey = false
        panes.forEach { $0.term?.syncFocus() }
    }
    func windowDidChangeScreen(_ n: Notification) { panes.forEach { $0.term?.screenChanged() } }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if Self.mayClose(panes) { closeAll() }
        return false // closeAll closed the window itself
    }
    static func mayClose(_ panes: [Pane]) -> Bool {
        let procs = Keep.on ? Proc.all() : [:]
        let busy = panes.filter {
            $0.isBusy || $0.status == "needs you" || ($0.kind == .chat && $0.agent.isEmpty && Keep.on && !Keep.idle($0.id, procs))
        }
        if busy.isEmpty { return true }
        if Desk.hidden { return false }
        let a = NSAlert()
        a.messageText = busy.count == 1 ? "\(busy[0].name) is still active. Close it?" : "\(busy.count) chats are still active. Close them?"
        a.addButton(withTitle: "Keep open")
        a.addButton(withTitle: "Close")
        return a.runModal() == .alertSecondButtonReturn
    }
}
