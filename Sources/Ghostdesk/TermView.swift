import AppKit
import UniformTypeIdentifiers
import CoreImage
import GhosttyKit
import IOSurface

/// A link preview must never intercept the click intended for the terminal.
private final class LinkHint: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One real Ghostty terminal. Key handling follows Ghostty's own Mac app
/// (MIT) and kooky's port of it (MIT); see NOTICE.md.
final class TermView: NSView, NSTextInputClient {
    weak var pane: Pane?
    private(set) var surface: ghostty_surface_t?
    private let command: String?
    private let input: String?
    private let cwd: String
    private var marked = ""
    private var typed: [String]?
    var draft = Draft()
    private var byGdesk = false // a key that gdesk presses, not the user
    private var cursor = NSCursor.iBeam
    private var hint: LinkHint?
    var linkPreview: String? { hint?.stringValue }

    /// `input` is typed into the shell once it starts, e.g. "claude\n".
    init(cwd: String?, input: String?, command: String? = nil) {
        self.cwd = cwd ?? NSHomeDirectory()
        self.input = input
        self.command = command
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        wantsLayer = true
        registerForDraggedTypes([.fileURL, .string])
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Lifecycle

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        if surface == nil { start(window) }
        screenChanged()
        syncFocus()
        resize()
    }

    func screenChanged() {
        if let surface, let n = window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 {
            ghostty_surface_set_display_id(surface, n)
        }
    }

    private func start(_ window: NSWindow, again: Bool = false) {
        let me = Unmanaged.passUnretained(self).toOpaque()
        Engine.shared.views[Int(bitPattern: me)] = self
        var c = ghostty_surface_config_new()
        c.platform_tag = GHOSTTY_PLATFORM_MACOS
        c.platform.macos.nsview = me
        c.userdata = me
        c.scale_factor = window.backingScaleFactor
        // strdup'd strings live until the engine has copied them.
        var held: [UnsafeMutablePointer<CChar>] = []
        func hold(_ s: String) -> UnsafePointer<CChar> { let p = strdup(s)!; held.append(p); return UnsafePointer(p) }
        defer { held.forEach { free($0) } }
        c.working_directory = hold(cwd)
        if let command { c.command = hold(command) }
        if let input, !again { c.initial_input = hold(input) }
        var env = [ghostty_env_var_s(key: hold("DESK_PANE"), value: hold(String(pane?.id ?? 0)))]
        env.withUnsafeMutableBufferPointer { b in
            c.env_vars = b.baseAddress
            c.env_var_count = b.count
            surface = ghostty_surface_new(Engine.shared.app, &c)
        }
        if let surface { ghostty_surface_set_color_scheme(surface, GHOSTTY_COLOR_SCHEME_DARK) }
    }

    func shutdown() {
        guard let s = surface else { return }
        surface = nil
        Engine.shared.views[Int(bitPattern: Unmanaged.passUnretained(self).toOpaque())] = nil
        // Free after this event finishes: the engine may be the caller. `self` stays alive until then.
        DispatchQueue.main.async { ghostty_surface_free(s); withExtendedLifetime(self) {} }
    }

    private var lost: [Date] = []
    private var reattaching = false
    /// The relay in this window ended but the chat did not, so the window gets a new relay. False when the chat is over.
    func reattach() -> Bool {
        guard surface != nil, let id = pane?.id, Keep.answers(id) else { return false }
        if reattaching { return true }
        reattaching = true
        lost = lost.filter { Date().timeIntervalSince($0) < 20 } + [Date()]
        NSLog("Ghostdesk: chat %d lost its relay, connecting it again", id)
        DispatchQueue.main.asyncAfter(deadline: .now() + (lost.count > 3 ? 5 : 0.1)) { [weak self] in
            guard let self else { return }
            reattaching = false
            guard surface != nil, let window else { return }
            guard Keep.answers(id) else { pane?.close(); return }
            shutdown()
            start(window, again: true)
            screenChanged(); syncFocus(); resize()
        }
        return true
    }

    func draw() {
        guard let surface, !isHiddenOrHasHiddenAncestor else { return }
        ghostty_surface_draw(surface)
    }

