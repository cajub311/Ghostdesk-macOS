import AppKit

/// The real mouse, or a pretend one while the self-check runs.
enum Mouse {
    static var pretend: (at: NSPoint, down: Bool)?
    static var at: NSPoint { pretend?.at ?? NSEvent.mouseLocation }
    static var down: Bool { pretend?.down ?? (NSEvent.pressedMouseButtons & 1 == 1) }
}

/// How a window was divided.
indirect enum Shape: Codable {
    case one(Int)
    case two(Bool, CGFloat, Shape, Shape)
    var ids: [Int] { switch self { case .one(let i): return [i]; case .two(_, _, let a, let b): return a.ids + b.ids } }
    /// The same division without some of the panes. Their neighbors take the room.
    func keeping(_ wanted: (Int) -> Bool) -> Shape? {
        switch self {
        case .one(let i): return wanted(i) ? self : nil
        case .two(let side, let ratio, let a, let b):
            guard let x = a.keeping(wanted) else { return b.keeping(wanted) }
            guard let y = b.keeping(wanted) else { return x }
            return .two(side, ratio, x, y)
        }
    }
}

/// All the windows, and joining and splitting them.
final class Desk {
    static let shared = Desk()
    private(set) var windows: [ChatWindow] = []
    /// The window the user used last. Still right while the Find panel has the keyboard.
    weak var front: ChatWindow?
    /// A test copy: never comes to the front, never takes the keyboard.
    static let hidden = ProcessInfo.processInfo.environment["GHOSTDESK_HOME"] != nil
    var panes: [Pane] { windows.flatMap(\.panes) }
    var chats: [Pane] { panes.filter { $0.kind == .chat } }
    /// Set when an AI or a test starts the app: windows open without taking over the screen.
    var quiet = ProcessInfo.processInfo.environment["GHOSTDESK_QUIET"] == "1" || hidden

    func terminal(input: String? = nil, cwd: String? = nil, id: Int? = nil) -> Pane {
        let start = cwd ?? NSHomeDirectory()
        return Pane(kind: .chat, content: TermView(cwd: start, input: input), title: "", cwd: start, id: id)
    }

