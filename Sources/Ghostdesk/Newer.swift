import AppKit
import Darwin

/// After install swaps the app on disk, this running copy is the old one.
final class Newer: NSObject, NSMenuDelegate {
    static let shared = Newer()
    static let title = "Newer Version Ready: Restart Ghostdesk…"
    /// Skip the usual quit question: restart already asked.
    static var restarting = false
    /// Set when the app really quits (applicationWillTerminate). Not set if quitting was refused.
    static var leaving = false
    private static let began = stamp(Bundle.main.infoDictionary ?? [:])
    private static var helper: pid_t = 0
    private weak var item: NSMenuItem?
    private weak var gap: NSMenuItem?

    func attach(_ menu: NSMenu) {
        _ = Self.began
        menu.delegate = self
        let i = NSMenuItem(title: Self.title, action: #selector(choose), keyEquivalent: "")
        i.target = self
        i.isHidden = true
        let s = NSMenuItem.separator()
        s.isHidden = true
        menu.insertItem(i, at: 0)
        menu.insertItem(s, at: 1)
        item = i
        gap = s
    }

    func menuWillOpen(_ menu: NSMenu) { look() }

    func look() {
        let on = Self.ready
        item?.isHidden = !on
        gap?.isHidden = !on
    }

    static var ready: Bool {
        guard let now = disk() else { return false }
        return now.commit != began.commit || now.built != began.built
    }

    /// What the restart question says, for the alert and for a test copy.
    static func words() -> (String, String, [String]) {
        if Keep.on {
            return ("Restart Ghostdesk?", "Chats keep running and come back in place.", ["Restart", "Cancel"])
        }
        let n = working()
        let line: String
        if n == 0 { line = "No chats are working." }
        else if n == 1 { line = "1 chat is working and would end." }
        else { line = "\(n) chats are working and would end." }
        return ("Restart Ghostdesk?", line, ["Cancel", "Restart"])
    }

    static func working() -> Int {
        let chats = Desk.shared.chats
        let procs = Keep.on ? Proc.all() : [:]
        return chats.filter { !$0.agent.isEmpty || $0.job || History.starting($0) || (Keep.on && !Keep.idle($0.id, procs)) }.count
    }

    @objc func choose() {
        look()
        guard Self.ready else { return }
        if Desk.hidden { go(); return }
        let q = NSAlert()
        let (title, info, buttons) = Self.words()
        q.messageText = title
        q.informativeText = info
        for b in buttons { q.addButton(withTitle: b) }
        let hit = q.runModal()
        let goAhead = Keep.on ? hit == .alertFirstButtonReturn : hit == .alertSecondButtonReturn
        if goAhead { go() }
    }

    private func go() {
        look()
        guard Self.ready else { return }
        let path = Desk.hidden
            ? Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/Ghostdesk").path
            : Bundle.main.bundlePath
        guard let pid = Self.later(getpid(), path) else {
            AppDelegate.sorry("Could not start the new Ghostdesk.", title: "Restart failed")
            return
        }
        Self.helper = pid
        Self.restarting = true
        NSApp.terminate(nil)
        Self.restarting = false
        // Quitting was refused: stop the helper so it never starts a second copy later.
        if !Self.leaving { Self.stopHelper() }
    }

    private static func stamp(_ info: [String: Any]) -> (commit: String, built: String) {
        (info["GhostdeskCommit"] as? String ?? "", info["GhostdeskBuilt"] as? String ?? "")
    }

    /// The file on disk, which install can swap while this copy still runs.
    private static func disk() -> (commit: String, built: String)? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        return stamp(info)
    }

    /// After this process is gone, start the installed app. Hidden copies keep their own settings.
    private static func later(_ pid: pid_t, _ path: String) -> pid_t? {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        for fd: Int32 in 0...2 { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", O_RDWR, 0) }
        let start = Desk.hidden ? "exec \"$0\"" : "exec /usr/bin/open \"$0\""
        let script = "n=0; while /bin/kill -0 \(pid) >/dev/null 2>&1; do n=$((n+1)); [ $n -ge 1200 ] && exit 0; /bin/sleep 0.05; done; \(start)"
        var argv: [UnsafeMutablePointer<CChar>?] = [strdup("/bin/sh"), strdup("-c"), strdup(script), strdup(path), nil]
        var spawned: pid_t = 0
        let e = posix_spawn(&spawned, "/bin/sh", &actions, &attr, &argv, environ)
        argv.forEach { free($0) }
        posix_spawn_file_actions_destroy(&actions)
        posix_spawnattr_destroy(&attr)
        return e == 0 && spawned > 0 ? spawned : nil
    }

    private static func stopHelper() {
        guard helper > 0 else { return }
        kill(helper, SIGTERM)
        waitpid(helper, nil, 0)
        helper = 0
    }
}
