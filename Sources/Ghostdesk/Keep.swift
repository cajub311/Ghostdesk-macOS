import Darwin
import Foundation

/// Chats that outlive the app. Each one's shell runs under a small holder process (this same program with --hold), and the
/// terminal in the window only runs a relay (--attach). Quitting Ghostdesk ends the relays; the holders carry on.
enum Keep {
    private static let env = ProcessInfo.processInfo.environment
    /// Off in test copies unless the test asks, so none leaves programs running.
    static let on = env["GHOSTDESK_KEEP"].map { $0 == "1" } ?? (env["GHOSTDESK_HOME"] == nil)
    static var dir: URL {
        let d = WebPane.support.appendingPathComponent("keep")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }
    private static func file(_ id: Int, _ ext: String) -> String { dir.appendingPathComponent("\(id).\(ext)").path }
    private static var program: String { Bundle.main.executablePath ?? CommandLine.arguments[0] }
    private static let input: UInt8 = 0, size: UInt8 = 1, end: UInt8 = 2

    // MARK: What the app asks

    struct Info: Codable { var holder: Int32, shell: Int32, tty: String, cwd: String }
    static func info(_ id: Int) -> Info? {
        FileManager.default.contents(atPath: file(id, "json")).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }
    /// Chats still running from before.
    static func alive() -> [(id: Int, cwd: String)] {
        guard on else { return [] }
        var out: [(Int, String)] = []
        // By socket too: on a full disk a chat may not have been able to write its facts.
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".json") || $0.hasSuffix(".sock") }
        for id in Set(files.compactMap { Int($0.dropLast(5)) }) {
            if answers(id) { out.append((id, info(id)?.cwd ?? NSHomeDirectory())) } else { forget(id) }
        }
        return out.sorted { $0.0 < $1.0 }
    }
    static func answers(_ id: Int) -> Bool {
        guard on, let fd = connect(file(id, "sock")) else { return false }
        close(fd)
        return true
    }
    static func forget(_ id: Int) { for e in ["json", "sock", "name"] { unlink(file(id, e)) } }
    /// The user closed the chat, so its programs end too.
    static func stop(_ id: Int) {
        guard on, let fd = connect(file(id, "sock")) else { return }
        send(fd, end, [])
        close(fd)
        forget(id)
    }
    /// A shell with nothing running under it has nothing to keep. One we know nothing about might.
    static func idle(_ id: Int, _ procs: [Int: Proc] = Proc.all()) -> Bool {
        guard let i = info(id) else { return !answers(id) }
        return !procs.values.contains { $0.parent == Int(i.shell) }
    }
    static func setName(_ id: Int, _ name: String) { if on { try? name.write(toFile: file(id, "name"), atomically: true, encoding: .utf8) } }
    static func name(_ id: Int) -> String { (try? String(contentsOfFile: file(id, "name"), encoding: .utf8)) ?? "" }

    // MARK: Sockets

    private static func address(_ path: String) -> sockaddr_un {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { b in
            _ = path.utf8CString.withUnsafeBytes { s in memcpy(b.baseAddress!, s.baseAddress!, min(s.count, b.count - 1)) }
        }
        return a
    }
    private static func with(_ path: String, _ f: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = address(path)
        return withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { f($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    }
    static func connect(_ path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        if with(path, { Darwin.connect(fd, $0, $1) }) == 0 { return fd }
        close(fd)
        return nil
    }
    @discardableResult
    private static func writeAll(_ fd: Int32, _ b: [UInt8]) -> Bool {
        var at = 0
        while at < b.count {
            let n = b.withUnsafeBytes { write(fd, $0.baseAddress! + at, b.count - at) }
            if n > 0 { at += n }
            else if errno == EAGAIN { var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0); poll(&p, 1, 100) }
            else if errno != EINTR { return false }
        }
        return true
    }
    private static func send(_ fd: Int32, _ kind: UInt8, _ body: [UInt8]) { writeAll(fd, packet(kind, body)) }
    private static func packet(_ kind: UInt8, _ body: [UInt8]) -> [UInt8] {
        let n = UInt32(body.count)
        return [kind, UInt8(n & 255), UInt8(n >> 8 & 255), UInt8(n >> 16 & 255), UInt8(n >> 24)] + body
    }
    /// Bytes waiting to go out, so a full pipe never stops the reading.
    private struct Queue {
        private var bytes: [UInt8] = [], at = 0
        var count: Int { bytes.count - at }
        var isEmpty: Bool { count == 0 }
        mutating func add(_ b: [UInt8]) {
            if at > 1_000_000 || at == bytes.count { bytes.removeFirst(at); at = 0 }
            bytes += b
        }
        /// Writes what fits now. False when the other end is gone.
        mutating func flush(_ fd: Int32, most: Int = 65536) -> Bool {
            guard !isEmpty else { return true }
            let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + at, min(most, count)) }
            if n > 0 { at += n; return true }
            return errno == EAGAIN || errno == EINTR
        }
    }
    private static func nonblocking(_ fd: Int32) { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
    private static func events(_ read: Bool, _ write: Bool) -> Int16 { Int16((read ? POLLIN : 0) | (write ? POLLOUT : 0)) }
    private static func read(_ fd: Int32, _ buf: inout [UInt8]) -> Int {
        let n = buf.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        return n < 0 && (errno == EAGAIN || errno == EINTR) ? -1 : max(0, n)
    }
    private static func spawn(_ args: [String]) -> pid_t {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        for fd: Int32 in 0...2 { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0) }
        var argv: [UnsafeMutablePointer<CChar>?] = ([program] + args).map { strdup($0) } + [nil]
        var pid: pid_t = 0
        let e = posix_spawn(&pid, program, &actions, &attr, &argv, environ)
        argv.forEach { free($0) }
        return e == 0 ? pid : 0
    }

    // MARK: The three helper programs

    /// Called first thing in main. Returns only when this is the app itself.
    static func helper() {
        let a = CommandLine.arguments
        guard a.count > 1 else { return }
        switch a[1] {
        case "--attach": attach()
        case "--hold" where a.count > 2: hold(Int(a[2]) ?? 0)
        case "--child" where a.count > 2: child(a[2])
        default: return
        }
        exit(0)
    }

    private static var shell: String { env["SHELL"] ?? "/bin/zsh" }

    /// Becomes the shell, on its own terminal.
    private static func child(_ tty: String) {
        _ = setsid()
        let fd = open(tty, O_RDWR)
        guard fd >= 0 else { exit(1) }
        var zero: Int32 = 0
        _ = ioctl(fd, UInt(0x20007461), &zero) // TIOCSCTTY
        for n: Int32 in 0...2 { dup2(fd, n) }
        if fd > 2 { close(fd) }
        for s in [SIGPIPE, SIGINT, SIGQUIT, SIGHUP] { signal(s, SIG_DFL) }
        // Ghostty only adds its shell setup to a shell it starts itself.
        if shell.hasSuffix("/zsh"), let res = env["GHOSTTY_RESOURCES_DIR"] {
            let mine = res + "/shell-integration/zsh"
            if FileManager.default.fileExists(atPath: mine), env["ZDOTDIR"] != mine {
                if let z = env["ZDOTDIR"] { setenv("GHOSTTY_ZSH_ZDOTDIR", z, 1) }
                setenv("ZDOTDIR", mine, 1)
            }
        }
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup("-" + (shell as NSString).lastPathComponent), nil]
        execv(shell, &argv)
        exit(127)
    }

    private static var resized: sig_atomic_t = 0

    /// Runs inside the window's terminal and passes bytes both ways.
    private static func attach() {
        let id = Int(env["DESK_PANE"] ?? "") ?? 0
        let sock = file(id, "sock")
        var link = connect(sock)
        if link == nil {
            _ = spawn(["--hold", String(id)])
            for _ in 0..<150 where link == nil { usleep(20_000); link = connect(sock) }
        }
        guard let fd = link else { // never leave them without a shell
            var argv: [UnsafeMutablePointer<CChar>?] = [strdup(shell), strdup("-l"), nil]
            execv(shell, &argv)
            exit(127)
        }
        var mode = termios()
        tcgetattr(0, &mode)
        cfmakeraw(&mode)
        tcsetattr(0, TCSANOW, &mode)
        signal(SIGPIPE, SIG_IGN)
        signal(SIGWINCH) { _ in Keep.resized = 1 }
        resized = 1
        var buf = [UInt8](repeating: 0, count: 65536)
        var toHolder = Queue(), toWindow = Queue()
        nonblocking(fd)
        while true {
            if resized != 0 {
                resized = 0
                var w = winsize()
                if ioctl(0, UInt(TIOCGWINSZ), &w) == 0 {
                    toHolder.add(packet(size, [w.ws_row, w.ws_col, w.ws_xpixel, w.ws_ypixel].flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }))
                }
            }
            var p = [pollfd(fd: 0, events: events(toHolder.count < 1_000_000, false), revents: 0),
                     pollfd(fd: fd, events: events(toWindow.count < 1_000_000, !toHolder.isEmpty), revents: 0),
                     pollfd(fd: 1, events: events(false, !toWindow.isEmpty), revents: 0)]
            if poll(&p, 3, 200) <= 0 { continue }
            if p[0].revents != 0 {
                let n = read(0, &buf)
                if n == 0 { return } // the window went away; the holder carries on
                if n > 0 { toHolder.add(packet(input, Array(buf[0..<n]))) }
            }
            if p[1].revents & Int16(POLLOUT) != 0, !toHolder.flush(fd) { break }
            if p[1].revents & Int16(POLLIN | POLLHUP) != 0 {
                let n = read(fd, &buf)
                if n == 0 { break } // the shell ended
                if n > 0 { toWindow.add(Array(buf[0..<n])) }
            }
            // Only as much as a terminal takes without blocking.
            if p[2].revents & Int16(POLLOUT) != 0, !toWindow.flush(1, most: 512) { return }
        }
        while !toWindow.isEmpty, toWindow.flush(1) {}
    }

    /// Owns one shell and its terminal for as long as the shell lives.
    private static func hold(_ id: Int) {
        signal(SIGPIPE, SIG_IGN)
        signal(SIGHUP, SIG_IGN)
        let sock = file(id, "sock")
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        _ = fcntl(server, F_SETFD, FD_CLOEXEC)
        unlink(sock)
        guard with(sock, { bind(server, $0, $1) }) == 0, chmod(sock, 0o600) == 0, listen(server, 8) == 0 else { exit(1) }
        var master: Int32 = 0, slave: Int32 = 0
        var name = [CChar](repeating: 0, count: 128)
        var w = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, &name, nil, &w) == 0 else { exit(1) }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(master, F_SETFL, O_NONBLOCK)
        let tty = String(cString: name)
        let pid = spawn(["--child", tty])
        guard pid > 0 else { unlink(sock); exit(1) }
        let info = Info(holder: getpid(), shell: pid, tty: tty, cwd: FileManager.default.currentDirectoryPath)
        // Tried again until there is room for it.
        var written = false, tried = Date.distantPast
        func note() {
            guard !written, Date().timeIntervalSince(tried) > 2 else { return }
            tried = Date()
            written = (try? JSONEncoder().encode(info).write(to: URL(fileURLWithPath: file(id, "json")), options: .atomic)) != nil
        }
        note()

        var screen = Screen()
        var window: Int32 = -1          // the relay now showing this chat
        var typed = Queue()             // not yet taken by the shell
        var fromWindow: [UInt8] = []
        var toWindow = Queue()
        var fresh = false
        var buf = [UInt8](repeating: 0, count: 65536)
        func drop() { if window >= 0 { close(window); window = -1; fromWindow = []; toWindow = Queue() } }
        func output() {
            while true {
                let n = read(master, &buf)
                if n <= 0 { return }
                let out = screen.take(buf[0..<n])
                if window >= 0 { toWindow.add(out) }
                if n < buf.count || toWindow.count > 1_000_000 { return }
            }
        }
        func resize(_ b: [UInt8]) {
            guard b.count == 8 else { return }
            let v = (0..<4).map { UInt16(b[$0 * 2]) | UInt16(b[$0 * 2 + 1]) << 8 }
            var w = winsize(ws_row: v[0], ws_col: v[1], ws_xpixel: v[2], ws_ypixel: v[3])
            // A full-screen program only redraws when the size changes, so a new window gets one changed and changed back.
            if fresh, v[1] > 1 { var n = w; n.ws_col -= 1; _ = ioctl(master, UInt(0x80087467), &n); usleep(60_000) }
            fresh = false
            _ = ioctl(master, UInt(0x80087467), &w) // TIOCSWINSZ
        }
        while true {
            note()
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == pid {
                output()
                while window >= 0, !toWindow.isEmpty, toWindow.flush(window) { usleep(1000) }
                break
            }
            var p = [pollfd(fd: server, events: Int16(POLLIN), revents: 0),
                     pollfd(fd: master, events: events(toWindow.count < 1_000_000, !typed.isEmpty), revents: 0),
                     pollfd(fd: window, events: events(true, !toWindow.isEmpty), revents: 0)]
            if poll(&p, 3, 200) <= 0 { continue }
            if p[1].revents & Int16(POLLOUT) != 0 { _ = typed.flush(master, most: 1024) }
            if p[1].revents & Int16(POLLIN) != 0 { output() }
            if window >= 0, p[2].revents & Int16(POLLOUT) != 0, !toWindow.flush(window) { drop() }
            if window >= 0, p[2].revents & Int16(POLLIN | POLLHUP) != 0 {
                let n = read(window, &buf)
                if n == 0 { drop() } else if n > 0 { fromWindow += buf[0..<n] }
                while fromWindow.count >= 5 {
                    let len = Int(fromWindow[1]) | Int(fromWindow[2]) << 8 | Int(fromWindow[3]) << 16 | Int(fromWindow[4]) << 24
                    guard fromWindow.count >= 5 + len else { break }
                    let kind = fromWindow[0], body = Array(fromWindow[5..<5 + len])
                    fromWindow.removeFirst(5 + len)
                    if kind == input { typed.add(body) } else if kind == self.size { resize(body) }
                }
            }
            if p[0].revents != 0 {
                let new = accept(server, nil, nil)
                if new >= 0 {
                    _ = fcntl(new, F_SETFD, FD_CLOEXEC)
                    // A caller that only says "end" or is just looking must not push the window off.
                    var q = pollfd(fd: new, events: Int16(POLLIN), revents: 0)
                    if poll(&q, 1, 150) > 0 {
                        var head = [UInt8](repeating: 0, count: 5)
                        let n = recv(new, &head, 5, MSG_PEEK)
                        if n == 0 { close(new); continue }
                        if n > 0, head[0] == end { close(new); break }
                    } else { close(new); continue }
                    drop()
                    window = new
                    fresh = true
                    nonblocking(window)
                    toWindow.add(screen.replay())
                }
            }
        }
        killpg(pid, SIGHUP)
        let group = tcgetpgrp(master)
        if group > 0, group != pid { killpg(group, SIGHUP) }
        close(master)
        close(slave)
        unlink(sock)
        unlink(file(id, "json"))
        unlink(file(id, "name"))
        exit(0)
    }
}

