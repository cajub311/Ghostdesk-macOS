#!/usr/bin/env python3
"""Window, mouse and keyboard checks. check.sh runs this against its hidden test copy.
Everything goes through the app's own test-... commands; the real mouse and keyboard are never used."""
import json, os, socket, sys, tempfile, time, unicodedata

HOME = os.environ["GHOSTDESK_HOME"]
CTRL, SHIFT, CMD = 1 << 18, 1 << 17, 1 << 20
LEFT_OPT, RIGHT_OPT = 1 << 19 | 0x20, 1 << 19 | 0x40
bad = 0


def ask(op, **kw):
    s = socket.socket(socket.AF_UNIX)
    s.settimeout(20)
    s.connect(HOME + "/gdesk.sock")
    s.sendall(json.dumps({"op": op, **kw}).encode() + b"\n")
    data = b""
    while chunk := s.recv(65536):
        data += chunk
    r = json.loads(data)
    return r.get("ok", r)


def check(name, got, want=True):
    global bad
    good = want in got if isinstance(want, str) and isinstance(got, str) else got == want
    bad |= not good
    print(f"ok    {name}" if good else f"FAIL  {name}: got {str(got)[-300:]!r}, wanted {want!r}")


def until(f, seconds=4):
    end = time.time() + seconds
    while time.time() < end:
        if v := f():
            return v
        time.sleep(0.05)
    return f()


def new(**kw):
    return int(ask("new", **kw))


def windows():
    return ask("test-state")["windows"]


def win(p):
    return next((w for w in windows() if any(q["id"] == p for q in w["panes"])), None)


def pane(p):
    return next(q for w in windows() for q in w["panes"] if q["id"] == p)


def ids():
    return sorted(sorted(p["id"] for p in w["panes"]) for w in windows())


def mouse(what, x, y, to=None, **kw):
    return ask("test-mouse", text=what, x=x, y=y, **({"to": to} if to else {}), **kw)


def drag(a, b, to):
    mouse("down", *a, to=to)
    for i in range(1, 6):
        mouse("drag", a[0] + (b[0] - a[0]) * i / 5, a[1] + (b[1] - a[1]) * i / 5)


def bar(p):  # middle of a chat's colored header
    x, y, w, h = pane(p)["box"]
    return x + w / 3, y + h - 14


def put(p, x, y):
    ask("test-window", to=p, x=x, y=y, text="place")


def key(p, code, chars="", mods=0, plain=None, **kw):
    return ask("test-key", to=p, code=code, text=chars, mods=mods, plain=chars if plain is None else plain, **kw)


def screen(p):
    return ask("read", to=str(p))


def sees(p, text, seconds=5):
    until(lambda: text in screen(p), seconds)
    return screen(p)


def run(p, text):
    ask("send", to=str(p), text=text)


def alive():
    try:
        return ask("test-state")
    except (OSError, ValueError):
        return None


def close(*ps):
    for p in ps:
        ask("close", to=str(p))



# --- Keyboard, in the first chat -------------------------------------------------
a = ids()[0][0]
close(*[p for w in ids() for p in w if p != a]) # left open by the checks before this
sees(a, "%") or sees(a, "$")
run(a, "clear; /bin/cat -v")
time.sleep(0.6)
key(a, 11, "∫", LEFT_OPT, "b")
key(a, 2, "∂", RIGHT_OPT, "d")
check("left option is Alt, right option makes symbols", sees(a, "^[b∂"), "^[b∂")
ask("test-dead", to=a)
check("accent keys", sees(a, "é"), "é")
key(a, 36, "\r", SHIFT)
check("shift+return", sees(a, "^[[27;2;13~"), "^[[27;2;13~")
for code, ch in ((126, "\uf700"), (125, "\uf701"), (123, "\uf702"), (124, "\uf703")):
    key(a, code, ch, 1 << 23 | 1 << 21)
check("arrow keys", sees(a, "^[[A^[[B^[[D^[[C"), "^[[A^[[B^[[D^[[C")
key(a, 5, "\x07", CTRL, "g")
check("ctrl key reaches the program", sees(a, "^G"), "^G")
key(a, 46, "\r", CTRL, "m"); key(a, 36, "\r", CMD)
check("custom ctrl+m and cmd+return bindings", sees(a, "^[m^[m"), "^[m^[m")
for spec in ("shift+x", "6", "7", "8", "9", "0", "shift+2"):
    ask("key", to=str(a), text=spec)
