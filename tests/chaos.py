#!/usr/bin/env python3
"""Random clicks, chats, drawings and sudden exits in a hidden copy of the app, checking after every step that it still makes sense.
  tests/chaos.py [SEED] [STEPS]     the same seed always does the same things
  tests/chaos.py leaks              what is left after 100 chats are opened and closed
  tests/chaos.py busy               how much processor time 5 busy chats take
It starts and stops its own copy, so it never touches open chats."""
import json, os, random, re, shutil, signal, socket, subprocess, sys, tempfile, time, glob

TOP = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
HOME = tempfile.mkdtemp(prefix="gdesk-chaos.", dir="/tmp")
CMD, SHIFT = 1 << 20, 1 << 17


class Broken(Exception):
    pass


def ask(op, fine=False, **kw):
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(15)
    data = b""
    try:
        s.connect(HOME + "/gdesk.sock")
        s.sendall(json.dumps({"op": op, **kw}).encode() + b"\n")
        while chunk := s.recv(65536):
            data += chunk
    except OSError as e:
        raise Broken(f"no answer to {op}: {e}")
    finally:
        s.close()
    if not data:
        raise Broken(f"empty answer to {op}")
    r = json.loads(data)
    if "error" in r and not fine:
        raise Broken(f"{op} {kw}: {r['error']}")
    return r.get("ok")


def until(f, seconds=8):
    end = time.time() + seconds
    while not (v := f()) and time.time() < end:
        time.sleep(0.05)
    return v


def state():
    return ask("test-state")["windows"]


def problem(want):
    """What is wrong with the window list right now, or None."""
    windows = state()
    seen = [p["id"] for w in windows for p in w["panes"]]
    if sorted(seen) != sorted(want):
        return f"panes {sorted(seen)}, expected {sorted(want)}"
    for w in windows:
        ids, shown = [p["id"] for p in w["panes"]], [p for p in w["panes"] if p["shown"]]
        if not ids:
            return "a window with nothing in it"
        if w["focused"] not in ids:
            return f"window {ids} thinks {w['focused']} is current"
        if w["zoomed"] and (w["zoomed"] not in ids or [p["id"] for p in shown] != [w["zoomed"]]):
            return f"window {ids} fills with {w['zoomed']} but shows {[p['id'] for p in shown]}"
        if not w["zoomed"] and len(shown) != len(ids):
            return f"window {ids} hides something"
        if not next(p for p in w["panes"] if p["id"] == w["focused"])["shown"]:
            return f"window {ids}: {w['focused']} has the typing but can't be seen"
        if w["glow"]:
            return f"window {ids} is still glowing"
        x, y, wide, high = w["frame"]
        for i, p in enumerate(shown):
            a = p["box"]
            if a[2] < 0 or a[3] < 0 or a[0] < x - 1 or a[1] < y - 1 or a[0] + a[2] > x + wide + 1 or a[1] + a[3] > y + high + 1:
                return f"{p['id']} is outside its window: {a} in {w['frame']}"
            for q in shown[i + 1:]:
                b = q["box"]
                if min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0]) > 1 and min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]) > 1:
                    return f"{p['id']} and {q['id']} overlap"
    listed = {int(c["id"]): c.get("window") for c in ask("who") if c["in"] == "Ghostdesk"}
    real = {p["id"]: n + 1 for n, w in enumerate(windows) for p in w["panes"] if p["kind"] == "chat"}
    return None if listed == real else f"gdesk who says {listed}, the windows say {real}"


