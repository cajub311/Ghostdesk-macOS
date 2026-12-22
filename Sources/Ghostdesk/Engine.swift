import AppKit
import GhosttyKit

/// The one Ghostty engine instance. Reads the user's normal ~/.config/ghostty/config.
final class Engine {
    static let shared = Engine()
    private(set) var app: ghostty_app_t!
    private var config: ghostty_config_t?
    private var reloadQueued = false
    /// A test copy has its own clipboard, so checking copy and paste never touches the user's.
    static let clipboard = Desk.hidden ? NSPasteboard(name: .init("ghostdesk-test-\(getpid())")) : NSPasteboard.general
    /// The color a chat starts with, before a program changes it.
    var background: NSColor {
        var c = ghostty_config_color_s()
        guard let config, ghostty_config_get(config, &c, "background", 10) else { return NSColor(white: 0.1, alpha: 1) }
        return NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }

    /// Live terminals by address. Engine callbacks carry a raw pointer, so every
    /// callback looks the view up here instead of trusting that it still exists.
    var views: [Int: TermView] = [:]

    private init() {
        guard ghostty_init(UInt(CommandLine.argc), CommandLine.unsafeArgv) == 0 else {
            fatalError("Ghostty engine failed to start")
        }
        config = Self.loadConfig()
        var runtime = ghostty_runtime_config_s(
            userdata: nil,
            supports_selection_clipboard: false,
            wakeup_cb: { _ in DispatchQueue.main.async { ghostty_app_tick(Engine.shared.app) } },
            action_cb: { _, target, action in Engine.handle(target, action) },
            read_clipboard_cb: { user, _, state in
                guard let text = TermView.text(from: Engine.clipboard) else { return false }
                Engine.view(user) { v in
                    guard let s = v.surface else { return }
                    ghostty_surface_complete_clipboard_request(s, text, state, false)
                }
                return true
            },
            confirm_read_clipboard_cb: { user, text, state, request in
                let text = text.map { String(cString: $0) } ?? ""
                Engine.view(user) { v in v.confirmClipboard(text, state, request) }
            },
            write_clipboard_cb: { user, kind, items, count, confirm in
                guard kind == GHOSTTY_CLIPBOARD_STANDARD, let items else { return }
                let all = UnsafeBufferPointer(start: items, count: count)
                let plain = all.first { $0.mime.map { String(cString: $0) } == "text/plain" } ?? all.first
                guard let data = plain?.data else { return }
                let text = String(cString: data)
                if confirm { Engine.view(user) { $0.askToWriteClipboard(text) } }
                else { DispatchQueue.main.async { Engine.copy(text) } }
            },
            close_surface_cb: { user, _ in Engine.requestClose(user, checkExit: true) { [$0] } },
            tmux_control_cb: nil)
        app = ghostty_app_new(&runtime, config)
        guard app != nil else { fatalError("Ghostty engine could not create an app") }
        // Seed dark mode, then re-apply, or the first terminal rebuilds its config and loses its environment.
        ghostty_app_set_color_scheme(app, GHOSTTY_COLOR_SCHEME_DARK)
        ghostty_app_update_config(app, config)
        NotificationCenter.default.addObserver(
            forName: NSTextInputContext.keyboardSelectionDidChangeNotification, object: nil, queue: .main
        ) { _ in ghostty_app_keyboard_changed(Engine.shared.app) }
    }

    private static func loadConfig() -> ghostty_config_t? {
        let c = ghostty_config_new()
        if !Desk.hidden {
            ghostty_config_load_default_files(c)
            ghostty_config_load_recursive_files(c)
        }
        // Ours go last. Inline images are off: this engine lacks Ghostty 1.4.0's fixes for them (GHSA-mhff-mv4q-fp63).
        var ours = "image-storage-limit = 0\n"
        // Each chat's shell runs under a holder that outlives the app.
        if Keep.on, let me = Bundle.main.executablePath, !me.contains("'") { ours += "command = '\(me)' --attach\n" }
        if Desk.hidden {
            // Input checks use a fixed profile, independent of the machine running them.
            ours += "window-padding-x = 0\nwindow-padding-y = 0\nwindow-padding-balance = false\n"
            ours += "copy-on-select = clipboard\nlink-previews = true\n"
            ours += "macos-option-as-alt = left\nkeybind = ctrl+n=new_window\n"
            ours += "keybind = ctrl+m=esc:m\nkeybind = cmd+enter=esc:m\n"
            if !Keep.on { ours += "command = /bin/zsh\n" }
        }
        let file = WebPane.support.appendingPathComponent("engine.conf").path
        // On a full disk the one from last time still counts. Without it a kept chat would open as an empty new shell.
        try? ours.write(toFile: file, atomically: true, encoding: .utf8)
        if FileManager.default.fileExists(atPath: file) { ghostty_config_load_file(c, file) }
        ghostty_config_finalize(c)
        return c
    }