check("gdesk key sends capitals, digits and shifted digits", sees(a, "X67890@"), "X67890@")
check("a malformed key doesn't type", "error" in ask("key", to=str(a), text="ctrl++a"))
check("a key release is not a second press", key(a, 7, "x", up=True), "released")
ask("test-ime", to=a, mark="に")
check("half-typed Japanese waits", "日本" in screen(a), False)
ask("test-ime", to=a, text="日本")
check("Japanese input", sees(a, "日本"), "日本")
key(a, 8, "\x03", CTRL, "c")

# --- Clipboard, links, files -----------------------------------------------------
ask("test-clip", text="echo one\necho two\n")
run(a, "clear"); time.sleep(0.4)
key(a, 9, "v", CMD)
time.sleep(0.5)
check("multi-line paste waits for return", "\none\n" in screen(a), False)
key(a, 36, "\r")
check("multi-line paste runs", "\none\n" in sees(a, "\ntwo\n"))
run(a, "clear; /bin/cat"); time.sleep(0.5)
key(a, 9, "v", CMD)
check("a risky paste asks first", until(lambda: ask("test-sheet", to=a)))
ask("test-sheet", to=a, text="allow")
check("allowing it pastes", "echo two" in sees(a, "echo two"))
key(a, 8, "\x03", CTRL, "c")
b = new(run="/bin/cat"); time.sleep(1)
key(b, 9, "v", CMD); until(lambda: ask("test-sheet", to=b))
close(b)
check("a chat can end while it asks", ids(), [[a]])
# Indent the selectable text so the window's resize border cannot catch the drag.
indent = 4
run(a, "clear; echo '" + " " * indent + r"https://example.com/abc'; echo Sources.txt; printf '\e]8;;https://example.com/real\aRead more\e]8;;\a\n'")
sees(a, "abc\n")
time.sleep(0.4)
r = ask("test-read", to=a); c = r["chats"]
check("other Mac tools can read a chat and tell which it is",
      [q["id"] for q in c] == [f"chat-{a}"] and "example.com/abc" in c[0]["text"] and not c[0]["set"] and r["parts"] < 200)
# The hidden profile has zero padding. Aim at actual cell centers on any display.
left, top, cw, ch = ask("test-terminal-geometry", to=a)
row = lambda n: top - ch * (n + 0.5)
link_x = left + 5.5 * cw
mouse("move", link_x, row(2), to=a, mods=CMD)
check("link preview shows the destination behind a label", until(lambda: ask("test-hover", to=a)), "https://example.com/real")
mouse("move", link_x, row(0), to=a, mods=CMD)
mouse("down", link_x, row(0), to=a, mods=CMD); mouse("up", link_x, row(0), to=a, mods=CMD)
check("cmd+click opens a link", str(until(lambda: ask("test-opened"))), "https://example.com/abc")
mouse("move", link_x, row(1), to=a)
check("leaving the link hides the preview", until(lambda: not ask("test-hover", to=a)))
start_x = left + cw * (indent + 0.2)
end_x = start_x + 8 * cw
drag((start_x, row(0)), (end_x, row(0)), a); mouse("up", end_x, row(0))
check("selecting copies", until(lambda: (t := ask("test-clip")).startswith("https") and t), "http")
key(a, 0, "a", CMD); key(a, 8, "c", CMD); time.sleep(0.3)
check("cmd+a and cmd+c", ask("test-clip"), "abc")
ask("test-clip", files=["/tmp/my file.txt", "/tmp/é(1).png"])
run(a, "clear"); time.sleep(0.4)
ask("test-drop", to=a)
check("dropped files become paths", unicodedata.normalize("NFC", sees(a, "png")), "/tmp/my\\ file.txt /tmp/é\\(1\\).png")
key(a, 32, "\x15", CTRL, "u")

# --- Things a chat prints must not run by being clicked --------------------------
box = tempfile.mkdtemp(prefix="gdesk-links.")
def made(name, mode=0o644):
    path = os.path.join(box, name); open(path, "w").write("hi\n"); os.chmod(path, mode); return path
def click(link): # what opened, and whether it asked
    got = ask("test-open", to=a, text=link)
    asked = ask("test-sheet", to=a, text="cancel"); time.sleep(0.3)
    return bool(got), asked
