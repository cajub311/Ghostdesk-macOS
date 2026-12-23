import AppKit

/// Where every window was and how it was divided, so chats that kept running come back the way the user left them.
enum Layout {
    private struct Window: Codable { var frame: NSRect, shape: Shape, focused: Int?, tabs: Int, selected: Bool }
    /// A canvas, browser or code view. It starts again with the same page or folder. Sign-ins are not kept.
    private struct Extra: Codable { var id: Int, kind: String, cwd: String, address: String?, opener: String? }
    private struct Saved: Codable {
        var windows: [Window], extras: [Extra], openers: [Int: String]
        /// Chats that finished while the user was not looking, and ones still at it. An older version did not save these.
        var unseen: [Int]?, working: [Int]?
    }

    private static let file = WebPane.support.appendingPathComponent("layout.json").path
    private static var last: Data?
    private static var ready = false // nothing is saved before the old layout has been read

    static func save() {
        guard Keep.on, ready else { return }
        let front = NSApp.orderedWindows
        func depth(_ w: ChatWindow) -> Int { front.firstIndex(of: w.window.tabGroup?.selectedWindow ?? w.window) ?? .max }
        var windows: [Window] = [], groups: [ObjectIdentifier: Int] = [:]
        // Front to back, with the tabs of one window side by side and in order.
        let order = Desk.shared.windows.enumerated().sorted { a, b in
            let x = depth(a.element), y = depth(b.element)
            if x != y { return x < y }
            func tab(_ w: ChatWindow) -> Int { w.window.tabGroup?.windows.firstIndex(of: w.window) ?? 0 }
            return (tab(a.element), a.offset) < (tab(b.element), b.offset)
        }.map(\.element)
        for w in order {
            guard let shape = w.shape()?.keeping({ Desk.shared.find($0)?.isAddon == false }) else { continue }
            let key = w.window.tabGroup.map(ObjectIdentifier.init) ?? ObjectIdentifier(w)
            let group = groups[key] ?? groups.count
            groups[key] = group
            windows.append(Window(frame: w.window.frame, shape: shape, focused: w.focused?.id, tabs: group,
                                  selected: w.window.tabGroup?.selectedWindow === w.window))
        }
        let panes = Desk.shared.panes.filter { !$0.isAddon }
        let extras = panes.filter { $0.kind != .chat }.map {
            Extra(id: $0.id, kind: $0.kind.rawValue, cwd: $0.cwd, address: $0.kind == .browser ? $0.web?.view.url?.absoluteString : nil, opener: $0.opener)
        }
        let openers = panes.filter { $0.kind == .chat }.reduce(into: [:]) { $0[$1.id] = $1.opener }
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        let saved = Saved(windows: windows, extras: extras, openers: openers, unseen: panes.filter(\.unseen).map(\.id),
                          working: panes.filter(\.isBusy).map(\.id))
        guard let data = try? coder.encode(saved), data != last else { return }
        // Web addresses can be private.
        if FileManager.default.createFile(atPath: file + ".new", contents: data, attributes: [.posixPermissions: 0o600]),
           rename(file + ".new", file) == 0 { last = data }
    }

    /// Opens windows for chats that kept running. Ones the saved layout does not know get a window of their own.
    static func restore(_ chats: [Pane]) {
        defer { ready = true }
        guard !chats.isEmpty else { return }
        var free = Dictionary(uniqueKeysWithValues: chats.map { ($0.id, $0) })
        var opened: [ChatWindow] = []
        if let data = FileManager.default.contents(atPath: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            // A chat that has ended gives up its number, so nothing may still belong to it.
            func still(_ opener: String?) -> String? { opener.flatMap { Int($0) == nil || free[Int($0)!] != nil ? $0 : nil } }
            for (id, opener) in saved.openers { free[id]?.opener = still(opener) }
            for id in saved.unseen ?? [] { free[id]?.unseen = true }
            for id in saved.working ?? [] { free[id]?.status = "working" } // so finishing while the app was closed counts too
            for x in saved.extras where free[x.id] == nil {
                guard let kind = Pane.Kind(rawValue: x.kind), kind != .chat else { continue }
                let p = WebPane.make(kind, cwd: x.cwd, owner: still(x.opener))
                p.opener = still(x.opener)
                if let a = x.address, a != "about:blank" { p.web?.go(a) }
                free[x.id] = p
            }
            var tabs: [Int: ChatWindow] = [:]
            for s in saved.windows {
                guard let w = Desk.shared.place(s.shape, s.frame, focused: s.focused, free) else { continue }
                opened.append(w)
                if let host = tabs[s.tabs] { w.tab(after: host) }
                tabs[s.tabs] = w
            }
            for (s, w) in zip(saved.windows.filter { !$0.shape.ids.allSatisfy { free[$0] == nil } }, opened) where s.selected {
                w.window.tabGroup?.selectedWindow = w.window
            }
        }
        for p in chats where p.win == nil { opened.append(Desk.shared.open(p, focus: false)) }
        // The front one first, each next one behind it. Never in front of what the user is doing.
        for w in opened where (w.window.tabGroup?.selectedWindow ?? w.window) === w.window { w.window.orderBack(nil) }
        // Of a window with tabs that is the chosen tab, not the first one.
        let first = opened.first.map { w in opened.first { $0.window === w.window.tabGroup?.selectedWindow } ?? w }
        Desk.shared.front = first
        if !Desk.shared.quiet { first?.focused?.focus(); NSApp.activate(ignoringOtherApps: true) }
    }
}