/// What a chat has printed, so a new window can show it again. Also keeps tmux control mode from reaching the engine,
/// which can crash on it (GHSA-hcr9-7hcr-mjm8). Every byte goes to the window as it comes; only the saved copy waits for
/// whole sequences, and leaves out the ones that must not happen twice.
///
/// It moves between states exactly as the engine's own table does (Parser and parse_table in Ghostty). If the two ever
/// disagreed about where a sequence ends, tmux mode could be hidden in the gap. tests/filter.py checks that they agree.
struct Screen {
    /// `device` is a device string (DCS) before its name is complete. `other` is the rest of one, and APC, PM and SOS.
    private enum State { case text, escape, middle, csi, device, osc, other }
    private(set) var kept: [UInt8] = []
    private var trimmed = false
    private var state = State.text
    private var sequence: [UInt8] = []           // the escape sequence still arriving
    private var closing: [UInt8]?                // an OSC that ESC has just ended
    private var modes: [Int: Bool] = [:]         // DEC private modes
    private var looks: [Int: [UInt8]] = [:]      // last title, folder and colors
    private var keys: [UInt8] = []
    static let room = 4_000_000
    private static let longest = 200, longestText = 100_000

    /// Returns what the window should be given.
    mutating func take(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for byte in bytes { out.append(one(byte)) }
        if kept.count > Self.room * 2 {
            let from = kept.count - Self.room
            let line = kept[from...].firstIndex(of: 0x0a).map { $0 + 1 } ?? from
            kept.removeFirst(line)
            trimmed = true
        }
        return out
    }
    private mutating func go(_ s: State, _ start: [UInt8] = []) { state = s; sequence = start }
    private mutating func grow(_ b: UInt8, _ most: Int = longest) { if sequence.count <= most { sequence.append(b) } }