link = os.path.join(box, "nice.txt"); os.symlink("/System/Applications/Calculator.app", link)
for name, target in [("notes", made("notes.txt")), ("a folder", box), ("a web page", "https://example.com"), ("line number", box + "/notes.txt:3")]:
    check(f"{name} opens", click(target), (True, False))
made("two words.txt")
check("file URL with spaces, line and column", click("file://" + box + "/two%20words.txt:10:3"), (True, False))
check("chat source citation", click(box + "/notes.txt#L1-L3"), (True, False))
check("empty link does not open the working folder", click(""), (False, False))
check("a citation to an app still asks", click("file:///System/Applications/Calculator.app:1:2"), (False, True))
for name, target in [("an app", "/System/Applications/Calculator.app"), ("an app by file link", "file:///System/Applications/Calculator.app"),
                     ("a script", made("go.command")), ("a program", made("go.txt", 0o755)), ("a disguised app", link),
                     ("a saved link", made("x.webloc")), ("an odd link", "ssh://example.com")]:
    check(f"{name} asks first", click(target), (False, True))
run(a, "clear; /bin/cat"); time.sleep(0.5)
ask("test-clip", text="echo sneaky\r"); key(a, 9, "v", CMD)
check("a hidden Return asks first", until(lambda: ask("test-sheet", to=a, text="cancel")))
time.sleep(0.4)
ask("test-clip", text="one\ntwo\n"); ask("test-drop", to=a)
check("dropped lines ask first", until(lambda: ask("test-sheet", to=a, text="cancel")))
ask("test-clip", files=["/tmp/a\rb"])
check("a trick file name is refused", ask("test-drop", to=a), False)
time.sleep(0.4); key(a, 8, "\x03", CTRL, "c")
ask("test-clip", text="mine")
ask("test-clip-request", to=a, text="replacement")
check("clipboard write asks before replacing", ask("test-sheet", to=a, text="cancel") and ask("test-clip") == "mine")
time.sleep(0.4)
ask("test-clip-request", to=a, text="allowed")
check("approved clipboard write", ask("test-sheet", to=a, text="allow") and until(lambda: ask("test-clip") == "allowed"))

# --- Scrolling, size, zoom -------------------------------------------------------
run(a, "clear; seq 300"); sees(a, "\n300\n")
ask("test-scroll", to=a, y=20); time.sleep(0.3)
check("scrolling back", "\n300\n" in screen(a), False)
key(a, 119, "\uf72b", CMD | 1 << 23); time.sleep(0.2)
check("cmd+end goes to the bottom", screen(a), "300")
ask("test-scroll", to=a, y=20); until(lambda: "\n300\n" not in screen(a))
ask("key", to=str(a), text="cmd+end")
check("gdesk key cmd+end", sees(a, "\n300\n"), "\n300\n")
def cols():
    run(a, "clear; echo cols=$(tput cols)=")
    until(lambda: "cols=" in screen(a) and screen(a).split("cols=")[-1][:1].isdigit())
    return int(screen(a).split("cols=")[-1].split("=")[0])
before = cols()
key(a, 24, "=", CMD); time.sleep(0.2)
bigger = cols()
key(a, 29, "0", CMD); time.sleep(0.2)
check("cmd+plus makes text bigger, cmd+0 undoes it", (bigger < before, cols() == before), (True, True))
ask("test-size", to=a, w=500, h=400); time.sleep(0.3)
check("a narrower window reflows", cols() < before)
ask("test-size", to=a, w=860, h=580)

# --- Shortcuts --------------------------------------------------------------------
def opened(f):
    old = {p for w in ids() for p in w}
    f()
    n = until(lambda: {p for w in ids() for p in w} - old)
    return n.pop() if n else None
