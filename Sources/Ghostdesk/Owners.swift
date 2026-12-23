import AppKit

/// Who a command is from, and whether an AI may close a plain shell.
enum Owners {
    /// The AI a chat belongs to: itself if it is an AI, else whoever opened it, and so on. Nil when the user did.
    static func master(_ p: Pane?) -> String? {
        guard var p else { return nil }
        var seen = Set<Int>()
        while seen.insert(p.id).inserted {
            if !p.agent.isEmpty { return String(p.id) }
            guard let o = p.opener else { return nil }
            if let n = Int(o), let q = Desk.shared.find(n) { p = q; continue }
            return o
        }
        return nil
    }

    /// Names the AI that is asking. A shell an AI opened counts as that AI. A shell the user opened does not.
    static func ai(_ me: Chat?, _ from: Pane?, session: String) -> [String] {
        var ids: [String] = []
        if let me, me.agent != "shell" { ids.append(me.id) }
        else if let id = master(from) { ids.append(id) }
        if !session.isEmpty { ids.append("external:" + session) }
        return ids
    }

    /// Same test ⌘W uses: a plain shell with a program still running under it, or one that rang for the user.
    static func busy(_ p: Pane) -> Bool { p.status == "needs you" || !Keep.idle(p.id) }

    /// An AI in `p` ended, or `p` closed. What it opened now belongs to whoever opened `p`.
    static func handOver(_ p: Pane) {
        for q in Desk.shared.chats where q.opener == String(p.id) { q.opener = p.opener }
    }
}