class Chaos:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.kinds = {p["id"]: p["kind"] for w in state() for p in w["panes"]}
        self.page = os.path.join(HOME, "page.html")
        open(self.page, "w").write("<title>P</title><input aria-label=n><button onclick='document.body.append(1)'>Go</button>")

    def pick(self, kind=None):
        some = sorted(i for i, k in self.kinds.items() if kind in (None, k))
        return self.r.choice(some) if some else None

    def add(self, i, kind="chat"):
        self.kinds[int(i)] = kind

    def type(self, i, text):
        ask("send", to=str(i), text=text)

    # Each one makes a change and keeps `kinds` right.
    def open(self):
        if len(self.kinds) < 12:
            near = self.pick("chat")
            self.add(ask("new", **{"from": near or 0, self.r.choice(["join", "tab", "none"]): True}))
    def close(self):
        if i := self.pick():
            ask("close", to=str(i)); del self.kinds[i]
    def join(self):
        a, b = self.pick(), self.pick()
        if a: ask("join", fine=True, to=str(a), text=str(b))
    def split(self):
        if i := self.pick(): ask("split-off", to=str(i))
    def resize(self):
        if i := self.pick(): ask("test-size", to=i, w=self.r.choice([320, 450, 700, 1300, 3000]), h=self.r.choice([200, 300, 500, 1000]))
    def zoom(self):
        if i := self.pick("chat"): ask("test-key", to=i, code=36, text="\r", mods=CMD | SHIFT)
    def halves(self):
        if i := self.pick("chat"): ask("test-key", to=i, code=self.r.choice([30, 33]), text=self.r.choice("[]"), mods=CMD)
    def drag(self):
        bars = {p["id"]: p for w in state() if len(w["panes"]) > 1 for p in w["panes"] if p["shown"]} # alone, it has no header to drag
        if i := self.pick():
            if i not in bars: return
            p = bars[i]
            x, y, w, h = p["box"]
            ask("test-mouse", to=i, text="down", x=x + w / 3, y=y + h - 14)
            for _ in range(3): ask("test-mouse", fine=True, text="drag", x=self.r.randrange(1400), y=self.r.randrange(900))
            ask("test-mouse", fine=True, text="up", x=self.r.randrange(1400), y=self.r.randrange(900))
    def flood(self):
        if i := self.pick("chat"): self.type(i, "seq 200000")
    def wide(self):
        if i := self.pick("chat"): self.type(i, "yes '日本語👩‍👩‍👧é\u0301\u202eabc🇺🇸' | head -5000")
    def codes(self):  # colors, titles, cursor moves, half of a sequence, a bell
        if i := self.pick("chat"): self.type(i, r"printf '\e[?1049h\e[999;999H\e]0;t\a\e]11;#0b2a4a\a\e[31m\a\e[?1049l\e['")
    def binary(self):
        if i := self.pick("chat"): self.type(i, "head -c 30000 /bin/ls; printf '\\ec'")
    def keys(self):
        if i := self.pick("chat"): ask("key", to=str(i), text=self.r.choice(["ctrl+c", "enter", "up", "ctrl+u", "tab", "escape"]))
    def look(self):
        if i := self.pick(): ask("shot", fine=True, to=str(i)); ask("read", fine=True, to=str(i), all=True)
    def leave(self):  # the chat ends by itself, politely or not
        if i := self.pick("chat"):
            ask("key", to=str(i), text="ctrl+c")
            self.type(i, self.r.choice(["exit", "kill -9 $$", "seq 50000; exit 3"])); del self.kinds[i]
    def brief(self):  # over in under a second (under a quarter, Ghostty keeps it open on purpose to say why)
        if len(self.kinds) < 12:
            i = int(ask("new", run="sleep 0.4; exit")); self.gone(i)
    def gone(self, i):
        if not until(lambda: all(p["id"] != i for w in state() for p in w["panes"])): raise Broken(f"{i} ended but is still open")
    def draw(self):
        n = self.r.randrange(9)
        ask("draw", fine=True, items=[self.r.choice([{"type": "rect", "id": f"r{n}", "label": "é👋" * n}, {"type": "text", "text": "x" * 500 * n}, {"type": "remove", "id": f"r{n}"},
                                          {"type": "diagram", "nodes": ["a", "b"], "edges": [["a", "b"]]}, {"type": "rect", "x": -1e9, "w": 1e9}])])
        self.web("canvas")
    def wipe(self): ask("canvas-clear"); self.web("canvas")
    def browse(self): ask("browse", text=self.page); self.web("browser")
    def click(self):
        if self.pick("browser"): ask("page", text="look"); ask("page", text="click", ref="2")
    def changes(self): ask("changes", cwd=self.r.choice([TOP, HOME, "/nope"])); self.web("changes")
    def web(self, kind):
        for v in ask("views"): self.add(v["id"], v["kind"])

    def step(self):
        what = self.r.choice([self.open] * 4 + [self.join] * 3 + [self.split, self.resize, self.zoom, self.drag, self.leave] * 2
                             + [self.close, self.halves, self.flood, self.wide, self.codes, self.binary, self.keys, self.look, self.brief,
                                self.draw, self.wipe, self.browse, self.click, self.changes])
        what()
        return what.__name__


def left(pid):
    """Programs still running under the app, not counting WebKit's own helpers."""
    return subprocess.run(["pgrep", "-lP", str(pid)], capture_output=True, text=True).stdout.split("\n")[:-1]


def chaos(pid, seed, steps):
    c, done = Chaos(seed), []
    try:
        for n in range(steps):
            done.append(c.step())
            if not until(lambda: problem(c.kinds) is None):
                raise Broken(problem(c.kinds))
        for i in list(c.kinds): ask("close", to=str(i))
        c.kinds = {}
        if not until(lambda: not left(pid)): raise Broken(f"left running: {left(pid)}")
        if state(): raise Broken("windows left open")
    except Broken as e:
        if "timed out" in str(e): subprocess.run(["sample", str(pid), "1", "-file", HOME + "/stuck.txt"], capture_output=True)
        sys.exit(f"FAIL  random use, seed {seed}, step {len(done)}: {e}\n      the last steps: {' '.join(done[-12:])}\n      the app's own words: {open(HOME + '/log').read()[-600:]}")
    print(f"ok    {steps} random steps, seed {seed}")


