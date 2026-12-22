#!/usr/bin/env python3
"""Nothing gets lost: a full disk, a power cut, a quit while a chat starts, marks, tabs and names after opening again.
Each story has its own copy, and they run at the same time."""
import json, os, signal, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, running, state, status, until, who, CMD

TICKS = '#!/bin/zsh\nwhile :; do echo tick; sleep 0.3; done'
LOGS = '#!/bin/zsh\nexec 3>>$1\nsleep 500'

def windows():
    return ask("test-state")["windows"]
def ids():
    return sorted(p["id"] for w in windows() for p in w["panes"])
def read(i):
    return ask("read", to=str(i))
def quit(c, chat=None):
    """A real cmd-Q. Ending the app from outside skips the part that clears up empty shells."""
    try:
        ask("test-key", to=chat or ids()[0], text="q", code=12, mods=CMD)
    except (OSError, ValueError):
        pass # it was gone before it could answer
    c.app.wait(10)
def kept(c, i):
    return until(lambda: c.info(i), 8)
def codex(c, n):
    folder = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(folder, exist_ok=True)
    sid = f"01a00000-0000-7000-8000-{n:012d}"
    log = f"{folder}/rollout-2026-01-01T00-00-00-{sid}.jsonl"
    open(log, "w").write(json.dumps(dict(type="session_meta", payload=dict(id=sid, cwd=c.home))) + "\n" + event("task_started"))
    return int(ask("new", run=f"{c.ai('codex', LOGS)} {log}")), log, sid

def disk():
    with Copy() as c:
        ai = c.ai("aider", TICKS)
        a = int(ask("new", run=ai))
        kept(c, a); until(lambda: "tick" in read(a), 12)
        # No room for the facts of a new chat: something else has the name
        b = max(ids()) + 1
        os.makedirs(f"{c.home}/keep/{b}.json/full")
        check("a chat opens on a full disk", (int(ask("new", run=ai)), bool(until(lambda: "tick" in read(b), 12))), (b, True))
        os.chflags(c.home + "/engine.conf", 2) # can't be written again
        quit(c); c.start()
        check("both are still there after a quit", ({a, b} <= set(ids()), bool(until(lambda: "tick" in read(a) and "tick" in read(b), 8))), (True, True))
        os.chflags(c.home + "/engine.conf", 0)
        os.rmdir(f"{c.home}/keep/{b}.json/full"); os.rmdir(f"{c.home}/keep/{b}.json")
        check("and it is noted down once there is room", bool(kept(c, b)))
        # A shell at work is asked about, an empty one is not
        works, empty = int(ask("new")), int(ask("new"))
        kept(c, works); kept(c, empty); time.sleep(1)
        ask("send", to=str(works), text="sleep 300"); time.sleep(1)
        for i in (works, empty):
            ask("test-key", to=i, text="w", code=13, mods=CMD)
        time.sleep(1)
        check("closing a shell at work asks first", (works in ids(), empty in ids()), (True, False))

def power():
    with Copy() as c:
        def saved():
            try:
                return json.load(open(c.home + "/last-chats.json"))
            except (OSError, ValueError):
                return None
        chats = [codex(c, n) for n in (1, 2)]
        both = [sid for _, _, sid in chats]
        check("the open chats are noted while the user works", bool(until(lambda: saved() == both, 20)))
        for i, _, _ in chats:
            kept(c, i)
        c.app.kill(); c.app.wait()
        for i in (1, *(i for i, _, _ in chats)):
            for pid in (c.info(i)["holder"], c.info(i)["shell"]):
                os.kill(pid, signal.SIGKILL)
        c.start(); time.sleep(4)
        ask("test-history", section=2)
        check("Last Quit has them after a power cut", bool(until(lambda: len(ask("test-find", query="")["names"]) == 2)))
        quit(c)
        c.app = c.launch()
        def up():
            try:
                return ids()
            except (OSError, ValueError):
                return None
        until(up, 12); quit(c)
        check("opening and quitting at once keeps the list", saved(), both)
        c.start()

