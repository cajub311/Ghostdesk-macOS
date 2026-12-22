import AppKit

/// Two copies on one folder would take each other's chats, so the second one steps aside.
enum OneCopy {
    private static var lock: Int32 = -1

    static func check() {
        lock = open(WebPane.support.appendingPathComponent("running.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // The last copy may still be on its way out.
        for _ in 0..<30 {
            if alone() { return }
            usleep(100_000)
        }
        if Desk.hidden {
            FileHandle.standardError.write(Data("Another Ghostdesk is already using this folder.\n".utf8))
            exit(1)
        }
        if !Desk.shared.quiet, let id = Bundle.main.bundleIdentifier {
            NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first { $0.processIdentifier != getpid() && $0.activationPolicy == .regular }?.activate(options: .activateAllWindows)
        }
        exit(0)
    }

    private static func alone() -> Bool {
        // A disk that can't lock files must not keep them out.
        if flock(lock, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK { return false }
        // Versions before this one hold no lock, but they do answer.
        guard let other = Keep.connect(WebPane.support.appendingPathComponent("gdesk.sock").path) else { return true }
        close(other)
        return false
    }
}
