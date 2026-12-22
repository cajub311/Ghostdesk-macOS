#!/usr/bin/env python3
"""Quit and open again: windows, tabs, dividers, browsers and names come back. A second copy steps aside."""
import json, os, signal, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import APP, Copy, ask, check, done, running, until, CTRL, CMD

def windows():
    return ask("test-state")["windows"]
def layout():
    return sorted(([p["id"] for p in w["panes"] if p["kind"] == "chat"], [round(v) for v in w["frame"]], w["focused"], w["tabs"]) for w in windows())
def boxes():
    return {p["id"]: [round(v) for v in p["box"]] for w in windows() for p in w["panes"] if p["kind"] == "chat"}
def views(kind):
    return [v for v in ask("views") if v["kind"] == kind]
def relays(app):
    rows = [r.split(None, 2) for r in subprocess.run(["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True).stdout.splitlines()]
    parent = {int(r[0]): int(r[1]) for r in rows}
    def under(p):
        while p > 1:
            if p == app.pid:
                return True
            p = parent.get(p, 0)
    return [int(r[0]) for r in rows if len(r) > 2 and "--attach" in r[2] and APP in r[2] and under(int(r[0]))]

with Copy() as c:
    until(lambda: c.info(1))
    ask("send", to="1", text="me=$$; echo real$((40+2))")
    until(lambda: "real42" in ask("read", to="1"))
    second = c.launch()
    try:
        check("a second copy steps aside", until(lambda: second.poll() is not None, 12) and second.returncode, 1)
    finally:
        if second.poll() is None:
            second.kill()
    check("and says why", "already using this folder" in open(c.home + "/log").read())
    check("the first one keeps its chat", running(c.info(1)["shell"]) and "real42" in ask("read", to="1"))

    for p in relays(c.app):
        os.kill(p, signal.SIGTERM)
    time.sleep(3)
    ask("send", to="1", text="echo $((me == $$))same")
    check("a chat survives losing its connection", until(lambda: "1same" in ask("read", to="1")))

    a, b, d, e = (int(ask("new")) for _ in range(4))
    tab = int(ask("new", tab=True))
    everyone = (1, a, b, d, e, tab)
    check("all are kept", bool(until(lambda: all(c.info(i) for i in everyone), 10)))
    ask("join", to=str(a), text="1"); ask("join", to=str(b), text=str(a))
    ask("test-window", to=d, x=300, y=600, text="place"); ask("test-size", to=d, w=640, h=300)
    ask("name", to=str(d), text="Maps")
    page = c.home + "/page.html"
    open(page, "w").write("<title>Kept page</title>hello")
    def run(chat, *words):
        ask("send", to=str(chat), text=f"GHOSTDESK_HOME={c.home} " + " ".join(words))
    tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"
    run(d, tool, "browse", page)
    check("a browser beside a chat", bool(until(lambda: [v for v in views("browser") if v["title"] == "Kept page"], 10)))
    ask("test-jump", text=str(b)); time.sleep(3.5) # one round of saving
    before, sizes, kinds = layout(), boxes(), sorted(len(w["panes"]) for w in windows())
    mode = os.stat(c.home + "/layout.json").st_mode & 0o777
    check("only the user can read the saved layout", mode, 0o600)
    c.stop()
    c.start()
    until(lambda: layout() == before, 5)
    check("every window comes back where it was", layout(), before)
    check("with the same dividers", {k: v for k, v in boxes().items()}, sizes)
    check("and the browser beside its chat", sorted(len(w["panes"]) for w in windows()), kinds)
    check("on the same page", bool(until(lambda: [v for v in views("browser") if v["title"] == "Kept page"], 8)))
    until(lambda: "$" in ask("read", to=str(d)) or "%" in ask("read", to=str(d)))
    run(d, "clear;", f"GHOSTDESK_HOME={c.home}", tool, "page", "text")
    check("which still belongs to that chat", bool(until(lambda: "hello" in ask("read", to=str(d)).split("page text")[-1], 8)))
    check("names stay", "Maps" in json.dumps(ask("who")))
    ask("send", to="1", text="echo $((me == $$))again")
    check("the same shells", bool(until(lambda: "1again" in ask("read", to="1"))))

    # Killed instead of quit, with one chat that ends meanwhile and a layout from a screen that is gone.
    until(lambda: json.load(open(c.home + "/layout.json")), 4)
    time.sleep(3)
    c.app.kill(); c.app.wait(10)
    os.kill(c.info(a)["holder"], signal.SIGTERM)
    until(lambda: not c.info(a))
    saved = json.load(open(c.home + "/layout.json"))
    for w in saved["windows"]:
        if json.dumps(w["shape"]).count(f'"_0": {d}') or f'"_0": {d}' in json.dumps(w["shape"]):
            w["frame"] = [[9000, 9000], w["frame"][1]]
    json.dump(saved, open(c.home + "/layout.json", "w"))
    c.start()
    got = sorted(i for l in layout() for i in l[0])
    check("after a crash the living chats come back", got, sorted(i for i in everyone if i != a))
    check("the others in that window keep together", any({1, b} <= set(l[0]) for l in layout()))
    left, bottom, wide, high = ask("test-state")["screen"]
    x, y, w, h = next(w["frame"] for w in windows() if any(p["id"] == d for p in w["panes"]))
    check("a window from a missing screen is on this one", left - 1 <= x < left + wide and bottom < y + h <= bottom + high + 1)

    c.stop()
    open(c.home + "/layout.json", "w").write('{"windows": [{"sha')
    c.start()
    check("a damaged layout still opens every chat", sorted(i for l in layout() for i in l[0]), got)
    for i in got:
        ask("close", to=str(i))

# Every chat from the last quit at once: two that can come back and one whose folder is gone
c = Copy(keep=False)
sids = [f"ffb00000-0000-7000-8000-{i:012d}" for i in range(3)]
os.makedirs(c.home + "/ai/.claude/projects/one")
for sid, folder in zip(sids, (c.home, c.home, c.home + "/gone")):
    with open(f"{c.home}/ai/.claude/projects/one/{sid}.jsonl", "w") as f:
        f.write(json.dumps({"type": "user", "cwd": folder, "message": {"content": "Job " + sid[-1]}}) + "\n")
json.dump(sids, open(c.home + "/last-chats.json", "w"))
with c:
    def chats():
        return [p["id"] for w in windows() for p in w["panes"]]
    shown = c.gdesk("resume", "--last", "--show")
    check("see what would be reopened", sorted(l.split("  ")[0] for l in shown.splitlines()), [f"claude --resume {s}" for s in sids])
    check("without opening anything", len(chats()), 1)
    said = c.gdesk("resume", "--last")
    check("the other two open when one can't", (len(chats()), "folder is missing" in said), (3, True))
    c.gdesk("resume", "--last")
    check("a second time opens nothing twice", len(chats()), 3)
    for i in chats()[1:]:
        ask("close", to=str(i))
    ask("test-history", section=2)
    check("Last Quit lists all three", bool(until(lambda: len(ask("test-find", query="")["names"]) == 3)))
    if "--shot" in sys.argv:
        import shutil
        shutil.copy(ask("test-find", text="shot"), sys.argv[-1])
    ask("test-find", text="all")
    check("Reopen All brings back what it can", bool(until(lambda: len(chats()) == 3)))
done()