b = opened(lambda: key(a, 45, "\x0e", CTRL, "n"))
check("ctrl+n opens a window", win(b) is not None and len(windows()) == 2)
c = opened(lambda: key(a, 45, "n", CMD))
check("cmd+n opens a window", len(windows()) == 3)
d = opened(lambda: key(a, 17, "t", CMD))
check("cmd+t opens a tab", until(lambda: win(a)["tabs"] == 2))
key(d, 13, "w", CMD)
check("cmd+w closes one chat", until(lambda: len(ids()) == 3 and win(d) is None))
x, y = new(), new(); ask("join", to=str(y), text=str(x)); time.sleep(0.3)
gone = win(x)["focused"]; stays = x if gone == y else y
key(x, 13, "∑", CMD | LEFT_OPT, "w")
check("cmd+option+w closes only the chat the user is in", until(lambda: win(gone) is None) and win(stays) is not None)
close(stays)
close(b)
run(a, "cd /usr/lib"); until(lambda: pane(a)["cwd"] == "/usr/lib")
d = opened(lambda: key(a, 2, "d", CMD))
check("cmd+d splits in the same folder", sees(d, "/usr/lib"), "/usr/lib")
check("a new split gets the typing", (win(d)["focused"], pane(d)["typing"], ids()[0]), (d, True, sorted([a, d])))
key(d, 33, "[", CMD)
check("cmd+[ goes to the other half", until(lambda: win(a)["focused"] == a))
key(a, 36, "\r", CMD | SHIFT)
check("cmd+shift+return fills the window", until(lambda: not pane(d)["shown"]))
key(a, 30, "]", CMD)
check("moving on shows both again", until(lambda: pane(d)["shown"] and win(a)["focused"] == d))
key(a, 46, "m", CMD | SHIFT)
check("cmd+shift+m keeps focus", ask("test-state")["windows"][0]["focused"] > 0)
key(d, 36, "\r", CMD | SHIFT)
check("zoom before closing a split", until(lambda: not pane(a)["shown"]))
key(d, 13, "w", CMD); until(lambda: ids() == [[a], [c]])
check("survivor is visible", until(lambda: pane(a)["shown"]))
check("closing a half gives the other the typing", (win(a)["focused"], pane(a)["typing"]), (a, True))

v = int(ask("canvas"))
ask("join", to=str(v), text=str(a)); ask("test-front", to=a); time.sleep(0.3)
mouse("down", *bar(v), to=v); mouse("up", *bar(v))
check("clicking the canvas makes it current", (win(v)["focused"], pane(v)["typing"]), (v, True))
key(v, 13, "w", CMD)
check("cmd+w then closes the canvas, not the chat", until(lambda: ids() == [[a], [c]]))

# --- Dragging a window onto another ------------------------------------------------
put(a, 200, 860); put(c, 600, 700)
def carry(p, x, y, what="drag"):
    ask("test-window", to=p, x=x, y=y, text=what)
carry(c, 420, 830); time.sleep(0.1)
check("no glow while only overlapping", (ask("test-state")["following"], win(a)["glow"]), (True, False))
carry(c, 215, 850)
check("title bars lined up: it glows", until(lambda: win(a)["glow"]))
check("nothing joins before letting go", ids(), [[a], [c]])
carry(c, 420, 830)
check("moving away stops the glow", until(lambda: not win(a)["glow"]))
carry(c, 480, 700); mouse("up", 580, 690, to=c); time.sleep(0.8)
check("a quick drop over a window only overlaps", (ids(), win(a)["glow"]), ([[a], [c]], False))
carry(c, 420, 640)
check("holding still over a window: it glows", until(lambda: win(a)["glow"]))
carry(c, 430, 645); time.sleep(0.15)
check("a shaky hand keeps the glow", win(a)["glow"])
carry(c, 600, 560)
check("moving on lets go of it", until(lambda: not win(a)["glow"]))
carry(c, 420, 640); until(lambda: win(a)["glow"])
mouse("up", 520, 630, to=c)
check("letting go there joins them", until(lambda: ids() == [[a, c]]))
p = bar(c); drag(p, (1000, 200), c); mouse("up", 1000, 200)
check("and it can be pulled out again", until(lambda: ids() == [[a], [c]]))
put(a, 200, 860); put(c, 600, 700)
carry(c, 215, 850); until(lambda: win(a)["glow"])
mouse("up", 315, 840, to=c)
check("letting go joins them", until(lambda: ids() == [[a, c]]))
s = ask("test-state")
check("the glow and timer stop", (s["windows"][0]["glow"], s["following"]), (False, False))
check("the dragged chat keeps the typing", win(a)["focused"], c)

