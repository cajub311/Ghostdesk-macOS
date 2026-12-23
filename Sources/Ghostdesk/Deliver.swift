import AppKit

/// What the user has typed in a chat and not sent yet. A message pasted in now would be sent together with it.
struct Draft {
    private var line = "", at = Date.distantPast, escaped = false

    /// Why nothing may be sent into that chat right now.
    static func blocks(_ p: Pane?) -> String? {
        guard let p, let t = p.term else { return nil }
        if !t.hasMarkedText() {
            if t.draft.line.isEmpty { return nil }
            // An old one was sent or dropped in a way that can't be seen here. An AI that starts working says nothing about it:
            // a background job can wake it, and without a log their own typing looks like work.
            if Date().timeIntervalSince(t.draft.at) > 600 { t.draft = Draft(); return nil }
        }
        return "the user has something half typed there. Try again later."
    }

    mutating func add(_ text: String) { line += text; at = Date(); escaped = false }
    mutating func age(_ seconds: Double) { at = Date() - seconds }

    /// A key the user pressed. A key that answers a question on the screen is not part of a draft.
    mutating func key(_ e: NSEvent, asking: () -> Bool) {
        let ctrl = e.modifierFlags.contains(.control), opt = e.modifierFlags.contains(.option)
        if e.modifierFlags.contains(.command) { return }
        let plain = e.charactersIgnoringModifiers?.lowercased() ?? "", again = escaped
        if e.keyCode == 53 {
            if e.isARepeat || line.isEmpty { return }
            escaped = true
            if again, !asking() { self = Draft() } // one Escape can leave the line there
            return
        }
        escaped = false
        switch e.keyCode {
        case 36, 76: // Return sends the line, unless another key makes it a new one
            if ctrl || opt || e.modifierFlags.contains(.shift) { if !line.isEmpty { add("\n") } } else if !line.isEmpty, !asking() { self = Draft() }
        case 51, 117:
            if line.isEmpty { return }
            if opt { cutWord() } else { line.removeLast() }
            at = Date()
        case _ where ctrl:
            if line.isEmpty { return }
            if plain == "c" || plain == "u" { if !asking() { self = Draft() } } else if plain == "w" { cutWord() } else if plain == "j" { add("\n") }
        default:
            guard let text = e.characters, let c = text.unicodeScalars.first, c.value >= 0x20, c.value != 0x7F, !(0xF700...0xF8FF).contains(c.value) else { return }
            if !line.isEmpty || !asking() { add(text) }
        }
    }
    private mutating func cutWord() {
        while line.last?.isWhitespace == true { line.removeLast() }
        while let c = line.last, !c.isWhitespace { line.removeLast() }
    }
}

/// The last look before Return, once a message is typed in.
struct Typed {
    var text = "", before = ""

    /// Is there a question on the screen that the message itself did not bring?
    func hides(_ p: Pane?, _ c: Chat) -> Bool {
        let innocent = !Scan.looksLikeQuestion(text)
        if let p, let live = p.term?.live, Scan.asks(without(live), p.title, finished: p.status == "done") { return true }
        // Claude says itself that it asks. For the others "needs you" can come from the message's own words on the screen.
        return (c.status == "needs you" || p?.status == "needs you") && (innocent || p == nil || c.agent == "Claude" || Scan.asks(before, p?.title ?? ""))
    }

    /// The screen without the message, however the terminal wrapped it. When only part of it shows, the lines that are all message go.
    private func without(_ screen: String) -> String {
        let frame = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "│┃|╭╮╰╯─━═▌▐█❯›▶>"))
        func counts(_ c: Character) -> Bool { !c.unicodeScalars.allSatisfy(frame.contains) }
        let want = text.filter(counts), all = Array(screen), kept = all.indices.filter { counts(all[$0]) }
        guard !want.isEmpty else { return screen }
        let seen = String(kept.map { all[$0] })
        guard let r = seen.range(of: want, options: .backwards) else {
            return screen.split(separator: "\n").filter { let l = $0.filter(counts); return l.isEmpty || !want.contains(l) }.joined(separator: "\n")
        }
        let from = seen.distance(from: seen.startIndex, to: r.lowerBound), gone = Set(kept[from..<(from + want.count)])
        return String(all.indices.filter { !gone.contains($0) }.map { all[$0] })
    }
}
