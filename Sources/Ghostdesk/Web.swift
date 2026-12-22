import AppKit
import WebKit

/// The one drawing, shared by every canvas window. Items stay as text, so nothing here can damage one it doesn't understand.
enum Board {
    private static var items: [String: String] = [:], order: [String] = []
    private static var file: URL { WebPane.support.appendingPathComponent("canvas.json") }
    private static var backup: URL { WebPane.support.appendingPathComponent("canvas-backup.json") }
    static var text: String { "[" + order.compactMap { items[$0] }.joined(separator: ",\n") + "]" }

    private static func read(_ u: URL) -> Bool {
        guard let d = try? Data(contentsOf: u), let all = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return false }
        items = [:]; order = []
        for (n, var i) in all.enumerated() {
            let id = i["id"] as? String ?? "old\(n)"
            i["id"] = id
            guard items[id] == nil, let t = try? JSONSerialization.data(withJSONObject: i) else { continue }
            items[id] = String(decoding: t, as: UTF8.self); order.append(id)
        }
        return true
    }
    /// Returns something to tell the user if the file was damaged. The damaged one is kept, never written over.
    static func load() -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { items = [:]; order = []; return nil }
        if read(file) {
            if !order.isEmpty { copy(backup) }
            return nil
        }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        try? fm.moveItem(at: file, to: WebPane.support.appendingPathComponent("canvas-damaged-\(f.string(from: Date())).json"))
        return !items.isEmpty || read(backup) ? "The saved drawing was damaged, so this is the last good copy" : "The saved drawing was damaged. It is kept as canvas-damaged"
    }
    private static var copied = Date.distantPast
    private static func copy(_ to: URL) { try? Data(text.utf8).write(to: to, options: .atomic) }
    static func change(_ set: [String: String], _ del: [String], _ now: [String]) -> Bool {
        if !items.isEmpty, items.keys.allSatisfy(del.contains) { copy(WebPane.support.appendingPathComponent("canvas-cleared.json")) } // still there after a restart
        for id in del { items[id] = nil }
        for (id, t) in set { items[id] = t }
        let listed = Set(now)
        order = (now + order.filter { !listed.contains($0) } + set.keys.filter { !listed.contains($0) && !order.contains($0) }).filter { items[$0] != nil }
        guard (try? Data(text.utf8).write(to: file, options: .atomic)) != nil else { return false }
        if !items.isEmpty, Date().timeIntervalSince(copied) > 60 { copied = Date(); copy(backup) }
        return true
    }
}