# --- Divider and headers ------------------------------------------------------------
l, r = pane(a)["box"], pane(c)["box"]
mid = (l[0] + l[2] + 2, l[1] + 200)
drag(mid, (mid[0] + 150, mid[1]), a); mouse("up", mid[0] + 150, mid[1]); time.sleep(0.1)
check("dragging the divider", round(pane(a)["box"][2] - l[2]) in range(145, 156))
at = (mid[0] + 150, mid[1])
mouse("down", *at, to=a, clicks=2); mouse("up", *at); time.sleep(0.1)
check("double-click evens them out", abs(pane(a)["box"][2] - pane(c)["box"][2]) < 2)
p = bar(a)
check("clicking a header", (mouse("down", *p, to=a), mouse("up", *p) and win(a)["focused"]), ("PaneHeader", a))
drag(p, (p[0] + 80, p[1]), a); mouse("up", p[0] + 80, p[1])
check("back on its own bar: nothing happens", ids(), [[a, c]])
drag(p, (900, 300), a); mouse("up", 900, 300)
check("header dragged out: own window", until(lambda: ids() == [[a], [c]]))
e = new(); put(a, 100, 860); put(c, 900, 860); put(e, 300, 640)
ask("join", to=str(a), text=str(e)); time.sleep(0.2)
put(e, 100, 640); time.sleep(0.2)
p, target = bar(a), pane(c)["box"]
target = (target[0] + target[2] - 60, target[1] + target[3] - 60)
drag(p, target, a)
check("header over another window: it glows", (win(c)["glow"], win(a)["glow"]), (True, False))
mouse("up", *target)
check("dropped there: joined there", (ids(), win(c)["glow"], win(a)["focused"]), ([[a, c], [e]], False, a))
drag(bar(a), (target[0], 300), a); close(a); mouse("drag", 500, 300); mouse("up", 500, 300)
check("a chat that ends while dragged", ids(), [[c], [e]])
ask("join", to=str(c), text=str(e)); time.sleep(0.2)
# Clicking an unfocused pane in an inactive split window puts typing there.
g = new(); time.sleep(0.8)
ask("test-front", to=e)
x, y, w, h = pane(e)["box"]
mouse("down", x + 40, y + 40, to=e); mouse("up", x + 40, y + 40, to=e)
ask("test-front", to=g)
x, y, w, h = pane(c)["box"]
mouse("down", x + 40, y + 40, to=c); mouse("up", x + 40, y + 40, to=c)
check("clicking a pane in a back window focuses it", (win(c)["focused"], pane(c)["typing"]), (c, True))
x, y, w, h = pane(c)["box"]
check("✕ on a header", (mouse("down", x + w - 18, y + h - 14, to=c), until(lambda: ids() == [[e], [g]])), ("button", True))

# --- Joined chats stay readable -------------------------------------------------------
sx, sy, sw, sh = ask("test-state")["screen"]
put(g, sx + sw - 200, sy + sh - 100) # hangs off the right edge
many = [new() for _ in range(5)]
for m in many: ask("join", to=str(m), text=str(g))
boxes = [p["box"] for p in win(g)["panes"]]
check("six joined chats stay readable", min(b[2] for b in boxes) >= min(430, sw * 0.3) and min(b[3] for b in boxes) >= min(260, sh * 0.3))
x, y, w, h = win(g)["frame"]
check("the grown window stays on the screen", x >= sx and y >= sy and x + w <= sx + sw and y + h <= sy + sh)
wide = win(g)["frame"]; extra = opened(lambda: key(g, 2, "d", CMD))
check("cmd+d halves this chat and leaves the window alone", (win(g)["frame"], abs(pane(g)["box"][2] - pane(extra)["box"][2]) < 3, pane(g)["box"][1] == pane(extra)["box"][1]), (wide, True, True))
close(extra, *many)

# --- Who is looking, labels, and Find -------------------------------------------------
ask("test-front", to=e); run(e, "printf '\\e[?1004h'; /bin/cat -v"); time.sleep(0.5)
ask("test-front", to=g); ask("test-ping", to=e)
check("a chat hears when the user leaves", sees(e, "^[[O"), "^[[O")
check("a bell elsewhere says needs you", (pane(e)["status"], win(e)["title"][-9:]), ("needs you", "needs you"))
ask("test-front", to=e)
check("looking at it clears that", (pane(e)["pinged"], pane(e)["status"]), (False, ""))
key(e, 8, "\x03", CTRL, "c"); run(e, "printf '\\e[?1004l'")
def subtitle(): # the next look at the chats, every 2.5 seconds, takes the made-up task away again
    ask("test-label", to=g, name="Claude Purple · Claude", text="", task="Fix the menu")
    return win(g)["subtitle"]
