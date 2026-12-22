#!/usr/bin/env python3
"""Undo join, previous chat, peek, nicknames, handoff and the same-file mark, against check.sh's hidden copy."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import ask, check, until, done, CTRL, CMD

def windows():
    return ask("test-state")["windows"]

def layout():
    return sorted((sorted(p["id"] for p in w["panes"]), [round(v) for v in w["frame"]]) for w in windows())

def key(to, ch, code):
    ask("test-key", to=to, text=ch, mods=CTRL | CMD, code=code)
    time.sleep(0.4)

def typing():
    return [p["id"] for w in windows() for p in w["panes"] if p["typing"] and w["focused"] == p["id"]]

def focused(a):
    return next(w["focused"] for w in windows() if any(p["id"] == a for p in w["panes"]))

a, b, c = (int(ask("new")) for _ in range(3))
time.sleep(1.5)
ask("send", to=str(c), text="printf 'half'")
time.sleep(0.5)
ask("join", to=str(b), text=str(a))
ask("join", to=str(c), text=str(a))
check("three joined", [a, b, c] in [l[0] for l in layout()])
key(a, "z", 6)
check("undo takes back only the last join", sorted(l[0] for l in layout() if a in l[0] or c in l[0]), [[a, b], [c]])
ask("split-off", to=str(b))
before = layout()
ask("join", to=str(b), text=str(a))
key(a, "z", 6)
def place(p):
    return next(l for l in layout() if p in l[0])
check("undo puts a window back where it was", [place(a), place(b), place(c)], [next(l for l in before if p in l[0]) for p in (a, b, c)])
check("the window the user was in still has the typing", typing() != [], True)
ask("send", to=str(c), text="echo alive$((3+4))")
time.sleep(1)
check("chat still running after undo", "alive7" in ask("read", to=str(c)))

ask("join", to=str(b), text=str(a))
ask("test-jump", text=str(a)); ask("test-jump", text=str(b))
time.sleep(0.3)
key(b, "p", 35)
check("previous chat", focused(a), a)
key(a, "p", 35)
check("and back again", focused(a), b)

tiles = ask("test-peek")
check("peek shows every chat", len(tiles) >= 4)
check("peek shows the last line", any("alive7" in t for t in tiles))
check("peek closes on the second press", ask("test-peek"), [])

check("name a chat", "Maps" in ask("name", to=str(a), text="Maps"))
check("find it by that name", str(a) in json.dumps(ask("who")) and "Maps" in json.dumps(ask("who")))
check("remove the name", "Maps" in ask("name", to=str(a), text=""), False)

check("handoff refuses a plain shell", "No AI" in ask("test-hand", text="hi", into=c))

A = os.environ["GHOSTDESK_LOGS"]
def fake(n, path):
    log = f"{A}/.codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-00000000000{n}.jsonl"
    with open(log, "w") as f:
        for e in ({"type": "task_started"}, {"type": "item_completed", "item": {"type": "FileChange", "changes": {path: {"type": "update"}}}}):
            f.write(json.dumps({"type": "event_msg", "payload": e}) + "\n")
    return int(ask("new", run=f"{A}/bin/codex {log}"))
x, y, z = fake(7, "/x/shared.swift"), fake(8, "/x/shared.swift"), fake(9, "/other/shared.swift")
titles = lambda: {p["id"]: w["title"] for w in windows() for p in w["panes"]}
check("same file is marked", until(lambda: "⚠" in titles()[x] and "⚠" in titles()[y], 12))
check("same name in another folder is not", "⚠" in titles()[z], False)
check("handoff reaches an AI", ask("test-hand", text="from-selection", into=x), "sent")
time.sleep(1)
check("and it got the words", "got:from-selection" in ask("read", to=str(x)))
ask("close", to=str(y))
check("mark clears when the other closes", until(lambda: "⚠" not in titles()[x], 12))
for p in (a, b, c, x, z):
    ask("close", to=str(p))
done()