/// Canvas, browser and changes panes.
final class WebPane: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let view: WKWebView
    private let host = NSView()
    private let address = NSTextField()
    private lazy var markButton = NSButton(title: "Mark", target: self, action: #selector(markPage))
    private lazy var sendMarkButton = NSButton(title: "Send mark…", target: self, action: #selector(sendMark))
    private(set) var browserInk: BrowserInk?
    private weak var pane: Pane?
    private var ready = false
    private var waiting: [() -> Void] = []
    private var timer: Timer?
    private var onLoad: (id: UUID, done: (String?) -> Void)?
    private var going: WKNavigation?       // the page somebody asked for, so the start page finishing doesn't count
    private var watching: [NSKeyValueObservation] = []
    private var shows: NSObjectProtocol?
    static let support: URL = {
        // The self-check runs a second copy with its own folder, so it never touches the real one.
        let u = ProcessInfo.processInfo.environment["GHOSTDESK_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ghostdesk")
        try? FileManager.default.createDirectory(at: u.appendingPathComponent("pictures"), withIntermediateDirectories: true)
        chmod(u.path, 0o700)
        return u
    }()

    /// The menu and the CLI must pick the same browser, even after a join.
    static func browser(for owner: String?) -> Pane? {
        let browsers = Desk.shared.panes.filter { $0.kind == .browser && !$0.isAddon }
        if let existing = browsers.last(where: { $0.opener == owner }) { return existing }
        // A new chat can issue commands before its conversation log appears.
        // Adopt only its exact session, never a title, shared folder or partial ID.
        guard let owner, Int(owner) != nil,
              let chat = Scan.shared.local.first(where: { $0.id == owner }),
              let log = chat.log, let pending = browsers.last(where: { pane in
                  guard let key = pane.opener, key.hasPrefix("external:") else { return false }
                  let id = String(key.dropFirst("external:".count))
                  if chat.agent == "OpenCode" { return log == "opencode:" + id }
                  return chat.agent == "Codex" && UUID(uuidString: id) != nil && log.hasSuffix("-" + id + ".jsonl")
              }) else { return nil }
        pending.opener = owner
        return pending
    }

    static func make(_ kind: Pane.Kind, cwd: String? = nil, owner: String? = nil) -> Pane {
        let w = WebPane(kind)
        let title = ["canvas": "Canvas", "browser": "Browser", "changes": "Changes"][kind.rawValue]!
        let p = Pane(kind: kind, content: kind == .browser ? w.host : w.view, title: title, cwd: cwd)
        if kind == .browser { p.opener = owner }
        p.web = w
        w.pane = p
        w.begin()
        return p
    }

    /// WebKit pauses requestAnimationFrame in covered windows. Advance only pending
    /// callbacks, once per picture, inside the sandboxed HTML item itself.
    private static let frameForPicture = """
    (() => {
      if (window === top || location.href !== 'about:srcdoc') return;
      // A page with a mistake only looks blank. Tell the board, which tells the AI that drew it.
      const fault = text => parent.postMessage({ ghostdeskError: String(text).slice(0, 300) }, '*');
      addEventListener('error', e => { if (e.message) fault(e.message + (e.lineno ? ' (line ' + e.lineno + ')' : '')); });
      addEventListener('unhandledrejection', e => fault(e.reason?.message ?? e.reason));
      const request = window.requestAnimationFrame.bind(window), cancel = window.cancelAnimationFrame.bind(window);
      const pending = new Map();
      window.requestAnimationFrame = fn => {
        const id = request(t => { if (pending.delete(id)) try { fn(t); } catch (e) { fault(e); throw e; } });
        pending.set(id, fn);
        return id;
      };
      window.cancelAnimationFrame = id => { pending.delete(id); cancel(id); };
      addEventListener('message', event => {
        if (event.source !== parent || event.data !== 'ghostdesk:paint' || !event.ports[0]) return;
        const now = performance.now();
        for (const [id, fn] of [...pending]) {
          if (!pending.delete(id)) continue;
          cancel(id);
          try { fn(now); } catch (error) { fault(error); }
        }
        event.ports[0].postMessage('painted');
      });
    })();
    """

    /// Remembers what went wrong since the page loaded, for `gdesk page errors`. A game can repeat one error
    /// 60 times a second, so the same one is only counted.
    private static let keepErrors = """
    (() => {
      const list = [], text = v => { try { return String(v?.stack ? (String(v.stack).includes(v.message) ? '' : v + '\\n') + v.stack : typeof v === 'object' && v ? JSON.stringify(v) : v); } catch { return '?'; } };
      const add = (what, where = '') => {
        what = what.slice(0, 600);
        const same = list.find(e => e.what === what && e.where === where);
        if (same) same.times++; else if (list.length < 50) list.push({ what, where, times: 1 });
      };
      Object.defineProperty(window, '__gdeskErrors', { value: list });
      addEventListener('error', e => {
        const t = e.target;
        if (t && t !== window) add('Did not load: ' + (t.src || t.href || t.tagName));
        else add(e.error ? text(e.error) : e.message, e.filename ? `${e.filename}:${e.lineno}:${e.colno}` : '');
      }, true);
      addEventListener('unhandledrejection', e => add('Unhandled promise: ' + text(e.reason)));
      const old = console.error;
      console.error = function (...a) { add('console.error: ' + a.map(text).join(' ')); return old.apply(this, a); };
    })();
    """

    private init(_ kind: Pane.Kind) {
        let c = WKWebViewConfiguration()
        // Reusing a browser keeps its session. Opening a new one must never
        // carry cookies or site storage across chats, even on the same site.
        if kind == .browser || Desk.hidden { c.websiteDataStore = .nonPersistent() }
        if kind == .browser {
            c.userContentController.addUserScript(WKUserScript(source: Self.keepErrors, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        if kind == .canvas {
            c.userContentController.addUserScript(WKUserScript(source: Self.frameForPicture,
                                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: c)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.underPageBackgroundColor = NSColor(white: 0.08, alpha: 1)
        if kind != .browser { c.userContentController.add(self, name: "desk"); return }
        view.allowsBackForwardNavigationGestures = true
        watching = [view.observe(\.url) { [weak self] _, _ in self?.label() }, view.observe(\.title) { [weak self] _, _ in self?.label() }]
        view.isInspectable = true
        let bar = NSStackView(frame: NSRect(x: 8, y: 560, width: 782, height: 40))
        bar.autoresizingMask = [.width, .minYMargin]
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.distribution = .fill
        bar.spacing = 5
        for b in [("‹", "Back", #selector(back)), ("›", "Forward", #selector(forward)), ("↻", "Reload", #selector(reload))] {
            let n = NSButton(title: b.0, target: self, action: b.2)
            n.isBordered = false
            n.toolTip = b.1
            n.font = .systemFont(ofSize: 20)
            n.widthAnchor.constraint(equalToConstant: 26).isActive = true
            bar.addArrangedSubview(n)
            bar.setVisibilityPriority(.detachOnlyIfNecessary, for: n)
        }
        address.setContentHuggingPriority(.defaultLow, for: .horizontal)
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        address.usesSingleLineMode = true
        address.placeholderString = "Web address or search"
        address.bezelStyle = .roundedBezel
        address.font = .systemFont(ofSize: 13)
        address.target = self
        address.action = #selector(goTyped)
        bar.addArrangedSubview(address)
        if let pen = NSImage(systemSymbolName: "pencil.tip", accessibilityDescription: "Mark Page") {
            markButton.image = pen
            markButton.imagePosition = .imageOnly
        }
        markButton.toolTip = "Show or hide drawing tools and marks (Control-Command-M)"
        sendMarkButton.toolTip = "Choose a chat to send the selected mark to"
        for button in [sendMarkButton, markButton] {
            button.controlSize = .small
            bar.addArrangedSubview(button)
            button.isHidden = true
        }
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 560)
        view.autoresizingMask = [.width, .height]
        host.addSubview(view)
        host.addSubview(bar)
    }

    private func begin() {
        guard let pane else { return }
        switch pane.kind {
        case .browser: view.loadHTMLString("<style>body{background:#14171c;color:#aab4bd;font:18px -apple-system;display:grid;place-items:center;height:90vh}</style>Type an address above, or ask an AI to open a page.", baseURL: nil)
        default:
            let f = Bundle.main.resourceURL!.appendingPathComponent("web/\(pane.kind.rawValue).html")
            view.loadFileURL(f, allowingReadAccessTo: f.deletingLastPathComponent())
        }
        if pane.kind == .changes {
            shows = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] n in
                if let self, n.object as? NSWindow === self.view.window { self.follow() }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        browserInk?.reset()
        browserInk = nil
        if let shows { NotificationCenter.default.removeObserver(shows) }
        watching = []
        gone = true
        waiting.forEach { $0() }; waiting = []
        finishBrowse("That browser was closed.")
        endQuestion?()
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.stopLoading()
        // Timers can hold on to it for a while, and a closed page must not keep playing or loading things.
        view.navigationDelegate = nil
        view.loadHTMLString("", baseURL: nil)
    }

    // MARK: Browser

    @objc private func markPage() { browserInk?.toggle() }
    @objc private func sendMark() { browserInk?.sendMenu(from: sendMarkButton) }

    func webView(_ w: WKWebView, didCommit navigation: WKNavigation!) {
        // Add-ons are identified after pane creation, before the first page commits.
        guard let pane, pane.kind == .browser, !pane.isAddon, !gone else { return }
        if let browserInk { browserInk.reset(); return }
        markButton.isHidden = false
        let ink = BrowserInk(view: w) { id, message, done in
            // Only exact chat numbers from the native menu, never a name or page text.
            guard id.range(of: #"\Ag?[1-9][0-9]{0,11}\z"#, options: .regularExpression) != nil else {
                done("Pick an open chat to send this mark to.")
                return
            }
            Server.shared.deliver(message, to: id, done)
        }
        ink.onChange = { [weak self] active in self?.sendMarkButton.isHidden = !active }
        browserInk = ink
    }

    @objc private func back() { view.goBack() }
    @objc private func forward() { view.goForward() }
    @objc private func reload() { view.reload() }
    @objc private func goTyped() { go(address.stringValue); view.window?.makeFirstResponder(view) }

    static func url(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.hasPrefix("/") || t.hasPrefix("~") { return URL(fileURLWithPath: (t as NSString).expandingTildeInPath) }
        if t.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil {
            guard let u = URL(string: t), u.isFileURL || (["http", "https"].contains(u.scheme?.lowercased() ?? "") && u.host?.isEmpty == false) else { return nil }
            return u
        }
        if let u = URL(string: "http://" + t), ["localhost", "127.0.0.1", "[::1]", "::1"].contains(u.host?.lowercased() ?? "") { return u }
        if t.contains("."), !t.contains(" ") { return URL(string: "https://" + t) }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: t)]
        return c.url
    }
    private func finishBrowse(_ error: String?) {
        let pending = onLoad
        onLoad = nil
        pending?.done(error)
    }
    func go(_ s: String, _ done: ((String?) -> Void)? = nil) {
        guard let u = Self.url(s) else {
            let why = "Enter a web address, local file or search."
            if let done { done(why) } else { name(why) }
            return
        }
        // Each caller gets its own answer, even if two chats open pages in quick succession.
        finishBrowse("Another page interrupted this request.")
        if let done {
            let id = UUID()
            onLoad = (id, done)
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                guard self?.onLoad?.id == id else { return }
                self?.finishBrowse("The page is still loading after 20 seconds. Try gdesk page look.")
            }
        }
        if u.isFileURL, !FileManager.default.fileExists(atPath: u.path) { explain("There is no file at \(u.path)", u); return }
        going = u.isFileURL ? view.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent()) : view.load(URLRequest(url: u))
    }

    private func name(_ t: String) { pane?.title = t; pane?.win?.refreshLabels() }
    private func label() {
        guard pane?.kind == .browser, let u = view.url, u.absoluteString != "about:blank" else { return }
        if address.currentEditor() == nil { address.stringValue = u.isFileURL ? u.path : u.absoluteString }
        name(view.title.flatMap { $0.isEmpty ? nil : $0 } ?? u.host ?? u.lastPathComponent)
    }

    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) { started = Date() }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        ready = true
        if pane?.kind == .canvas { // the saved drawing goes in before anything new is drawn
            let note = others.isEmpty ? Board.load() : nil
            call("load(s, note)", ["s": Board.text, "note": note ?? ""])
        }
        waiting.forEach { $0() }; waiting = []
        if pane?.kind == .changes { shown = nil; last = ""; loadChanges() }
        loaded(n)
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {
        guard going == nil || n === going else { return }
        ready = true // part of it is showing
        waiting.forEach { $0() }; waiting = []
        loaded(n)
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        guard !gone, going == nil || n === going else { return }
        let e = e as NSError
        // Stopped, or it turned into a download: the page that was there stays.
        if e.code == NSURLErrorCancelled || (e.domain == "WebKitErrorDomain" && e.code == 102) {
            if pane?.kind == .browser { ready = true; waiting.forEach { $0() }; waiting = [] }
            if e.code == NSURLErrorCancelled { finishBrowse("Navigation was cancelled.") }
            loaded(n); return
        }
        guard pane?.kind == .browser, let u = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? w.url else { finishBrowse(e.localizedDescription); return }
        let here = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(u.host?.lowercased() ?? "") && e.code == NSURLErrorCannotConnectToHost
        explain(here ? "Nothing is running at \(u.host!)\(u.port.map { ":\($0)" } ?? "")." : e.localizedDescription, u)
    }
    private func loaded(_ n: WKNavigation?) {
        guard going == nil || n === going else { return }
        going = nil
        let id = onLoad?.id
        run("", [:]) { [weak self] _, _ in // a trip to the page and back, so its title is here too
            guard let self, onLoad?.id == id else { return }
            label(); finishBrowse(nil)
        }
    }
    /// A plain page that says what went wrong. It keeps the address, so Reload tries again.
    private func explain(_ why: String, _ u: URL) {
        func safe(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
        going = view.loadSimulatedRequest(URLRequest(url: u), responseHTML: """
        <meta charset=utf-8><title>Could not load: \(safe(why))</title><style>body{background:#14171c;color:#d5dce2;font:18px/1.5 -apple-system;max-width:560px;margin:18vh auto;padding:0 24px;overflow-wrap:anywhere}p{color:#9aa5af}</style>
        <h2>This page could not load</h2>\(safe(why))<p>\(safe(u.absoluteString))</p>
        """)
    }
    private var crashed = Date.distantPast
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        guard !gone else { return }
        if pane?.kind != .browser { ready = false; begin(); return }
        browserInk?.reset()
        ready = false
        endQuestion?()
        if Date().timeIntervalSince(crashed) < 30 { explain("The page keeps crashing.", w.url ?? URL(string: "about:blank")!) }
        else {
            going = w.reload()
            if going == nil { finishBrowse("The page stopped before it loaded. Try opening it again."); begin() }
        }
        crashed = Date()
    }

    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler done: @escaping (WKNavigationActionPolicy) -> Void) {
        let u = a.request.url, scheme = u?.scheme?.lowercased() ?? ""
        guard pane?.kind == .browser else {
            // These panes can save files and message chats, so no other page may ever take their place (say, a link dropped on them).
            let main = a.targetFrame?.isMainFrame ?? true
            done(main ? (u?.isFileURL == true && u?.deletingLastPathComponent().lastPathComponent == "web" && u?.path.hasPrefix(Bundle.main.resourcePath!) == true ? .allow : .cancel)
                      : (["about", "data", "http", "https"].contains(scheme) ? .allow : .cancel))
            return
        }
        if a.shouldPerformDownload { done(.download); return }
        if ["http", "https", "file", "about", "data", "blob", "javascript"].contains(scheme) { done(.allow); return }
        done(.cancel)
        if ["mailto", "tel"].contains(scheme), let u, a.navigationType == .linkActivated, !aiIsDriving { NSWorkspace.shared.open(u) }
        else { tell("The page tried to open another app (\(scheme) link), which was not allowed.") }
    }

    // MARK: Downloads

    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler done: @escaping (WKNavigationResponsePolicy) -> Void) {
        let file = (r.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        done(r.canShowMIMEType && !file ? .allow : pane?.kind == .browser ? .download : .cancel)
    }
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    private var saving: [ObjectIdentifier: URL] = [:]
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename n: String, completionHandler done: @escaping (URL?) -> Void) {
        let fm = FileManager.default
        let dir = ProcessInfo.processInfo.environment["GHOSTDESK_HOME"] != nil ? Self.support.appendingPathComponent("downloads") : fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let clean = (n as NSString).lastPathComponent as NSString
        var u = dir.appendingPathComponent(clean as String), k = 2
        while fm.fileExists(atPath: u.path) || saving.values.contains(u) {
            u = dir.appendingPathComponent("\(clean.deletingPathExtension) \(k)" + (clean.pathExtension.isEmpty ? "" : "." + clean.pathExtension)); k += 1
        }
        saving[ObjectIdentifier(d)] = u
        downloading += 1
        done(u)
    }
    func downloadDidFinish(_ d: WKDownload) {
        downloading -= 1
        guard var u = saving.removeValue(forKey: ObjectIdentifier(d)) else { return }
        var v = URLResourceValues() // macOS then checks it before it is opened, like any other download
        v.quarantineProperties = [kLSQuarantineAgentNameKey as String: "Ghostdesk", kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        try? u.setResourceValues(v)
        tell("Downloaded to \(u.path)")
        name("Downloaded " + u.lastPathComponent)
    }
    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        if saving.removeValue(forKey: ObjectIdentifier(d)) != nil { downloading -= 1 }
        tell("The download failed: \(e.localizedDescription)")
        name("Download failed: " + e.localizedDescription)
    }

    // MARK: Questions from the page (alert, confirm, prompt, choose a file)

    private var question: String?
    private var endQuestion: (() -> Void)?
    /// The user gets a sheet on this window. An AI gets "no" at once and is told how to say yes, so it never hangs.
    private func ask(_ text: String, _ frame: WKFrameInfo, field: String? = nil, cancel: Bool = true, _ done: @escaping (String?) -> Void) {
        if aiIsDriving || view.window == nil {
            tell(!cancel ? "The page said: \(text)" : field != nil
                ? "The page asked: \(text)\nIt got no answer. To answer, first run: gdesk page js 'window.prompt = () => \"ANSWER\"' and then do that again."
                : "The page asked: \(text)\nIt was told no. To say yes, first run: gdesk page js 'window.confirm = () => true' and then do that again.")
            done(nil); return
        }
        let a = NSAlert(), box = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        a.messageText = String(text.prefix(600))
        a.informativeText = frame.securityOrigin.host.isEmpty ? "" : "From " + frame.securityOrigin.host
        a.addButton(withTitle: "OK")
        if cancel { a.addButton(withTitle: "Cancel") }
        if let field { box.stringValue = field; a.accessoryView = box; a.window.initialFirstResponder = box }
        let once = asking(text, done)
        a.beginSheetModal(for: view.window!) { r in once(r == .alertFirstButtonReturn ? box.stringValue : nil) }
    }
    /// WebKit must get exactly one answer, even if the pane is closed while the question is up.
    private func asking<T>(_ text: String, _ done: @escaping (T?) -> Void) -> (T?) -> Void {
        var open = true
        let once: (T?) -> Void = { [weak self] v in
            guard open else { return }
            open = false; self?.question = nil; self?.endQuestion = nil
            done(v)
        }
        question = text
        endQuestion = { [weak self] in
            if let w = self?.view.window, let s = w.attachedSheet { w.endSheet(s) }
            once(nil)
        }
        return once
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping () -> Void) {
        ask(m, f, cancel: false) { _ in done() }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (Bool) -> Void) {
        ask(m, f) { done($0 != nil) }
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt m: String, defaultText t: String?, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping (String?) -> Void) {
        ask(m, f, field: t ?? "", done)
    }
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler done: @escaping ([URL]?) -> Void) {
        if aiIsDriving || w.window == nil {
            let u = filling.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
            if let u, FileManager.default.fileExists(atPath: u.path) { done([u]) }
            else { tell("The page wants a file. Give it one with: gdesk page fill N /full/path"); done(nil) }
            return
        }
        let o = NSOpenPanel()
        o.allowsMultipleSelection = p.allowsMultipleSelection
        o.canChooseDirectories = p.allowsDirectories
        let once = asking("choose a file", done)
        o.beginSheetModal(for: w.window!) { r in once(r == .OK ? o.urls : nil) }
    }
    // Links that want a new window open in this one.
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if a.targetFrame == nil, pane?.kind == .browser, a.request.url?.absoluteString.isEmpty == false { w.load(a.request) }
        return nil
    }

    // MARK: Talking to the page

    private var gone = false
    private var started = Date.distantPast  // when the page now loading began
    private var downloading = 0
    private var driving = 0, drove = Date.distantPast // an AI is using this page right now, or just was
    private var filling: String?            // what the AI is typing, in case the box wants a file
    private var news: [String] = []         // things the AI should hear about with its next answer
    private var aiIsDriving: Bool { Desk.hidden || onLoad != nil || driving > 0 || (Date().timeIntervalSince(drove) < 5 && view.window?.isKeyWindow != true) }
    private func tell(_ s: String) { if aiIsDriving { news.append(s) } }

    func call(_ js: String, _ args: [String: Any] = [:], _ done: @escaping (Any?, String?) -> Void = { _, _ in }) {
        if gone { done(nil, "That window was closed."); return }
        guard ready else { waiting.append { [weak self] in self.map { $0.call(js, args, done) } ?? done(nil, "That window was closed.") }; return }
        guard pane?.kind == .browser else { run(js, args, done); return }
        if let question { done(nil, "The page is waiting for your answer: \(question)"); return }
        let what = args["what"] as? String ?? "js"
        driving += 1
        filling = what == "fill" ? args["value"] as? String : nil
        var open = true
        let finish = { [weak self] (v: Any?, e: String?) in
            guard open else { return }
            open = false
            guard let self else { done(nil, "That window was closed."); return }
            driving -= 1; drove = Date(); filling = nil
            let extra = news.joined(separator: "\n")
            if extra.isEmpty { done(v, e) }
            else if let e { news = []; done(nil, e + "\n" + extra) }
            else if v == nil || v is String { news = []; done([v as? String ?? "", extra].filter { !$0.isEmpty }.joined(separator: "\n"), nil) }
            else { done(v, nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 40) { finish(nil, "The page did not answer in 40 seconds.") }
        settle { [weak self] in
            guard let self, !gone else { finish(nil, nil); return }
            let was = view.url
            run(js, args) { [weak self] v, e in
                if ["look", "text", "scroll"].contains(what) { finish(v, e); return }
                // Give a click time to start loading a page, then wait for that page.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    self?.settle {
                        guard let self, let now = self.view.url, now != was, e == nil, what != "js", let s = v as? String else { finish(v, e); return }
                        finish("\(s)\nNow on: \(self.view.title ?? "")\n\(now.absoluteString)", nil)
                    } ?? finish(nil, nil)
                }
            }
        }
    }
    /// Waits for the page and any download, but not forever: some pages never finish loading.
    private func settle(_ then: @escaping () -> Void) {
        if gone || (!view.isLoading && downloading == 0) || Date().timeIntervalSince(started) > 10 { then(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self.map { $0.settle(then) } ?? then() }
    }
    private func run(_ js: String, _ args: [String: Any], _ done: @escaping (Any?, String?) -> Void) {
        view.callAsyncJavaScript(js, arguments: args, in: nil, in: .page) { r in
            switch r {
            case .success(let v): let o = v as? NSObject; done(o is NSNull ? nil : o, nil) // undefined and null both mean nothing
            case .failure(let e):
                done(nil, ((e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String) ?? e.localizedDescription)
            }
        }
    }

    func picture(sharing: Bool = false, _ done: @escaping (Data?) -> Void) {
        if gone { done(nil); return }
        guard ready else { waiting.append { [weak self] in self.map { $0.picture(sharing: sharing, done) } ?? done(nil) }; return }
        switch pane?.kind {
        case .browser: settle { [weak self] in self.map { $0.snap(done) } ?? done(nil) }
        case .changes: loadChanges(force: true) { [weak self] in self.map { $0.snap(done) } ?? done(nil) }
        case .canvas:
            call("await preparePicture(sharing)", ["sharing": sharing]) { [weak self] _, error in
                guard let self, error == nil else { done(nil); return }
                self.snap { data in self.call("endPicture()"); done(data) }
            }
        default: snap(done)
        }
    }
    /// A picture of a few canvas items, filling the frame. The board goes back to how the user had it.
    func picture(of ids: [String], _ done: @escaping (Data?, String?) -> Void) {
        if gone { done(nil, nil); return }
        guard ready else { waiting.append { [weak self] in self.map { $0.picture(of: ids, done) } ?? done(nil, nil) }; return }
        call("await frame(ids)", ["ids": ids]) { [weak self] _, e in
            guard let self, e == nil else { done(nil, e); return }
            self.snap { d in self.call("unframe()"); done(d, nil) }
        }
    }
    private func snap(_ done: @escaping (Data?) -> Void) {
        let c = WKSnapshotConfiguration()
        c.afterScreenUpdates = false // true never returns while the window is covered up
        view.takeSnapshot(with: c) { img, _ in
            done(img?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?.representation(using: .png, properties: [:]))
        }
    }

    static func save(_ d: Data) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd-HHmmss-SSS"
        return (try? writePicture(d, prefix: f.string(from: Date()))) ?? ""
    }

    // A chat and a user can take pictures in the same millisecond.
    static func writePicture(_ data: Data, prefix: String) throws -> String {
        let file = support.appendingPathComponent("pictures/\(prefix)-\(UUID().uuidString).png")
        let fd = Darwin.open(file.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
        return file.path
    }

    /// The other open canvas windows. They all show the same board.
    private var others: [WebPane] { Desk.shared.panes.compactMap { $0.kind == .canvas && $0.web !== self ? $0.web : nil } }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        // Pages an AI puts on the canvas run in sandboxed frames and must not reach the app.
        guard m.frameInfo.isMainFrame, let b = m.body as? [String: Any], let op = b["op"] as? String else { return }
        if pane?.kind == .changes, op != "chats" {
            if op == "file", let n = b["name"] as? String { open(n) }
            if op == "review", let to = b["to"] as? String, let text = b["text"] as? String, !text.isEmpty {
                Server.shared.deliver(text, to: to) { [weak self] err in self?.call("sendResult(t)", ["t": err ?? ""]) }
            }
            return
        }
        switch op {
        case "save":
            guard let set = b["set"] as? [String: String], let del = b["del"] as? [String], let order = b["order"] as? [String] else { return }
            if !Board.change(set, del, order) { call("say(t, 8000)", ["t": "This drawing could not be saved. Is the disk full?"]) }
            others.forEach { $0.call("merge(set, del, order)", ["set": set, "del": del, "order": order]) }
        case "chats":
            Scan.shared.everyone { [weak self] all in
                let list = all.filter { $0.agent != "shell" && ($0.place == "Ghostdesk" || $0.ghosttyId != nil) }.map { ["id": $0.id, "name": $0.name] }
                self?.call("chats(l)", ["l": list])
            }
        case "send":
            guard let to = b["to"] as? String else { return }
            let text = b["text"] as? String ?? ""
            picture(sharing: true) { [weak self] d in
                guard let d else { self?.call("sendResult(t)", ["t": "Could not take the picture"]); return }
                let path = Self.save(d)
                guard !path.isEmpty else { self?.call("sendResult(t)", ["t": "Could not save the picture"]); return }
                let msg = "\(text.isEmpty ? "Look at my drawing" : text)\nMy drawing: \(path)\n(Live board: gdesk canvas read. Draw with gdesk draw.)"
                Server.shared.deliver(msg, to: to) { err in self?.call("sendResult(t)", ["t": err ?? ""]) }
            }
        default: break
        }
    }

    // MARK: Changes

    private var shown: String?              // the folder now on screen
    private var last = "", root = ""
    private var fresh: Set<String> = []
    private var looking = false
    private static let gitQueue = DispatchQueue(label: "changes")

    /// Looks again every few seconds, only while the user can see it.
    private func follow() {
        let on = view.window?.occlusionState.contains(.visible) == true
        if on, timer == nil {
            loadChanges()
            timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in self?.loadChanges() }
        } else if !on { timer?.invalidate(); timer = nil }
    }

    /// Enough of git's answer to show, so a giant change can't fill the memory. nil means git said no.
    private static func git(_ args: [String], in dir: String, most: Int = 3_000_000) -> (text: String, cut: Bool)? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        // Without the lock setting, looking could get in the way of an AI's own commit.
        p.arguments = ["--no-optional-locks", "-C", dir, "-c", "core.quotepath=off"] + args
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let kill = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: kill)
        var d = Data()
        while d.count <= most, let c = try? out.fileHandleForReading.read(upToCount: 1 << 16), !c.isEmpty { d.append(c) }
        let cut = d.count > most
        if cut { p.terminate(); try? out.fileHandleForReading.close() }
        p.waitUntilExit()
        kill.cancel()
        return cut || p.terminationStatus == 0 ? (String(decoding: d.prefix(most), as: UTF8.self), cut) : nil
    }

    func loadChanges(force: Bool = false, _ done: @escaping () -> Void = {}) {
        guard let dir = pane?.cwd, !gone, ready, force || shown != dir || view.window?.occlusionState.contains(.visible) == true else { done(); return }
        if looking { // one at a time, but a new folder or a picture still gets its turn
            if force || shown != dir { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self.map { $0.loadChanges(force: force, done) } ?? done() } } else { done() }
            return
        }
        looking = true
        Self.gitQueue.async { [weak self] in
            let top = Self.git(["rev-parse", "--show-toplevel"], in: dir)?.text.trimmingCharacters(in: .newlines) ?? ""
            var diff = (text: "", cut: false), new: [[String: String]] = [], big: [String] = []
            if !top.isEmpty {
                // Before the first commit, compare with git's name for an empty folder.
                let base = Self.git(["rev-parse", "-q", "--verify", "HEAD"], in: top) == nil ? "4b825dc642cb6eb9a060e54bf8d69288fbee4904" : "HEAD"
                let ask = ["diff", base, "--no-color", "--no-ext-diff", "-M", "--src-prefix=a/", "--dst-prefix=b/"]
                diff = Self.git(ask, in: top) ?? diff
                if diff.cut { // leave out the giants, so one generated file doesn't hide everything else
                    big = (Self.git(["diff", base, "--numstat", "--no-renames", "-z"], in: top)?.text ?? "").split(separator: "\0").compactMap {
                        let f = $0.split(separator: "\t", maxSplits: 2)
                        return f.count == 3 && (Int(f[0]) ?? 0) + (Int(f[1]) ?? 0) > 5000 ? String(f[2]) : nil
                    }
                    if !big.isEmpty { diff = Self.git(ask + ["--", "."] + big.prefix(200).map { ":(exclude,literal,top)" + $0 }, in: top) ?? diff }
                }
                for (n, f) in (Self.git(["ls-files", "--others", "--exclude-standard", "-z"], in: top)?.text ?? "").split(separator: "\0").enumerated() {
                    var s = stat()
                    if n < 500 { lstat(top + "/" + f, &s) }
                    new.append(["name": String(f), "stamp": "\(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec)"])
                }
            }
            DispatchQueue.main.async { self.map { $0.showChanges(dir, top, diff.text, diff.cut, big, new, done) } ?? done() }
        }
    }
    private func showChanges(_ dir: String, _ top: String, _ diff: String, _ cut: Bool, _ big: [String], _ new: [[String: String]], _ done: @escaping () -> Void) {
        looking = false
        shown = dir
        let key = ([dir, top, diff] + big + new.map { $0["name"]! + "\0" + $0["stamp"]! }).joined(separator: "\0")
        guard !gone, key != last else { done(); return }
        last = key; root = top
        fresh = Set(new.map { $0["name"]! })
        let short = ((top.isEmpty ? dir : top) as NSString).lastPathComponent
        let n = (diff.isEmpty ? 0 : diff.components(separatedBy: "\ndiff --git ").count) + big.count + new.count
        name("Changes · \(short)" + (top.isEmpty ? "" : n == 0 ? ": none" : ": \(n)\(cut ? "+" : "") file\(n == 1 ? "" : "s")"))
        let problem = !top.isEmpty ? "" : FileManager.default.fileExists(atPath: dir) ? "\(dir) is not a git project, so there are no changes to show." : "There is no folder at \(dir)."
        run("show(diff, fresh, dir, problem, cut, big)", ["diff": diff, "big": big, "fresh": new, "dir": (top as NSString).abbreviatingWithTildeInPath, "problem": problem, "cut": cut]) { _, _ in done() }
    }

    /// Reads a new file for the page. Only names git just listed, and never through a link to somewhere else.
    private func open(_ n: String) {
        guard fresh.contains(n) else { return }
        let path = root + "/" + n
        Self.gitQueue.async { [weak self] in
            var s = stat(), text = "", note = ""
            if n.hasSuffix("/") { note = "A folder with its own git project." }
            else if lstat(path, &s) != 0 { note = "This file is gone." }
            else if s.st_mode & S_IFMT == S_IFLNK { note = "A link to " + ((try? FileManager.default.destinationOfSymbolicLink(atPath: path)) ?? "somewhere else") }
            else if s.st_mode & S_IFMT != S_IFREG { note = "Not a normal file." }
            else {
                let d = (try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)).read(upToCount: 500_000)) ?? Data()
                if d.contains(0) { note = "Not a text file, so there is nothing to read here." }
                else { text = String(decoding: d, as: UTF8.self); if s.st_size > 500_000 { note = "The rest of this file is too long to show." } }
            }
            DispatchQueue.main.async { self?.call("file(n, text, note)", ["n": n, "text": text, "note": note]) }
        }
    }
}
