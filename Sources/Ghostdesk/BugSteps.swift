import WebKit

extension DeskTools {
    private static let script = (Bundle.main.resourceURL?.appendingPathComponent("web/bug-steps.js"))
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    private static let world = WKContentWorld.world(name: "Ghostdesk.BugSteps")
    private static func local(_ u: URL) -> Bool {
        if u.isFileURL { return (u.host ?? "").isEmpty }
        return ["http","https"].contains(u.scheme) && ["localhost","127.0.0.1","[::1]","::1"].contains(u.host?.lowercased())
            && u.user == nil && u.password == nil
    }
    func clearRecording() {
        clicks = []
        expected = ""
        prompts[.bug] = nil
        recordedURL = nil
        recordedFolder = nil
        recorderID = nil
        recording = false
        report = ""
    }
    var bugNote: String {
        guard let url = recordedURL else { return "" }
        var address = URLComponents(url: url, resolvingAgainstBaseURL: false)
        address?.query = nil; address?.fragment = nil
        let list = clicks.enumerated().map { index, step in
            "\(index + 1). Click \(step["label"] ?? "") (\(step["css"] ?? ""))"
        }
        return (["Local page " + (address?.string ?? url.lastPathComponent)] + list
            + ["Expected text: " + expected, "Observed: " + (prompts[.bug] ?? ""), report]).joined(separator: "\n")
    }

    func record(_ start: Bool) { runSteps(start ? "start" : "stop") }
    func replay() { runSteps("replay") }

    private func runSteps(_ action: String) {
        guard !busy else { return }
        guard let p = browser, p.win != nil, p.kind == .browser, !p.isAddon,
              let view = p.web?.view, let url = view.url, Self.local(url), let script = Self.script else {
            if action == "stop" { clearRecording() }
            notice = "Open a local file or localhost page in this chat’s browser first."; return
        }
        if action != "start", recorderID != p.id || url != recordedURL {
            if action == "stop" { clearRecording() }
            notice = "The original page changed. Return to it before replaying."; return
        }
        guard action != "replay" || (!recording && !clicks.isEmpty) else { notice = "Record some steps first."; return }
        if action == "start" {
            clearRecording()
            recordedURL = url; recorderID = p.id
            recordedFolder = chat?.cwd ?? (url.isFileURL ? url.deletingLastPathComponent().path : nil)
        }
        busy = true
        notice = ""
        report = ""
        let args: [String: Any] = ["action": action, "steps": clicks,
            "expected": expected.trimmingCharacters(in: .whitespacesAndNewlines), "testing": Desk.hidden]
        view.callAsyncJavaScript(script, arguments: args, in: nil, in: Self.world) { [self, weak p] result in
            busy = false
            recording = false
            guard p != nil, p === browser, view.url == url else {
                notice = "The page changed. Record a fresh set of clicks."; return
            }
            switch result {
            case .failure(let e): notice = e.localizedDescription
            case .success(let value):
                guard let response = value as? [String: Any] else { notice = "The page did not answer."; return }
                if let error = response["error"] as? String { report = error; return }
                if action == "start" {
                    recording = true
                } else if action == "stop" {
                    clicks = response["steps"] as? [[String: String]] ?? []
                    if clicks.isEmpty { notice = "No button clicks recorded." }
                } else {
                    report = response["message"] as? String ?? "No result."
                }
            }
        }
    }
}
