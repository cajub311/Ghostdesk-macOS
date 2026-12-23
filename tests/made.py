#!/usr/bin/env python3
"""An AI names what it made, the user opens it with one key, and a hidden copy never opens anything for real."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, status, until, who, CMD, CTRL

DOES = '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do eval "$l"; done'
tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"

def views(kind="browser"):
    return [v for v in ask("views") if v["kind"] == kind]
def opened(c):
    p = c.home + "/made-opened"
    return open(p).read() if os.path.exists(p) else ""
def key(i):
    ask("test-front", to=i)
    ask("test-key", to=i, text="e", code=14, mods=CTRL | CMD)
    time.sleep(0.4)

with Copy() as c:
    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs)
    does = c.ai("codex", DOES)
    def codex(n, *events):
        log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{n:012d}.jsonl"
        open(log, "w").write(json.dumps(dict(type="session_meta", payload=dict(id=f"01a00000-0000-7000-8000-{n:012d}", cwd=c.home))) + "\n" + "".join(events))
        return int(ask("new", run=f"{does} {log}")), log
    n = 0
    def runs(chat, words):
        global n
        n += 1
        out = f"{c.home}/said{n}"
        ask("send", to=str(chat), text=f"GHOSTDESK_HOME={c.home} {tool} {words} > {out}.new 2>&1; mv {out}.new {out}")
        until(lambda: os.path.exists(out), 12)
        return open(out).read().strip()

    page = c.home + "/hello.html"
    open(page, "w").write("<title>Made page</title><p>hello</p>")
    pic = c.home + "/dot.png"
    open(pic, "wb").write(b"\x89PNG\r\n\x1a\n" + b"\x00" * 16)
    script = c.home + "/run.sh"
    open(script, "w").write("#!/bin/zsh\necho hi\n")
    os.chmod(script, 0o755)
    command = c.home + "/go.command"
    open(command, "w").write("#!/bin/zsh\necho hi\n")
    disk = c.home + "/pack.dmg"
    open(disk, "w").write("not a disk")
    installer = c.home + "/setup.pkg"
    open(installer, "w").write("not a pkg")
    game = c.home + "/Play.app"
    os.makedirs(game)

    ai, log = codex(1, event("task_started"))
    other, _ = codex(2, event("task_started"))
    check("both chats are seen", bool(until(lambda: [status(i) for i in (ai, other)] == ["working", "working"], 15)))

    check("a missing path is refused", "nothing at" in runs(ai, f"made {c.home}/no-such.html").lower())
    check("the AI can name a page", runs(ai, f"made {page}").endswith("hello.html"))
    check("and a picture after that", runs(ai, f"made {pic}").endswith("dot.png"))
    listed = runs(ai, "made")
    check("listing shows the last ones, newest first", listed.splitlines()[:2] == [pic, page])
    check("another chat does not see them", runs(other, "made") == "Nothing named yet for this chat.")
    check("--in lists that chat", c.gdesk("made", "--in", ai).splitlines()[0] == pic)
    check("an address is kept", "localhost:8765" in runs(ai, "made localhost:8765"))

    ask("test-front", to=ai)
    key(ai)
    check("the key opens the newest address in this chat's browser", bool(until(lambda: "browser http://localhost:8765" in opened(c), 4)))
    runs(ai, f"made {page}")
    key(ai)
    check("a page opens in Ghostdesk's browser", bool(until(lambda: "browser " + page in opened(c), 4)))
    check("a browser pane is there for that chat", bool(until(lambda: views(), 8)))

    runs(ai, f"made {pic}")
    key(ai)
    check("a picture would open in the Mac's app", bool(until(lambda: "open " + pic in opened(c), 4)))
    check("and it did not launch for real", "Preview" not in opened(c))

    for path, label in ((script, "a script"), (command, "a Terminal command file"), (disk, "a disk image"), (installer, "an installer")):
        runs(ai, f"made {path}")
        key(ai)
        check(f"{label} is shown in Finder, not opened", bool(until(lambda p=path: "show " + p in opened(c), 4)))
        check(f"{label} was not opened", "open " + path not in opened(c))

    doc = c.home + "/doc.pdf"
    open(doc, "wb").write(b"%PDF-1.4\n")
    trap = c.home + "/run-me.command"
    os.symlink(doc, trap)
    runs(ai, f"made {trap}")
    key(ai)
    check("a link named .command to a PDF is shown in Finder", bool(until(lambda: "show " + trap in opened(c), 4)))
    check("and that link was not opened", "open " + trap not in opened(c))

    runs(ai, f"made {game}")
    key(ai)
    check("an app would open", bool(until(lambda: "open " + game in opened(c), 4)))

    ids = []
    for i in range(11):
        p = f"{c.home}/n{i}.html"
        open(p, "w").write(f"<title>{i}</title>")
        ids.append(p)
    ask("send", to=str(ai), text=f"for i in {{0..10}}; do GHOSTDESK_HOME={c.home} {tool} made {c.home}/n$i.html; done; echo named$((1+1))") # one line in a terminal holds 1024 letters
    until(lambda: "named2" in ask("read", to=str(ai)), 40)
    listed = runs(ai, "made").splitlines()
    check("only the last 10 stay", listed == list(reversed(ids[-10:])) and ids[0] not in listed)

    c.stop()
    c.start()
    check("the list comes back after a restart", bool(until(lambda: ids[-1] in c.gdesk("made", "--in", ai), 12)))
    fresh, _ = codex(5, event("task_started"))
    check("a new chat after a restart sees no old list", c.gdesk("made", "--in", fresh).strip() == "Nothing named yet for this chat.")

    # The AI named nothing: use the newest page, picture or app the log says it touched
    blank, blank_log = codex(3, event("task_started"))
    until(lambda: status(blank) == "working", 12)
    touched = c.home + "/from-log.html"
    open(touched, "w").write("<title>From log</title>")
    with open(blank_log, "a") as f:
        f.write(event("item_completed", item=dict(type="FileChange", changes={touched: dict(type="update")})))
    check("the log's page is seen", bool(until(lambda: any(touched in (x.get("files") or []) or touched.split("/")[-1] in json.dumps(x) for x in who().values()), 10)))
    ask("test-front", to=blank)
    key(blank)
    check("with nothing named, the key uses that page", bool(until(lambda: "browser " + touched in opened(c), 6)))

    empty, _ = codex(4, event("task_started"))
    until(lambda: status(empty) == "working", 12)
    ask("test-front", to=empty)
    key(empty)
    check("if there is nothing, it says so", bool(until(lambda: "nothing This chat has not made anything you can open." in opened(c), 4)))
done()