    func reload() {
        guard !reloadQueued else { return }
        reloadQueued = true
        DispatchQueue.main.async { [self] in
            reloadQueued = false
            let next = Self.loadConfig()
            ghostty_app_update_config(app, next)
            if let old = config { ghostty_config_free(old) }
            config = next
        }
    }

    private static func view(_ user: UnsafeMutableRawPointer?, _ work: @escaping (TermView) -> Void) {
        let key = Int(bitPattern: user)
        DispatchQueue.main.async { if let v = Engine.shared.views[key] { work(v) } }
    }

    static func copy(_ text: String) {
        clipboard.clearContents()
        clipboard.setString(text, forType: .string)
    }

    /// Engine shortcuts must ask the same question as the window's close button.
    private static func requestClose(_ user: UnsafeMutableRawPointer?, checkExit: Bool = false, _ targets: @escaping (Pane) -> [Pane]) {
        view(user) { v in
            // Never run an alert inside a main-queue block. Like Quit, let other chats keep updating.
            RunLoop.main.perform(inModes: [.common]) { [weak v] in
                guard let pane = v?.pane, pane.win != nil else { return }
                if checkExit, let term = pane.term, let surface = term.surface, ghostty_surface_process_exited(surface) {
                    if !term.reattach() { pane.close() }
                    return
                }
                let panes = targets(pane)
                if ChatWindow.mayClose(panes) { panes.forEach { $0.close() } }
            }
        }
    }