    // MARK: Size

    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); resize() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); resize() }
    override func viewDidHide() { super.viewDidHide(); if let surface { ghostty_surface_set_occlusion(surface, false) } }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        if let surface { ghostty_surface_set_occlusion(surface, true); ghostty_surface_refresh(surface) }
    }

    private func resize() {
        guard let surface, let window, bounds.width > 1, bounds.height > 1 else { return }
        if hint != nil { placeHint() }
        let k = window.backingScaleFactor
        layer?.contentsScale = k
        ghostty_surface_set_content_scale(surface, k, k)
        ghostty_surface_set_size(surface, UInt32(bounds.width * k), UInt32(bounds.height * k))
    }

    /// The size of one letter.
    var cell: NSSize? {
        guard let surface, let k = window?.backingScaleFactor else { return nil }
        let s = ghostty_surface_size(surface)
        return s.cell_width_px == 0 ? nil : NSSize(width: CGFloat(s.cell_width_px) / k, height: CGFloat(s.cell_height_px) / k)
    }

    // MARK: Reading by other Mac tools: VoiceOver, read aloud, copy all

    private var shared = (text: "", at: Date.distantPast)
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textArea }
    override func accessibilityLabel() -> String? { pane?.name }
    override func accessibilityIdentifier() -> String { pane.map { "chat-\($0.id)" } ?? "" }
    override func accessibilityValue() -> Any? {
        // Tools ask several times in a row, and a long chat takes a moment to collect.
        if Date().timeIntervalSince(shared.at) > 0.5 { shared = (text(scrollback: true), Date()) }
        return shared.text
    }
    /// They can read and focus a chat, not change it. Text set this way would vanish without reaching the program.
    override func isAccessibilitySelectorAllowed(_ s: Selector) -> Bool {
        let name = NSStringFromSelector(s)
        return (!name.hasPrefix("setAccessibility") || name == "setAccessibilityFocused:") && super.isAccessibilitySelectorAllowed(s)
    }

    // MARK: Focus

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if event == nil || event?.type == .leftMouseDown { window?.makeFirstResponder(self) }
        return false
    }

    override func becomeFirstResponder() -> Bool {
        syncFocus(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        syncFocus(false)
        return true
    }

    /// Programs can ask whether they are being looked at, so only the pane in the key window counts.
    func syncFocus(_ first: Bool? = nil) {
        guard let surface else { return }
        ghostty_surface_set_focus(surface, pane?.win?.isKey == true && (first ?? (window?.firstResponder === self)))
    }

    // MARK: Things AIs do

    var foregroundPid: Int { surface.map { Int(ghostty_surface_foreground_pid($0)) } ?? 0 }

    var selection: String {
        guard let surface else { return "" }
        var out = ghostty_text_s()
        guard ghostty_surface_read_selection(surface, &out) else { return "" }
        defer { ghostty_surface_free_text(surface, &out) }
        guard let p = out.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: Int(out.text_len)), as: UTF8.self)
    }

    var tty: String {
        guard let surface else { return "" }
        // A kept chat's programs are on the holder's terminal, not the one in the window.
        if Keep.on, let id = pane?.id, let held = Keep.info(id)?.tty { return held }
        let s = ghostty_surface_tty_name(surface)
        defer { ghostty_string_free(s) }
        guard let p = s.ptr else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: Int(s.len)), as: UTF8.self)
    }

    func paste(_ text: String) {
        guard let surface else { return }
        text.withCString { ghostty_surface_text(surface, $0, UInt(strlen($0))) }
    }

    func text(scrollback: Bool) -> String { text(scrollback ? GHOSTTY_POINT_SCREEN : GHOSTTY_POINT_VIEWPORT) }
    /// What the program is showing now, even while the user is scrolled up reading something older.
    var live: String { text(GHOSTTY_POINT_ACTIVE) }
    private func text(_ tag: ghostty_point_tag_e) -> String {
        guard let surface else { return "" }
        let sel = ghostty_selection_s(
            top_left: ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_TOP_LEFT, x: 0, y: 0),
            bottom_right: ghostty_point_s(tag: tag, coord: GHOSTTY_POINT_COORD_BOTTOM_RIGHT, x: 0, y: 0),
            rectangle: false)
        var out = ghostty_text_s()
        guard ghostty_surface_read_text(surface, sel, &out) else { return "" }
        defer { ghostty_surface_free_text(surface, &out) }
        guard let p = out.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: p, count: Int(out.text_len)), as: UTF8.self)
    }

    static let keyCodes: [String: (UInt16, String)] = [
        "enter": (36, "\r"), "return": (36, "\r"), "tab": (48, "\t"), "escape": (53, "\u{1b}"), "esc": (53, "\u{1b}"),
        "backspace": (51, "\u{7f}"), "space": (49, " "), "up": (126, "\u{F700}"), "down": (125, "\u{F701}"),
        "delete": (117, "\u{F728}"), "home": (115, "\u{F729}"), "end": (119, "\u{F72B}"),
        "pageup": (116, "\u{F72C}"), "pagedown": (121, "\u{F72D}"),
        "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "a": (0, "a"), "b": (11, "b"), "c": (8, "c"),
        "d": (2, "d"), "e": (14, "e"), "k": (40, "k"), "l": (37, "l"), "n": (45, "n"), "o": (31, "o"), "p": (35, "p"),
        "r": (15, "r"), "t": (17, "t"), "f": (3, "f"), "g": (5, "g"), "h": (4, "h"), "i": (34, "i"), "j": (38, "j"), "m": (46, "m"), "q": (12, "q"),
        "s": (1, "s"), "x": (7, "x"), "u": (32, "u"), "v": (9, "v"), "w": (13, "w"), "y": (16, "y"), "z": (6, "z"),
        "1": (18, "1"), "2": (19, "2"), "3": (20, "3"), "4": (21, "4"), "5": (23, "5"),
        "6": (22, "6"), "7": (26, "7"), "8": (28, "8"), "9": (25, "9"), "0": (29, "0"), "/": (44, "/"),
    ]

    /// Presses a key such as "enter" or "ctrl+c" through the same path as the real keyboard.
    func press(_ spec: String) -> Bool {
        var parts = spec.lowercased().components(separatedBy: "+")
        guard let name = parts.popLast(), let (code, plain) = Self.keyCodes[name] else { return false }
        var flags: NSEvent.ModifierFlags = []
        for m in parts {
            switch m {
            case "ctrl", "control": flags.insert(.control)
            case "shift": flags.insert(.shift)
            case "opt", "option", "alt": flags.insert(.option)
            case "cmd", "command": flags.insert(.command)
            default: return false
            }
        }
        var chars = plain
        if flags.contains(.shift) {
            if let n = Int(plain) { chars = String(Array(")!@#$%^&*(")[n]) }
            else { chars = plain.uppercased() }
        }
        if flags.contains(.control), let u = plain.unicodeScalars.first, (97...122).contains(u.value) {
            chars = String(UnicodeScalar(UInt8(u.value - 96)))
        }
        if let u = plain.unicodeScalars.first, (0xF700...0xF72D).contains(u.value) { flags.insert(.function) }
        guard let e = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window?.windowNumber ?? 0, context: nil, characters: chars,
            charactersIgnoringModifiers: plain, isARepeat: false, keyCode: code) else { return false }
        byGdesk = true
        defer { byGdesk = false }
        if !flags.contains(.command) || !performKeyEquivalent(with: e) { keyDown(with: e) }
        send(key(e, GHOSTTY_ACTION_RELEASE), nil)
        return true
    }

    /// The picture currently on this terminal, taken straight from the renderer (no screen-recording permission).
    func png() -> Data? {
        func find(_ l: CALayer?) -> IOSurface? {
            guard let l else { return nil }
            if let c = l.contents, CFGetTypeID(c as CFTypeRef) == IOSurfaceGetTypeID() { return (c as! IOSurface) }
            return l.sublayers?.lazy.compactMap(find).first
        }
        guard let s = find(layer) else { return nil }
        let img = CIImage(ioSurface: unsafeBitCast(s, to: IOSurfaceRef.self))
        guard let cg = CIContext().createCGImage(img, from: img.extent) else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    func action(_ name: String) {
        guard let surface else { return }
        _ = name.withCString { ghostty_surface_binding_action(surface, $0, UInt(strlen($0))) }
    }

    @objc func copy(_ sender: Any?) { action("copy_to_clipboard") }
    @objc func paste(_ sender: Any?) { if !byGdesk { draft.add(Engine.clipboard.string(forType: .string) ?? " ") }; action("paste_from_clipboard") }
    @objc override func selectAll(_ sender: Any?) { action("select_all") }

    /// Called only when Ghostty requests permission for a program's clipboard write.
    func askToWriteClipboard(_ text: String) {
        ask("Let this program replace your clipboard?", text, "Allow") { [weak self] in
            guard self?.surface != nil else { return }
            Engine.copy(text)
        }
    }

    func confirmClipboard(_ text: String, _ state: UnsafeMutableRawPointer?, _ request: ghostty_clipboard_request_e) {
        guard let surface else { return }
        let alert = NSAlert()
        alert.messageText = request == GHOSTTY_CLIPBOARD_REQUEST_PASTE
            ? "Paste this? It could run commands." : "Let this program read your clipboard?"
        alert.informativeText = String(text.prefix(600))
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")
        // A sheet, so the other chats keep running. This chat may end while it is up.
        guard let window else { ghostty_surface_complete_clipboard_request(surface, "", state, true); return }
        alert.beginSheetModal(for: window) { [weak self] r in
            guard let s = self?.surface else { return }
            ghostty_surface_complete_clipboard_request(s, r == .alertFirstButtonReturn ? text : "", state, true)
        }
    }

    func open(_ raw: String) {
        // "notes.txt:12:3" is a file with a line number, not a web address.
        guard !raw.isEmpty, !raw.utf8.contains(0) else { return }
        let url = URL(string: raw)
        // Decode file URLs before looking for :line:column. Keep a literal filename
        // containing a colon or "#L" ahead of the equivalent citation.
        let path = url.flatMap { $0.isFileURL ? $0.path : nil } ?? raw
        if !path.isEmpty, !path.utf8.contains(0) {
            let stripped = path.replacingOccurrences(of: "(:[0-9]+(:[0-9]+)?|#L[0-9]+(-L?[0-9]+)?)$", with: "", options: .regularExpression)
            for t in [path, stripped] where !t.isEmpty {
                let p = (t as NSString).expandingTildeInPath
                let full = p.hasPrefix("/") ? p : (pane?.cwd ?? NSHomeDirectory()) + "/" + p
                if FileManager.default.fileExists(atPath: full) { open(file: URL(fileURLWithPath: full)); return }
                if path == stripped { break }
            }
        }
        guard let u = url, !u.isFileURL, let scheme = u.scheme?.lowercased() else { return }
        if ["http", "https", "mailto"].contains(scheme) { Self.opener(u) }
        else { ask("Open this link in another app?", raw, "Open") { Self.opener(u) } }
    }

    /// Anything printed in a chat can be a link, so only things that can't run open straight away.
    private func open(file: URL) {
        let f = file.resolvingSymlinksInPath()
        let v = try? f.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isExecutableKey, .contentTypeKey])
        let folder = v?.isDirectory == true
        let plain = [UTType.text, .image, .pdf, .audiovisualContent].contains { v?.contentType?.conforms(to: $0) == true }
            && v?.contentType?.conforms(to: .script) != true && v?.isExecutable != true
        if folder ? v?.isPackage == false : plain { Self.opener(f) }
        else { ask("This file could run something. Show it in Finder?", f.path, "Show in Finder") { Self.revealer(f) } }
    }
    static var revealer: (URL) -> Void = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }

    private func ask(_ title: String, _ detail: String, _ yes: String, _ then: @escaping () -> Void) {
        guard let window, window.attachedSheet == nil else { return }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = Self.printable(detail)
        a.addButton(withTitle: yes)
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { then() } }
    }
    static var opener: (URL) -> Void = { NSWorkspace.shared.open($0) } // the self-check only writes the address down

    private static func printable(_ s: String) -> String {
        String(s.unicodeScalars.prefix(600).map { CharacterSet.controlCharacters.contains($0) ? "\u{FFFD}" : Character($0) })
    }

    /// Text to type for what is on a clipboard. Files become their paths.
    static func text(from b: NSPasteboard) -> String? {
        if let urls = b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            // Hidden control characters in a file name would act like key presses.
            guard !urls.contains(where: { $0.path.rangeOfCharacter(from: .controlCharacters) != nil }) else { return nil }
            return urls.map { $0.path.replacingOccurrences(of: "([^\\p{L}\\p{M}\\p{N}_./~-])", with: "\\\\$1", options: .regularExpression) }.joined(separator: " ") + " "
        }
        // The engine's paste warning only looks for \n, but \r presses Return too.
        return b.string(forType: .string)?.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Keyboard

    private static func mods(_ f: NSEvent.ModifierFlags) -> ghostty_input_mods_e {
        var r: UInt32 = 0
        if f.contains(.shift) { r |= GHOSTTY_MODS_SHIFT.rawValue }
        if f.contains(.control) { r |= GHOSTTY_MODS_CTRL.rawValue }
        if f.contains(.option) { r |= GHOSTTY_MODS_ALT.rawValue }
        if f.contains(.command) { r |= GHOSTTY_MODS_SUPER.rawValue }
        if f.contains(.capsLock) { r |= GHOSTTY_MODS_CAPS.rawValue }
        // The macos-option-as-alt setting can apply to just one side.
        if f.rawValue & UInt(NX_DEVICERSHIFTKEYMASK) != 0 { r |= GHOSTTY_MODS_SHIFT_RIGHT.rawValue }
        if f.rawValue & UInt(NX_DEVICERCTLKEYMASK) != 0 { r |= GHOSTTY_MODS_CTRL_RIGHT.rawValue }
        if f.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0 { r |= GHOSTTY_MODS_ALT_RIGHT.rawValue }
        if f.rawValue & UInt(NX_DEVICERCMDKEYMASK) != 0 { r |= GHOSTTY_MODS_SUPER_RIGHT.rawValue }
        return ghostty_input_mods_e(rawValue: r)
    }

    private func key(_ e: NSEvent, _ action: ghostty_input_action_e, _ translated: NSEvent.ModifierFlags? = nil) -> ghostty_input_key_s {
        var k = ghostty_input_key_s()
        k.action = action
        k.keycode = UInt32(e.keyCode)
        k.mods = Self.mods(e.modifierFlags)
        guard e.type == .keyDown || e.type == .keyUp else { return k } // characters raise on flagsChanged
        k.consumed_mods = Self.mods((translated ?? e.modifierFlags).subtracting([.control, .command]))
        k.unshifted_codepoint = e.characters(byApplyingModifiers: [])?.unicodeScalars.first?.value ?? 0
        return k
    }

    @discardableResult
    private func send(_ k: ghostty_input_key_s, _ text: String?) -> Bool {
        guard let surface else { return false }
        var k = k
        // Control characters are encoded by the engine, not passed as text.
        guard let text, let first = text.utf8.first, first >= 0x20 else { return ghostty_surface_key(surface, k) }
        return text.withCString { k.text = $0; return ghostty_surface_key(surface, k) }
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard e.type == .keyDown, window?.firstResponder === self, let surface else { return false }
        // Offer Find and Reopen to the menu before Ghostty consumes full screen or undo.
        let mods = e.modifierFlags.intersection([.shift, .control, .option, .command, .function])
        if mods == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "t" {
            return NSApp.sendAction(#selector(AppDelegate.reopenClosed), to: NSApp.delegate, from: self)
        }
        if mods == [.control, .command],
           NSApp.mainMenu?.performKeyEquivalent(with: e) == true { return true }
        // Shortcuts from the Ghostty config win over the rest of the menu bar.
        var flags = ghostty_binding_flags_e(rawValue: 0)
        if ghostty_surface_key_is_binding(surface, key(e, GHOSTTY_ACTION_PRESS), &flags) { keyDown(with: e); return true }
        // Ctrl+Return and Ctrl+/ would otherwise be eaten by AppKit.
        if e.modifierFlags.contains(.control), !e.modifierFlags.contains(.command) { keyDown(with: e); return true }
        return false
    }

    override func keyDown(with e: NSEvent) {
        guard let surface else { return }
        if !byGdesk { draft.key(e) { [self] in pane.map(Scan.shared.isAsking) == true } }
        let action = e.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS
        let engineMods = ghostty_surface_key_translation_mods(surface, Self.mods(e.modifierFlags)).rawValue
        var flags = e.modifierFlags
        for (flag, bit) in [(NSEvent.ModifierFlags.shift, GHOSTTY_MODS_SHIFT), (.control, GHOSTTY_MODS_CTRL),
                            (.option, GHOSTTY_MODS_ALT), (.command, GHOSTTY_MODS_SUPER)] {
            if engineMods & bit.rawValue != 0 { flags.insert(flag) } else { flags.remove(flag) }
        }
        let translated = flags == e.modifierFlags ? e : NSEvent.keyEvent(
            with: e.type, location: e.locationInWindow, modifierFlags: flags, timestamp: e.timestamp,
            windowNumber: e.windowNumber, context: nil, characters: e.characters(byApplyingModifiers: flags) ?? "",
            charactersIgnoringModifiers: e.charactersIgnoringModifiers ?? "", isARepeat: e.isARepeat, keyCode: e.keyCode) ?? e

        let wasComposing = !marked.isEmpty
        typed = []
        interpretKeyEvents([translated])
        let got = typed ?? []
        typed = nil
        syncPreedit(clear: wasComposing)

        if !got.isEmpty {
            for t in got { send(key(e, action, flags), t) }
        } else if marked.isEmpty && !wasComposing {
            var text = translated.characters
            if let u = text?.unicodeScalars.first, text?.count == 1 {
                if u.value < 0x20 { text = translated.characters(byApplyingModifiers: flags.subtracting(.control)) }
                else if (0xE000...0xF8FF).contains(u.value) { text = nil } // arrow and function keys
            }
            send(key(e, action, flags), text)
        }
    }

    override func keyUp(with e: NSEvent) { send(key(e, GHOSTTY_ACTION_RELEASE), nil) }

    override func flagsChanged(with e: NSEvent) {
        let bit: NSEvent.ModifierFlags
        switch e.keyCode {
        case 56, 60: bit = .shift
        case 59, 62: bit = .control
        case 58, 61: bit = .option
        case 55, 54: bit = .command
        case 57: bit = .capsLock
        default: return
        }
        if !marked.isEmpty { return }
        send(key(e, e.modifierFlags.contains(bit) ? GHOSTTY_ACTION_PRESS : GHOSTTY_ACTION_RELEASE), nil)
    }

    override func doCommand(by selector: Selector) {} // no beep; the engine gets the key instead

    private func syncPreedit(clear: Bool) {
        guard let surface else { return }
        if !marked.isEmpty { marked.withCString { ghostty_surface_preedit(surface, $0, UInt(strlen($0))) } }
        else if clear { ghostty_surface_preedit(surface, nil, 0) }
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        let t = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        marked = ""
        if typed != nil { typed!.append(t); return }
        draft.add(t)
        syncPreedit(clear: true) // dictation and emoji picker arrive outside a key press
        var k = ghostty_input_key_s()
        k.action = GHOSTTY_ACTION_PRESS
        send(k, t)
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        if typed == nil { syncPreedit(clear: true) }
    }

    func unmarkText() { marked = ""; if typed == nil { syncPreedit(clear: true) } }
    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let surface, let window else { return .zero }
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &w, &h)
        return window.convertToScreen(convert(NSRect(x: x, y: bounds.height - y, width: w, height: h), to: nil))
    }

    // MARK: Mouse

    /// OSC 8 links can show any label. Display their actual destination on hover.
    func preview(link: String?) {
        guard let link, !link.isEmpty else { hint?.removeFromSuperview(); hint = nil; return }
        if hint == nil {
            let v = LinkHint(labelWithString: "")
            v.font = .systemFont(ofSize: 12, weight: .medium)
            v.textColor = .white
            v.lineBreakMode = .byTruncatingMiddle
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.95).cgColor
            v.layer?.cornerRadius = 4
            v.layer?.zPosition = 1
            addSubview(v)
            hint = v
        }
        hint?.stringValue = Self.printable(link)
        placeHint()
    }

    private func placeHint() {
        guard let hint else { return }
        let p = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
        let size = hint.intrinsicContentSize
        hint.frame = NSRect(x: 6, y: p.y < 32 ? bounds.height - size.height - 6 : 6,
                            width: max(0, min(bounds.width - 12, size.width + 4)), height: size.height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .inVisibleRect, .activeAlways], owner: self))
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: cursor) }

    func setCursor(_ s: ghostty_action_mouse_shape_e) {
        switch s {
        case GHOSTTY_MOUSE_SHAPE_POINTER: cursor = .pointingHand
        case GHOSTTY_MOUSE_SHAPE_TEXT: cursor = .iBeam
        default: cursor = .arrow
        }
        window?.invalidateCursorRects(for: self)
    }

    private func move(_ e: NSEvent) {
        guard let surface else { return }
        let p = convert(e.locationInWindow, from: nil)
        ghostty_surface_mouse_pos(surface, p.x, bounds.height - p.y, Self.mods(e.modifierFlags))
    }

    @discardableResult
    private func button(_ e: NSEvent, _ state: ghostty_input_mouse_state_e, _ b: ghostty_input_mouse_button_e) -> Bool {
        guard let surface else { return false }
        move(e)
        return ghostty_surface_mouse_button(surface, state, b, Self.mods(e.modifierFlags))
    }

    override func mouseMoved(with e: NSEvent) { move(e) }
    override func mouseExited(with e: NSEvent) { // or a link would stay lit
        if let surface, !Mouse.down { ghostty_surface_mouse_pos(surface, -1, -1, Self.mods(e.modifierFlags)) }
    }
    override func mouseDragged(with e: NSEvent) { move(e) }
    override func rightMouseDragged(with e: NSEvent) { move(e) }
    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT) }
    override func mouseUp(with e: NSEvent) { button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT) }
    override func rightMouseDown(with e: NSEvent) { if !button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT) { super.rightMouseDown(with: e) } }
    override func rightMouseUp(with e: NSEvent) { button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT) }
    override func otherMouseDown(with e: NSEvent) { if e.buttonNumber == 2 { button(e, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_MIDDLE) } }
    override func otherMouseUp(with e: NSEvent) { if e.buttonNumber == 2 { button(e, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_MIDDLE) } }

    override func scrollWheel(with e: NSEvent) {
        guard let surface else { return }
        var x = e.scrollingDeltaX, y = e.scrollingDeltaY
        var m: Int32 = 0
        if e.hasPreciseScrollingDeltas { m = 1; x *= 2; y *= 2 }
        let phase: ghostty_input_mouse_momentum_e
        switch e.momentumPhase {
        case .began: phase = GHOSTTY_MOUSE_MOMENTUM_BEGAN
        case .stationary: phase = GHOSTTY_MOUSE_MOMENTUM_STATIONARY
        case .changed: phase = GHOSTTY_MOUSE_MOMENTUM_CHANGED
        case .ended: phase = GHOSTTY_MOUSE_MOMENTUM_ENDED
        case .cancelled: phase = GHOSTTY_MOUSE_MOMENTUM_CANCELLED
        case .mayBegin: phase = GHOSTTY_MOUSE_MOMENTUM_MAY_BEGIN
        default: phase = GHOSTTY_MOUSE_MOMENTUM_NONE
        }
        m |= Int32(phase.rawValue) << 1
        ghostty_surface_mouse_scroll(surface, x, y, ghostty_input_scroll_mods_t(m))
    }

    // MARK: Drop files

    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool { drop(s.draggingPasteboard) }
    func drop(_ b: NSPasteboard) -> Bool {
        guard let t = Self.text(from: b) else { return false }
        if t.contains("\n") { ask("Drop this text? It could run commands.", t, "Drop") { [weak self] in self?.paste(t); self?.draft.add(t) } } else { paste(t); draft.add(t) }
        return true
    }
}