def start():
    c = Copy()
    sid = "ffb00000-0000-7000-8000-000000000001"
    os.makedirs(c.home + "/ai/.claude/projects/one")
    with open(f"{c.home}/ai/.claude/projects/one/{sid}.jsonl", "w") as f:
        f.write(json.dumps(dict(type="user", cwd=c.home, message=dict(content="Job"))) + "\n")
    with c:
        kept(c, 1)
        with open(c.home + "/shell/.zshrc", "a") as f:
            f.write("zmodload zsh/zselect; zselect -t 200\n") # a wait with no program under the shell
        c.gdesk("resume", sid)
        a = max(ids())
        holder = kept(c, a)["holder"]
        quit(c, 1); time.sleep(1)
        check("quitting while a chat starts keeps it", running(holder))
        c.start()
        check("and its command still runs", bool(until(lambda: a in ids() and "\nTEST claude" in read(a), 8))) # tests only print it
        # A name on a browser does not end up on a later chat
        page = c.home + "/page.html"
        open(page, "w").write("<title>P</title>x")
        tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"
        chat = int(ask("new")); kept(c, chat); time.sleep(1)
        ask("send", to=str(chat), text=f"GHOSTDESK_HOME={c.home} {tool} browse {page}")
        views = until(lambda: ask("views"), 8)
        browser = str(views[0]["id"])
        ask("name", to=browser, text="Maps")
        check("a browser's name is not kept for a chat", os.path.exists(f"{c.home}/keep/{browser}.name"), False)

def marks():
    with Copy() as c:
        (a, la, _), (b, lb, _) = codex(c, 1), codex(c, 2)
        other = int(ask("new"))
        until(lambda: status(a) == status(b) == "working", 15)
        ask("test-front", to=other)
        with open(la, "a") as f:
            f.write(event("task_complete"))
        check("a finished chat is new", bool(until(lambda: state(a)["unseen"], 9)))
        # Three tabs in one window, the second chosen
        ai = c.ai("aider", TICKS)
        tabs = [int(ask("new", run=ai))]
        for _ in range(2):
            ask("test-front", to=tabs[-1])
            ask("test-key", to=tabs[-1], text="t", code=17, mods=CMD)
            tabs.append(until(lambda: next((i for i in ids() if i > tabs[-1]), None)))
            time.sleep(1)
            ask("send", to=str(tabs[-1]), text=ai)
        for i in (a, b, other, *tabs):
            kept(c, i)
        ask("send", to=str(other), text="sleep 300")
        ask("test-front", to=tabs[1])
        ask("test-key", to=tabs[1], text="2", code=19, mods=CMD); time.sleep(3.5) # one round of saving
        def layout():
            return json.load(open(c.home + "/layout.json"))
        chosen = lambda: [w["focused"] for w in layout()["windows"] if w["focused"] in tabs and w["selected"]]
        before = chosen()
        c.stop()
        with open(lb, "a") as f: # finishes while Ghostdesk is closed
            f.write(event("task_complete"))
        saved = layout()
        for w in saved["windows"]: # as a full-screen window is saved
            if w["focused"] == other:
                w["frame"] = [[0, 0], [10000, 10000]]
        json.dump(saved, open(c.home + "/layout.json", "w"))
        c.start()
        until(lambda: status(a) == status(b) == "done", 12)
        check("it is still new after opening again", state(a)["unseen"])
        check("so is one that finished meanwhile", bool(until(lambda: state(b)["unseen"], 5)))
        time.sleep(3.5)
        check("the chosen tab is in front again", (before, chosen()), ([tabs[1]], [tabs[1]]))
        left, bottom, wide, high = ask("test-state")["screen"]
        x, y, w, h = next(w["frame"] for w in windows() if any(p["id"] == other for p in w["panes"]))
        check("a window that filled the screen still does", (round(w) >= round(wide) - 1, round(h) >= round(high) - 1, x >= left - 1, y >= bottom - 1), (True,) * 4)

if len(sys.argv) > 1:
    globals()[sys.argv[1]]()
    done()
runs = [subprocess.Popen([sys.executable, "-u", __file__, name], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for name in ("disk", "power", "start", "marks")]
for r in runs:
    print(r.communicate()[0], end="")
sys.exit(any(r.returncode for r in runs))