    private static func handle(_ target: ghostty_target_s, _ action: ghostty_action_s) -> Bool {
        let a = action.action
        // App-wide actions
        switch action.tag {
        case GHOSTTY_ACTION_RELOAD_CONFIG: DispatchQueue.main.async { shared.reload() }; return true
        case GHOSTTY_ACTION_QUIT:
            // Not from the main queue: the "Quit?" question would freeze every chat while it is up.
            RunLoop.main.perform(inModes: [.common]) { NSApp.terminate(nil) }
            return true
        case GHOSTTY_ACTION_OPEN_CONFIG:
            DispatchQueue.main.async {
                NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/.config/ghostty/config"))
            }
            return true
        default: break
        }
        guard target.tag == GHOSTTY_TARGET_SURFACE, let s = target.target.surface else { return false }
        let user = ghostty_surface_userdata(s)
        func on(_ work: @escaping (TermView) -> Void) -> Bool { view(user, work); return true }

        switch action.tag {
        case GHOSTTY_ACTION_RENDER: return on { $0.draw() }
        case GHOSTTY_ACTION_SET_TITLE, GHOSTTY_ACTION_SET_TAB_TITLE:
            guard let c = (action.tag == GHOSTTY_ACTION_SET_TITLE ? a.set_title : a.set_tab_title).title else { return true }
            let t = String(cString: c)
            return on { $0.pane?.title = t; $0.pane?.win?.refreshLabels() }
        case GHOSTTY_ACTION_PWD:
            guard let c = a.pwd.pwd else { return true }
            let p = String(cString: c)
            return on { $0.pane?.cwd = p }
        case GHOSTTY_ACTION_COLOR_CHANGE:
            let c = a.color_change
            guard c.kind == GHOSTTY_ACTION_COLOR_KIND_BACKGROUND else { return true }
            let color = NSColor(srgbRed: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
            return on { $0.pane?.color = color; $0.pane?.win?.refreshLabels() }
        case GHOSTTY_ACTION_NEW_WINDOW: return on { _ in Desk.shared.newChat() }
        case GHOSTTY_ACTION_NEW_TAB: return on { v in Desk.shared.newChat(tabOf: v.pane?.win) }
        case GHOSTTY_ACTION_NEW_SPLIT:
            let d = a.new_split
            return on { v in
                guard let p = v.pane else { return }
                let q = Desk.shared.terminal(cwd: p.cwd) // like Ghostty, a split stays in the same folder
                p.win?.add(q, beside: p,
                           sideBySide: d == GHOSTTY_SPLIT_DIRECTION_RIGHT || d == GHOSTTY_SPLIT_DIRECTION_LEFT,
                           before: d == GHOSTTY_SPLIT_DIRECTION_LEFT || d == GHOSTTY_SPLIT_DIRECTION_UP)
                q.focus()
            }
        case GHOSTTY_ACTION_GOTO_SPLIT:
            let d = a.goto_split
            return on { v in v.pane?.win?.focusNeighbor(of: v.pane!, d) }
        case GHOSTTY_ACTION_TOGGLE_SPLIT_ZOOM: return on { v in v.pane?.win?.toggleZoom(v.pane!) }
        case GHOSTTY_ACTION_EQUALIZE_SPLITS: return on { $0.pane?.win?.equalize() }
        case GHOSTTY_ACTION_RESIZE_SPLIT:
            let r = a.resize_split
            return on { v in v.pane?.win?.nudge(v.pane!, r.direction, CGFloat(r.amount)) }
        case GHOSTTY_ACTION_GOTO_TAB:
            let n = Int(a.goto_tab.rawValue)
            return on { $0.pane?.win?.gotoTab(n) }
        case GHOSTTY_ACTION_CLOSE_WINDOW:
            requestClose(user) { $0.win?.panes ?? [] }
            return true
        case GHOSTTY_ACTION_CLOSE_TAB:
            let mode = a.close_tab_mode
            requestClose(user) { p in
                guard let w = p.win else { return [] }
                if mode == GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS { return [p] } // the other chats in a joined window stay
                guard let tabs = w.window.tabGroup?.windows, let i = tabs.firstIndex(of: w.window) else { return [] }
                let targets: [NSWindow]
                switch mode {
                case GHOSTTY_ACTION_CLOSE_TAB_MODE_OTHER: targets = tabs.filter { $0 !== w.window }
                case GHOSTTY_ACTION_CLOSE_TAB_MODE_RIGHT: targets = Array(tabs.dropFirst(i + 1))
                default: return []
                }
                return Desk.shared.windows.filter { targets.contains($0.window) }.flatMap(\.panes)
            }
            return true
        case GHOSTTY_ACTION_TOGGLE_FULLSCREEN: return on { $0.window?.toggleFullScreen(nil) }
        case GHOSTTY_ACTION_TOGGLE_MAXIMIZE: return on { $0.window?.zoom(nil) }
        case GHOSTTY_ACTION_OPEN_URL:
            guard let p = a.open_url.url else { return false }
            let raw = String(decoding: UnsafeRawBufferPointer(start: p, count: Int(a.open_url.len)), as: UTF8.self)
            return on { $0.open(raw) }
        case GHOSTTY_ACTION_MOUSE_SHAPE:
            let shape = a.mouse_shape
            return on { $0.setCursor(shape) }
        case GHOSTTY_ACTION_MOUSE_OVER_LINK:
            let link = a.mouse_over_link
            let text = link.url.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: min(link.len, 4096)), as: UTF8.self) }
            return on { $0.preview(link: text) }
        case GHOSTTY_ACTION_MOUSE_VISIBILITY:
            let hide = a.mouse_visibility == GHOSTTY_MOUSE_HIDDEN
            return on { _ in NSCursor.setHiddenUntilMouseMoves(hide) }
        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            let n = a.desktop_notification
            let said = [n.title, n.body].compactMap { $0.map { String(cString: $0) } }.filter { !$0.isEmpty }.joined(separator: ": ")
            return on { v in if let p = v.pane { Desk.shared.ping(p, said: said.isEmpty ? nil : Scan.short(said, 200)) } }
        case GHOSTTY_ACTION_RING_BELL:
            return on { v in if let p = v.pane { Desk.shared.ping(p) } }
        case GHOSTTY_ACTION_START_SEARCH: return on { $0.pane?.showSearch() }
        case GHOSTTY_ACTION_END_SEARCH: return on { $0.pane?.hideSearch() }
        default: return false
        }
    }
}

func ghosttyFocus(_ on: Bool) { ghostty_app_set_focus(Engine.shared.app, on) }