check("single-chat window shows task subtitle", until(lambda: subtitle() == "Fix the menu"))
key(e, 3, "\x06", CTRL | CMD, "f")
check("ctrl+cmd+f opens Find, not full screen", until(lambda: ask("test-find")["open"]))
check("Find narrows by typing", until(lambda: ask("test-find", query="purple")["names"] == ["Claude Purple"], 6))
ask("test-find", query="purple", text="pick")
check("picking closes Find and goes there", (ask("test-find")["open"], pane(g)["typing"]), (False, True))
ask("join", to=str(e), text=str(g)); time.sleep(0.2)
check("multi-chat window clears subtitle", win(g)["subtitle"], "")

# --- Code Changes follows the chat in front -------------------------------------------
import subprocess
r1, r2 = os.path.join(box, "repoA"), os.path.join(box, "repoB")
for r, f in ((r1, "a.txt"), (r2, "b.txt")):
    os.makedirs(r, exist_ok=True)
    subprocess.run(["git", "-C", r, "init", "-q"], check=True)
    open(os.path.join(r, f), "w").write("hi\n")
c1, c2 = new(cwd=r1), new(cwd=r2); time.sleep(0.6)
def changes_title():
    return next((v["title"] for v in ask("views") if v["kind"] == "changes"), "")
ask("test-front", to=c1); key(c1, 5, "g", CTRL | CMD)
check("ctrl+cmd+g opens changes for front chat", until(lambda: "repoA" in changes_title()), True)
ask("test-front", to=c2); key(c2, 5, "g", CTRL | CMD)
check("ctrl+cmd+g follows next chat's repo", until(lambda: "repoB" in changes_title()), True)
ask("test-front", to=c1); key(c1, 5, "g", CTRL | CMD)
check("ctrl+cmd+g switches back to the first chat's repo", until(lambda: "repoA" in changes_title()), True)
run(c1, f"cd {r2}"); until(lambda: pane(c1)["cwd"] == r2)
key(c1, 5, "g", CTRL | CMD)
check("code changes follows the chat's new folder", until(lambda: "repoB" in changes_title()), True)
close(c1, c2, *[int(v["id"]) for v in ask("views") if v["kind"] == "changes"])

ask("join", to=str(g), text=str(e))
ask("test-front", to=e)
ask("show", to=str(e))
key(e, 36, "\r", CMD | SHIFT)
check("waiting chat starts hidden", until(lambda: not pane(g)["shown"]))
ask("test-ping", to=g)
key(e, 16, "y", CMD)
check("cmd+y reveals a waiting chat", until(lambda: pane(g)["shown"] and pane(g)["typing"]))
ask("test-label", to=g, text="working")
key(g, 13, "w", CMD)
time.sleep(.25)
check("cmd+w protects a working chat", win(g) is not None)
ask("test-label", to=g, text="")
close(e, g); time.sleep(0.3)

# --- Spread out windows -------------------------------------------------------------
s1, s2, s3 = new(), new(), new(); time.sleep(1)
put(s1, 80, 700); put(s2, 120, 680); put(s3, 100, 660); time.sleep(0.2)
def spread_ok():
    st = ask("test-state"); fs = [w["frame"] for w in st["windows"]]
    sx, sy, sw, sh = st["screen"]
    def overlap(u, v):
        return max(u[0], v[0]) < min(u[0] + u[2], v[0] + v[2]) - .5 and max(u[1], v[1]) < min(u[1] + u[3], v[1] + v[3]) - .5
    inside = len(fs) == 3 and all(x >= sx - .5 and y >= sy - .5 and x + w <= sx + sw + .5 and y + h <= sy + sh + .5 for x, y, w, h in fs)
    apart = not any(overlap(fs[i], fs[j]) for i in range(len(fs)) for j in range(i + 1, len(fs)))
    return inside, apart
check("gdesk spread runs", ask("spread"), "Spread 3 windows")
check("spread fits every window on the screen", spread_ok(), (True, True))
check("spread leaves every window separate", (ids(), [w["tabs"] for w in windows()]), (sorted([[s1], [s2], [s3]]), [1, 1, 1]))
put(s1, 80, 700); put(s2, 120, 680); put(s3, 100, 660); time.sleep(0.2)
key(s1, 17, "\x14", CTRL | CMD, "t")
check("ctrl+cmd+t spreads the windows too", until(lambda: spread_ok() == (True, True), 2), True)
close(s1, s2, s3); time.sleep(0.3)
a = new(); time.sleep(0.5)
try:
    key(a, 12, "q", CMD)
except (OSError, ValueError):
    pass
check("cmd+q quits", until(lambda: not alive()))
sys.exit(bad)