    @discardableResult
    func open(_ p: Pane, near: ChatWindow? = nil, tabOf: ChatWindow? = nil, focus: Bool = true) -> ChatWindow {
        let screen = (near?.window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        var f = NSRect(x: 0, y: 0, width: min(860, screen.width * 0.6), height: min(620, screen.height * 0.72))
        if let n = near?.window.frame { // beside it if there is room, otherwise a little lower and to the right
            f.origin = n.maxX + f.width <= screen.maxX ? NSPoint(x: n.maxX + 8, y: n.maxY - f.height)
                : n.minX - f.width >= screen.minX ? NSPoint(x: n.minX - f.width - 8, y: n.maxY - f.height)
                : NSPoint(x: n.minX + 70, y: n.maxY - f.height - 70)
        } else {
            let step = CGFloat(windows.count % 8) * 70
            f.origin = NSPoint(x: screen.minX + 50 + step, y: screen.maxY - f.height - 40 - step * 0.7)
        }
        f.origin.x = min(max(f.minX, screen.minX), screen.maxX - f.width)
        f.origin.y = min(max(f.minY, screen.minY), screen.maxY - f.height)
        // Exactly on top of another one, that one would seem gone.
        for _ in 0..<50 where windows.contains(where: { abs($0.window.frame.minX - f.minX) < 20 && abs($0.window.frame.maxY - f.maxY) < 20 }) {
            f.origin.x = f.maxX + 40 > screen.maxX ? screen.minX + 20 : f.minX + 40
            f.origin.y = f.minY - 30 < screen.minY ? screen.maxY - f.height : f.minY - 30
        }
        let w = ChatWindow(p, frame: f)
        windows.append(w)
        w.window.setFrame(f, display: false)
        if let tabOf { w.tab(after: tabOf) }
        if focus && !quiet { p.focus(); NSApp.activate(ignoringOtherApps: true) }
        else if NSApp.isActive { w.window.orderFront(nil) }
        else { w.window.orderBack(nil) }
        return w
    }

    @discardableResult
    func newChat(run: String? = nil, cwd: String? = nil, tabOf: ChatWindow? = nil) -> Pane {
        let p = terminal(input: run.map { $0 + "\n" }, cwd: cwd)
        open(p, tabOf: tabOf)
        return p
    }

    /// A window divided as `shape` says, from panes in `free` that are in no window yet. Nil when none of them is left.
    @discardableResult
    func place(_ shape: Shape, _ frame: NSRect, focused: Int?, _ free: [Int: Pane]) -> ChatWindow? {
        guard let shape = shape.keeping({ free[$0] != nil }), let first = free[shape.ids[0]] else { return nil }
        let w = open(first, focus: false)
        w.adopt(shape, free)
        // A screen can be unplugged. The user must always be able to reach the title bar.
        let bar = NSRect(x: frame.minX, y: frame.maxY - 28, width: frame.width, height: 28)
        if NSScreen.screens.contains(where: { let r = $0.visibleFrame.intersection(bar); return r.width >= 100 && r.height >= 14 }) {
            w.window.setFrame(frame, display: true)
        } else if let s = NSScreen.screens.first(where: { let r = $0.visibleFrame.intersection(frame); return r.width >= 300 && r.height >= 200 }) {
            w.window.setFrame(frame.intersection(s.visibleFrame), display: true) // it filled the screen, menu bar and all
        }
        w.focused = focused.flatMap { free[$0] } ?? first
        w.focused?.takeKeyboard()
        w.refreshLabels()
        return w
    }

    func drop(_ w: ChatWindow) { windows.removeAll { $0 === w } }

    // MARK: Spread

    /// An even grid of frames, left to right and top to bottom, inside `area`. Pure maths so it is easy to check.
    static func grid(_ area: NSRect, _ count: Int, gap: CGFloat = 8) -> [NSRect] {
        guard count > 0 else { return [] }
        let cols = Int(ceil(sqrt(Double(count)))), rows = (count + cols - 1) / cols
        let w = (area.width - gap * CGFloat(cols - 1)) / CGFloat(cols)
        let h = (area.height - gap * CGFloat(rows - 1)) / CGFloat(rows)
        return (0..<count).map { i in
            NSRect(x: area.minX + CGFloat(i % cols) * (w + gap), y: area.maxY - CGFloat(i / cols + 1) * h - CGFloat(i / cols) * gap, width: w, height: h)
        }
    }

    /// Puts every open window on the current screen in one even grid. They stay separate windows.
    @discardableResult
    func spread() -> Int {
        guard let screen = front?.window.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main else { return 0 }
        let open = windows.filter {
            !$0.window.isMiniaturized && !$0.window.styleMask.contains(.fullScreen) && $0.window.screen === screen
                && ($0.window.tabGroup?.selectedWindow ?? $0.window) === $0.window
        }
        for (w, f) in zip(open, Self.grid(screen.visibleFrame, open.count)) { w.window.setFrame(f, display: true) }
        return open.count
    }

    // MARK: Join and split

    // `focus` is only for the user's own clicks and keys. An AI moving chats must not grab their keyboard.
    func join(_ p: Pane, into w: ChatWindow, focus: Bool = false) {
        guard let source = p.win, source !== w, w.root != nil else { return }
        remember([source, w])
        keepingKeyboard(focus) {
            source.remove(p)
            w.add(p)
            w.makeRoom()
            if focus { p.focus() }
        }
    }

    /// Everything in `from` moves into `to`. Chats keep running the whole time.
    func join(_ from: ChatWindow, into to: ChatWindow) {
        guard from !== to else { return }
        remember([from, to])
        let current = from.focused
        for p in from.panes { from.remove(p); to.add(p) }
        to.makeRoom(animate: !quiet)
        current?.focus()
    }

    private struct Before { let window: ObjectIdentifier, frame: NSRect, shape: Shape, focused: Int? }
    private var before: [Before] = []
    /// Moving windows around is not looking at the chats in them.
    private(set) var joining = false
    /// Several joins that are one thing to them, such as Join All Windows.
    func together(_ work: () -> Void) {
        before = []; joining = true
        work()
        joining = false
    }
    private func remember(_ these: [ChatWindow]) {
        if !joining { before = [] }
        for w in these where !before.contains(where: { $0.window == ObjectIdentifier(w) }) {
            if let s = w.shape() { before.append(Before(window: ObjectIdentifier(w), frame: w.window.frame, shape: s, focused: w.focused?.id)) }
        }
    }
    /// Puts the windows back as they were before the last join. The chats keep running.
    func undoJoin() {
        let last = before
        before = []
        let keyboard = front?.focused
        joining = true
        defer { joining = false; keyboard?.focus() }
        for old in last {
            var free: [Int: Pane] = [:]
            for p in old.shape.ids.compactMap(find) {
                free[p.id] = p
                if let w = p.win { w.remove(p) }
            }
            place(old.shape, old.frame, focused: old.focused, free)
        }
    }

    func popOut(_ p: Pane, at point: NSPoint? = nil, focus: Bool = false) {
        guard let w = p.win, w.panes.count > 1 else { return }
        keepingKeyboard(focus) {
            w.remove(p)
            let n = open(p, near: w, focus: focus)
            if let point, let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? n.window.screen {
                let s = screen.visibleFrame
                var f = n.window.frame
                f.size = NSSize(width: min(s.width, f.width), height: min(s.height, f.height))
                f.origin.x = min(max(s.minX, point.x - 120), s.maxX - f.width)
                f.origin.y = min(max(s.minY, point.y + 14 - f.height), s.maxY - f.height)
                n.window.setFrame(f, display: true)
            }
        }
    }

    /// The chat the user is typing in. Every window remembers one, so only the window with the keyboard counts.
    /// Nil while the user is in another app, in Find or in a question.
    var keyboard: Pane? {
        guard let w = windows.first(where: \.isKey), let v = w.window.firstResponder as? NSView else { return nil }
        return w.panes.first { v.isDescendant(of: $0.box) }
    }
    static func inView(_ w: NSWindow) -> Bool {
        w.isVisible && w.isOnActiveSpace && (w.tabGroup?.selectedWindow ?? w) === w
    }
    /// For what an AI asks. The chat the user is typing in keeps the keyboard, even if that chat itself moves to another window.
    /// No window comes forward, and nothing happens while the user is typing anywhere else.
    func keepingKeyboard(_ focus: Bool = false, _ work: () -> Void) {
        guard !focus, let had = keyboard, var place = had.win?.window.firstResponder as? NSView else { work(); return }
        // A search box has a stand-in while the user types in it.
        if let t = place as? NSTextView, t.isFieldEditor, let box = t.delegate as? NSView { place = box }
        let was = joining
        joining = true // a chat the keyboard passes on the way has not been seen
        work()
        joining = was
        let now = keyboard
        if now === had { return }
        if let w = had.win, Self.inView(w.window) {
            w.window.makeFirstResponder(place)
            if !w.isKey { if Self.hidden { SelfTest.front(w) } else { w.window.makeKey() } }
        } else if let now { // their chat is gone or out of sight, and their next Return must not answer a question in this one
            front = now.win
            if Scan.shared.isAsking(now) { now.win?.window.makeFirstResponder(nil) } else { now.didFocus() }
        }
    }

    /// Frontmost window under the mouse.
    func windowUnder(_ p: NSPoint, except: ChatWindow?) -> ChatWindow? {
        let n = Self.hidden // a test copy sits behind everything, so only its own windows count
            ? NSApp.orderedWindows.first { $0.isVisible && $0.frame.contains(p) }?.windowNumber ?? 0
            : NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
        guard let w = windows.first(where: { $0.window.windowNumber == n }), w !== except else { return nil }
        return w
    }

    private weak var glowing: ChatWindow?
    func glow(_ w: ChatWindow?) {
        guard glowing !== w else { return }
        glowing?.glow(false); w?.glow(true); glowing = w
    }

    /// "Stacked" means the title bars line up: they join at once. Anywhere else over a window, the user holds still for a moment.
    /// Passing over one, or a quick drop, does nothing, so the user can still pile windows up.
    static func stacked(_ a: NSRect, on b: NSRect) -> Bool {
        abs(a.maxY - b.maxY) < 26 && abs(a.minX - b.minX) < 90
    }

    private(set) var watch: Timer?
    private weak var mover: ChatWindow?
    private var rest: (at: NSPoint, since: Date) = (.zero, .distantPast)
    static let hold: TimeInterval = 0.5
    /// What the mouse is resting on underneath the window the user is dragging. Moving on lets go of it.
    private func held(under w: ChatWindow) -> ChatWindow? {
        let p = Mouse.at, now = Date(), waited = now.timeIntervalSince(rest.since) >= Self.hold
        // Once it glows a shaky hand is fine, but a real move means the user changed their mind.
        if hypot(p.x - rest.at.x, p.y - rest.at.y) > (waited ? 30 : 8) { rest = (p, now); return nil }
        guard waited else { return nil }
        let n = Self.hidden ? NSApp.orderedWindows.first { $0 !== w.window && $0.isVisible && $0.frame.contains(p) }?.windowNumber ?? 0
            : NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: w.window.windowNumber)
        return windows.first { $0 !== w && $0.window.windowNumber == n && !$0.window.styleMask.contains(.fullScreen) }
    }
    func moved(_ w: ChatWindow) {
        // Only a real mouse drag of the title bar counts, not resizing or code moving a window.
        guard Mouse.down, watch == nil, !w.window.inLiveResize else { return }
        let f = w.window.frame
        guard NSRect(x: f.minX - 40, y: f.maxY - 90, width: f.width + 80, height: 130).contains(Mouse.at) else { return }
        mover = w
        rest = (Mouse.at, Date())
        let t = Timer(timeInterval: 0.03, repeats: true) { [weak self] _ in self?.follow() }
        RunLoop.main.add(t, forMode: .common)
        watch = t
    }
    private func follow() {
        guard let w = mover else { watch?.invalidate(); watch = nil; glow(nil); return }
        let f = w.window.frame
        let order = NSApp.orderedWindows
        let resting = held(under: w)
        let hit = w.window.tabGroup.map { $0.windows.count > 1 } == true ? nil : order.lazy
            .compactMap { o in self.windows.first { $0.window === o } }
            .first { $0 !== w && $0.window.isVisible && $0.window.isOnActiveSpace && !$0.window.styleMask.contains(.fullScreen) && Self.stacked(f, on: $0.window.frame) } ?? resting
        if Mouse.down { glow(hit); return }
        watch?.invalidate(); watch = nil; glow(nil); mover = nil
        if let hit { join(w, into: hit) }
    }

    // MARK: Attention

    func nextWaiting() {
        func asks(_ p: Pane) -> Bool { p.status == "needs you" || p.pinged }
        let waiting = chats.filter(asks) + chats.filter { $0.unseen && !asks($0) }
        guard !waiting.isEmpty else { Finder.shared.open(); return }
        let current = waiting.firstIndex { $0 === front?.focused } ?? -1
        waiting[(current + 1) % waiting.count].focus()
    }

    func ping(_ p: Pane, said: String? = nil) {
        p.said = said
        if !p.isWatched { p.pinged = true }
        badge()
    }
    func badge() {
        let n = panes.filter { $0.status == "needs you" }.count
        NSApp.dockTile.badgeLabel = n > 0 ? String(n) : nil
    }
    func find(_ id: Int) -> Pane? { panes.first { $0.id == id } }
}