def size(pid):
    m = re.search(r"phys_footprint: ([\d.]+) (\w+)", subprocess.run(["footprint", str(pid)], capture_output=True, text=True).stdout)
    return float(m[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m[2]]


def objects(pid):
    out = subprocess.run(["heap", str(pid)], capture_output=True, text=True).stdout
    return {k: sum(int(l.split()[0]) for l in out.splitlines() if re.search(rf"\b{k}\b", l)) for k in ("TermView", "Pane", "ChatWindow", "NSWindow", "WebPane", "WKWebView")}


def files(pid):
    return len(subprocess.run(["lsof", "-p", str(pid)], capture_output=True, text=True).stdout.splitlines())


def threads(pid):
    return len(subprocess.run(["ps", "-M", str(pid)], capture_output=True, text=True).stdout.splitlines()) - 1


def too_much(a, b):
    grew = {k: b[k] - a[k] for k in a}
    return b["programs"] > a["programs"] or any(grew[k] > 5 for k in ("files", "threads", "TermView", "Pane", "ChatWindow", "NSWindow", "WebPane", "WKWebView")) or grew["MB"] > 60


def leaks(pid):
    def around(n):
        for _ in range(n // 5):
            some = [ask("new", **{how: True, "from": 1}) for how in ("join", "tab", "join", "x", "x")]
            for i in some: ask("send", to=i, text="seq 2000")
            time.sleep(0.4)
            some += [ask("browse", text=TOP + "/web/changes.html", fresh=True)["id"], ask("canvas"), ask("changes", cwd=TOP)]
            for i in some: ask("close", to=i)
        until(lambda: len(left(pid)) <= 1); time.sleep(2)
        return {"MB": round(size(pid)), "files": files(pid), "threads": threads(pid), "programs": len(left(pid)), **objects(pid)}
    around(20) # what the first few set up stays, and that is fine
    a, b = around(5), around(100)
    end = time.time() + 45
    while too_much(a, b) and time.time() < end: # timers may hold a closed page for up to 40 seconds
        time.sleep(5); b = around(0)
    bad = too_much(a, b)
    print(("FAIL " if bad else "ok   ") + f" 100 chats and 60 other panes opened and closed. Before {a}, after {b}")
    sys.exit(bad)


def used(pid):
    t = subprocess.run(["ps", "-o", "cputime=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return sum(float(x) * 60 ** i for i, x in enumerate(reversed(t.split(":"))))


def busy(pid):
    def over(seconds=8):
        a = used(pid); time.sleep(seconds)
        return round((used(pid) - a) / seconds * 100)
    time.sleep(2); idle = over()
    five = [ask("new") for _ in range(5)]
    time.sleep(1); still = over()
    for i in five: ask("send", to=i, text="while :; do printf '\\r%s working %s' $RANDOM $SECONDS; sleep 0.1; done")
    time.sleep(1); spin = over()
    for i in five: ask("key", to=i, text="ctrl+c"); ask("send", to=i, text="yes 'a long line of text that never stops'")
    time.sleep(1); flood = over()
    t = time.time(); ask("who"); wait = time.time() - t
    for i in five: ask("close", to=i)
    bad = spin > 60 or wait > 2
    print(("FAIL " if bad else "ok   ") + f" processor use (100% = one core): 1 idle chat {idle}%, 6 idle {still}%, 5 spinners {spin}%, 5 floods {flood}%. Answered in {wait:.2f}s during the floods")
    sys.exit(bad)


def main():
    env = {**os.environ, "GHOSTDESK_HOME": HOME, "GHOSTDESK_QUIET": "1", "GHOSTDESK_LOGS": HOME + "/ai"}
    for k in ("DESK_PANE", "CODEX_THREAD_ID", "OPENCODE_SESSION_ID"): env.pop(k, None)
    app = subprocess.Popen([TOP + "/dist/Ghostdesk.app/Contents/MacOS/Ghostdesk"], env=env, stdout=open(HOME + "/log", "w"), stderr=subprocess.STDOUT)
    ok = False
    try:
        if not until(lambda: os.path.exists(HOME + "/gdesk.sock"), 15): sys.exit("The test copy did not start")
        time.sleep(1)
        a = sys.argv[1:]
        if a == ["leaks"]: leaks(app.pid)
        elif a == ["busy"]: busy(app.pid)
        else: chaos(app.pid, int(a[0]) if a else 1, int(a[1]) if len(a) > 1 else 150)
        ok = True
    except SystemExit as e:
        ok = not e.code
        raise
    finally:
        app.terminate()
        try: app.wait(5)
        except subprocess.TimeoutExpired: app.kill()
        for f in glob.glob(HOME + "/keep/*.json"):  # holders this copy started, by their own numbers
            try: os.kill(json.load(open(f))["holder"], signal.SIGTERM)
            except (OSError, ValueError, KeyError): pass
        if ok: shutil.rmtree(HOME, ignore_errors=True)
        else: print("      kept:", HOME)


if __name__ == "__main__":
    main()