    private mutating func one(_ b: UInt8) -> UInt8 {
        if state == .text, b >= 0x20 { kept.append(b); return b } // here the high bytes are letters too
        switch (state, b) {
        // The same from anywhere
        case (_, 0x1b): closing = state == .osc ? sequence : nil; go(.escape, [b])
        case (_, 0x18), (_, 0x1a): go(.text)
        case (.text, _): if b != 0x07 { kept.append(b) } // a bell from last time is not news
        case (.osc, 0x07): grow(b, Self.longestText); osc(); go(.text)
        case (.osc, _): if b >= 0x20 { grow(b, Self.longestText) }
        // One byte can stand for ESC and a letter. Only plain text and OSC, above, read these as letters.
        case (_, 0x90): go(.device, [0x1b, 0x50])
        case (_, 0x9b): go(.csi, [0x1b, 0x5b])
        case (_, 0x9d): go(.osc, [0x1b, 0x5d])
        case (_, 0x98), (_, 0x9e), (_, 0x9f): go(.other)
        case (_, 0x80...0x9f): go(.text)
        case (_, 0x7f...), (.other, _): break

        case (_, ..<0x20): if state != .device, b != 0x07 { kept.append(b) } // acted on without ending the sequence
        case (.escape, 0x5b): state = .csi; grow(b)
        case (.escape, 0x50): state = .device; grow(b)
        case (.escape, 0x5d): state = .osc; grow(b)
        case (.escape, 0x58), (.escape, 0x5e), (.escape, 0x5f): go(.other)
        case (.escape, 0x5c): // the end of a string, and nothing by itself
            if let closing { sequence = closing + sequence + [b]; osc() }
            go(.text)
        case (.escape, 0x5a): go(.text) // asks what terminal this is
        case (.escape, 0x20...0x2f), (.middle, 0x20...0x2f): state = .middle; grow(b)
        case (.escape, _), (.middle, _): kept += sequence + [b]; go(.text)
        case (.csi, 0x40...):
            grow(b)
            if sequence.count <= Self.longest { csi(); if !isQuery() { kept += sequence } }
            go(.text)
        case (.device, 0x40...):
            go(.other)
            // The only device string this engine knows that ends in p starts tmux control mode. It ignores one that ends in ~.
            if b == 0x70 { return 0x7e }
        default: grow(b)
        }
        return b
    }
    private mutating func csi() {
        let s = String(decoding: sequence.dropFirst(2), as: UTF8.self)
        if s.hasPrefix("?"), let last = s.last, last == "h" || last == "l" {
            for m in s.dropFirst().dropLast().split(separator: ";").compactMap({ Int($0) }) { modes[m] = last == "h" }
        } else if s.hasSuffix("u"), s.hasPrefix(">") || s.hasPrefix("=") { keys = sequence }
        else if s.hasSuffix("u"), s.hasPrefix("<") { keys = [] }
    }
    /// Replaying a question would make the terminal type its answer into the chat again.
    private func isQuery() -> Bool {
        let s = String(decoding: sequence.dropFirst(2), as: UTF8.self)
        return s.hasSuffix("n") || s.hasSuffix("c") || s.hasSuffix("$p") || (s.hasPrefix(">") && s.hasSuffix("q"))
            || s == "?u" || s.hasSuffix("t")
    }
    /// Only titles, links and colors are saved. Clipboard writes (52), notifications (9, 99, 777) and questions are left
    /// out: they would happen again.
    private mutating func osc() {
        let s = String(decoding: sequence.dropFirst(2), as: UTF8.self)
        guard sequence.count <= Self.longestText, !s.contains(";?"), let n = Int(s.prefix { $0.isNumber }),
              ![9, 52, 99, 777].contains(n) else { return }
        if [0, 2, 7, 10, 11].contains(n) { looks[n] = sequence }
        kept += sequence
    }
    func replay() -> [UInt8] {
        var out: [UInt8] = []
        let screens = [47, 1047, 1049]
        func modesAndLooks(_ first: Bool) {
            for l in looks.sorted(by: { $0.key < $1.key }) { out += l.value }
            for m in modes.sorted(by: { $0.key < $1.key }) where first || !screens.contains(m.key) {
                out += Array("\u{1b}[?\(m.key)\(m.value ? "h" : "l")".utf8)
            }
        }
        if trimmed { modesAndLooks(true) }
        out += kept
        if trimmed { modesAndLooks(false); out += keys }
        // The new window joins in the middle of a sequence, so it needs the start of it. ESC X hides what is left of a string.
        return out + (state == .other ? [0x1b, 0x58] : sequence)
    }
}
