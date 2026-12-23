#!/usr/bin/env python3
"""Held next jobs: list, drop, send after a good finish, never as an answer, survive a restart."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, state, status, until

ASKS = '#!/bin/zsh\nseq 100; echo "Run this command?"; echo "❯ 1. Yes"; echo "  2. No"; read x; echo "answered:$x"; sleep 99'
DOES = '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do print -r -- "got:$l"; (eval "$l"); done'
READS = '#!/bin/zsh\nwhile read -r l; do print -r -- "got:$l"; done'
tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"

def read(i):
    return ask("read", to=str(i))
def pane(i):
    return state(i)

def click(i, key):
    r = pane(i)[key]
    x, y = r[0] + r[2] / 2, r[1] + r[3] / 2
    ask("test-mouse", to=i, text="down", x=x, y=y)
    ask("test-mouse", to=i, text="up", x=x, y=y)

with Copy(keep=False) as c:
    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs)
    does = c.ai("codex", DOES)
    n = 0
    def codex(num, *events):
        log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{num:012d}.jsonl"
        open(log, "w").write("".join(events))
        return int(ask("new", run=f"{does} {log}")), log
    def runs(chat, words):
        global n
        n += 1
        out = f"{c.home}/said{n}"
        ask("send", to=str(chat), text=f"GHOSTDESK_HOME={c.home} {tool} {words} > {out}.new 2>&1; mv {out}.new {out}")
        until(lambda: os.path.exists(out), 12)
        return open(out).read().strip()

    busy, busy_log = codex(1, event("task_started"))
    idle, idle_log = codex(2, event("task_started"))
    boss, _ = codex(3, event("task_started"))
    asks = int(ask("new", run=c.ai("agy", ASKS)))
    check("chats are seen", bool(until(lambda: [status(i) for i in (busy, idle, boss, asks)] == ["working", "working", "working", "needs you"], 18)))

    with open(idle_log, "a") as f:
        f.write(event("task_complete"))
    check("one is done", bool(until(lambda: status(idle) == "done", 10)))
    said = c.gdesk("next", idle, "echo now$((6+1))")
    check("done and idle sends now", said.startswith("sent") and bool(until(lambda: "got:echo now7" in read(idle) or "now7" in read(idle), 8)))
    check("nothing left on a sent chat", "nothing held" in c.gdesk("next", idle))
    check("the line takes no room", pane(idle)["nextH"], 0)

    check("a busy chat holds the job", "held" in c.gdesk("next", busy, "echo later$((2+2))"))
    check("list shows it", "echo later" in c.gdesk("next", busy))
    check("the line names it", pane(busy)["next"].startswith("echo later") and pane(busy)["nextH"] > 0)
    time.sleep(1)
    check("not sent while it works", "later4" not in read(busy) and "got:echo later" not in read(busy))

    for i in range(2, 6):
        c.gdesk("next", busy, f"echo extra{i}")
    check("at most 5", "At most 5" in c.gdesk("next", busy, "echo extra6") and c.gdesk("next", busy).count("echo") == 5)
    check("drop one", "dropped" in c.gdesk("next", busy, "--drop", "5") and "extra5" not in c.gdesk("next", busy))
    c.gdesk("next", busy, "--drop", "all")
    c.gdesk("next", busy, "echo later$((2+2))")

    with open(busy_log, "a") as f:
        f.write(event("task_complete"))
    check("sent after a good finish", bool(until(lambda: "got:echo later" in read(busy) or "later4" in read(busy), 12)))
    check("then the line is gone", bool(until(lambda: pane(busy)["nextH"] == 0, 4)))

    held_q = c.gdesk("next", asks, "echo no")
    check("a question holds it", "Held:" in held_q and "asking" in held_q)
    time.sleep(2.5)
    check("never answers the question", "answered:" not in read(asks) and "got:echo no" not in read(asks))
    check("list says why", "Held:" in c.gdesk("next", asks))

    # failed turn
    u = "aaaaaaaa-0000-4000-8000-000000000001"
    cursor_log = f"{c.home}/ai/.cursor/projects/a/agent-transcripts/{u}/{u}.jsonl"
    os.makedirs(os.path.dirname(cursor_log), exist_ok=True)
    open(cursor_log, "w").write(json.dumps(dict(role="user", message=dict(content="work"))) + "\n")
    cur = int(ask("new", run=f"{c.ai('cursor-agent', READS)} --resume {u}", cwd=c.home))
    until(lambda: status(cur) == "working", 12)
    c.gdesk("next", cur, "echo failjob")
    with open(cursor_log, "a") as f:
        f.write(json.dumps(dict(type="turn_ended", status="failed")) + "\n")
    check("failed holds", bool(until(lambda: status(cur) == "failed", 10)))
    time.sleep(2.5)
    check("failed does not send", "failjob" not in read(cur) and "Held: it stopped with an error" in c.gdesk("next", cur))

    # half typed
    with open(idle_log, "a") as f:
        f.write(event("task_started"))
    until(lambda: status(idle) == "working", 8)
    with open(idle_log, "a") as f:
        f.write(event("task_complete"))
    until(lambda: status(idle) == "done", 10)
    ask("test-front", to=idle)
    ask("test-key", to=idle, text="x", code=7)
    time.sleep(0.3)
    check("half typed holds", "held" in c.gdesk("next", idle, "echo typed") or "Held:" in c.gdesk("next", idle, "echo typed"))
    time.sleep(2.5)
    check("half typed is not sent", "got:echo typed" not in read(idle))
    c.gdesk("next", idle, "--drop", "all")

    # the user vs an AI
    with open(busy_log, "a") as f:
        f.write(event("task_started"))
    until(lambda: status(busy) == "working", 8)
    c.gdesk("next", busy, "echo sample")
    said = runs(boss, f"next {busy} echo fromai")
    check("an AI can hold a job", "held" in said)
    with open(busy_log, "a") as f:
        f.write(event("task_complete"))
    check("the user's text arrives as typed", bool(until(lambda: "got:echo sample" in read(busy), 12)))
    check("only one job that turn", "fromai" not in read(busy) and "fromai" in c.gdesk("next", busy))
    time.sleep(0.2)
    with open(busy_log, "a") as f:
        f.write(event("task_started"))
    until(lambda: status(busy) == "working", 8)
    with open(busy_log, "a") as f:
        f.write(event("task_complete"))
    check("an AI's job has the From heading", bool(until(lambda: "[From" in read(busy) and "fromai" in read(busy), 14)))

    # × drops the line
    with open(busy_log, "a") as f:
        f.write(event("task_started"))
    until(lambda: status(busy) == "working", 8)
    c.gdesk("next", busy, "echo dropme")
    until(lambda: pane(busy)["nextH"] > 0, 4)
    click(busy, "nextDrop")
    check("× drops it", bool(until(lambda: pane(busy)["nextH"] == 0 and "nothing held" in c.gdesk("next", busy), 4)))

    c.gdesk("next", busy, "echo stay")
    ask("close", to=str(busy)); time.sleep(0.4)
    check("closed chat jobs are gone", "No chat called" in c.gdesk("next", busy) or "not in Ghostdesk" in c.gdesk("next", busy))

# restart: jobs wait until Send or another finish
with Copy() as c:
    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs)
    does = c.ai("codex", DOES)
    log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{9:012d}.jsonl"
    open(log, "w").write(event("task_started"))
    chat = int(ask("new", run=f"{does} {log}"))
    until(lambda: status(chat) == "working", 12)
    until(lambda: c.info(chat), 8)
    c.gdesk("next", chat, "echo afterrestart")
    check("held before restart", "afterrestart" in c.gdesk("next", chat))
    holder = c.info(chat)["holder"]
    c.stop()
    time.sleep(0.5)
    c.start()
    ids = [p["id"] for w in ask("test-state")["windows"] for p in w["panes"]]
    check("chat came back", chat in ids)
    check("job survived", "afterrestart" in c.gdesk("next", chat))
    time.sleep(3)
    check("after restart it is not sent yet", "got:echo afterrestart" not in read(chat) and "afterrestart" in c.gdesk("next", chat))
    until(lambda: pane(chat)["nextH"] > 0, 6)
    click(chat, "nextSend")
    check("Send after restart delivers it", bool(until(lambda: "got:echo afterrestart" in read(chat) or "afterrestart" in read(chat), 8)))
    ask("close", to=str(chat))

done()
