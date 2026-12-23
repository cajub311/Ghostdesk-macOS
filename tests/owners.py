#!/usr/bin/env python3
"""Who may do what to a chat: a shell an AI opened, a busy shell, the keyboard when an AI moves chats, and a changes pane."""
import os, subprocess, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, state, status, until, CMD, CTRL

ASKS = '#!/bin/zsh\nseq 100; echo "Run this command?"; echo "❯ 1. Yes"; echo "  2. No"; read x; echo "answered:$x"; sleep 99'
DOES = '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do eval "$l"; done' # an AI that runs what it is told
tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"

def read(i):
    return ask("read", to=str(i))
def windows():
    return ask("test-state")["windows"]
def ids():
    return [p["id"] for w in windows() for p in w["panes"]]
def typing():
    """The chat that gets what the user types. Every window remembers one, so only the window with the keyboard counts."""
    return next((p["id"] for w in windows() for p in w["panes"] if w["key"] and p["typing"]), 0)
def front(i=None):
    ask("test-front", **({"to": i} if i else {})); time.sleep(0.2)
def press(text, code=0, **more):
    """A key in the window that has the keyboard."""
    for w in windows():
        if w["key"]:
            ask("test-key", to=w["panes"][0]["id"], text=text, code=code, **more)
def changes():
    return {p["id"]: os.path.basename(p["cwd"]) for w in windows() for p in w["panes"] if p["kind"] == "changes"}

with Copy() as c:
    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs)
    does, n = c.ai("codex", DOES), 0
    def ai(i):
        """The command that starts a pretend AI, and its log."""
        log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{i:012d}.jsonl"
        open(log, "w").write(event("task_started"))
        return f"{does} {log}", log
    def runs(chat, words):
        """The program in a chat runs a gdesk command. Gives back what it said."""
        global n
        n += 1
        out = f"{c.home}/said{n}"
        ask("send", to=str(chat), text=f"GHOSTDESK_HOME={c.home} {tool} {words} > {out}.new 2>&1; mv {out}.new {out}")
        until(lambda: os.path.exists(out), 12)
        return open(out).read().strip()
    def outside(*args):
        """An AI in another app."""
        r = subprocess.run([tool, *map(str, args)], env={**c.env, "CODEX_THREAD_ID": "0f000000-0000-7000-8000-000000000009"}, capture_output=True, text=True, timeout=60)
        return (r.stdout + r.stderr).strip()
    def new(**kw):
        i = int(ask("new", **kw))
        until(lambda: c.info(i), 12)
        return i
    def answered():
        time.sleep(0.4)
        return "answered:" in read(asks)

    boss = new(run=ai(1)[0])
    asks = new(run=c.ai("aider", ASKS))
    check("the AI and the question are seen", bool(until(lambda: status(boss) == "working" and status(asks) == "needs you", 15)))

    # 1. A shell an AI opened is still that AI
    shell = int(runs(boss, "new"))
    runs(boss, f'type {shell} "GHOSTDESK_HOME={c.home} {tool} key {asks} enter"')
    time.sleep(1.2)
    check("the type trick does not answer the user's question", answered(), False)
    check("a shell the AI opened cannot answer it either", "waiting for the user" in runs(shell, f"key {asks} enter"))
    inner = int(runs(shell, "new"))
    check("a shell that shell opened is still the AI", (state(inner)["opener"], "waiting for the user" in runs(inner, f"key {asks} enter")), (str(boss), True))
    helper = int(runs(boss, f"new '{ai(2)[0]}'"))
    until(lambda: status(helper) == "working", 12)
    deep = int(runs(helper, "new"))
    check("a helper's shell is the helper's", state(deep)["opener"], str(helper))
    ask("key", to=str(helper), text="ctrl+c")
    until(lambda: state(deep)["opener"] != str(helper), 10)
    check("when the helper ends it is the AI's, not the user's", (state(deep)["opener"], "waiting for the user" in runs(deep, f"key {asks} enter")), (str(boss), True))
    ask("send", to=str(helper), text=ai(2)[0])
    until(lambda: status(helper) == "working", 12)
    deeper = int(runs(helper, "new"))
    ask("close", to=str(helper)); time.sleep(0.3)
    check("also when the helper is closed", (state(deeper)["opener"], "waiting for the user" in runs(deeper, f"key {asks} enter")), (str(boss), True))
    their = new()
    ask("send", to=str(their), text=ai(3)[0])
    until(lambda: status(their) == "working", 12)
    check("an AI in the user's shell is an AI", "waiting for the user" in runs(their, f"key {asks} enter"))
    ask("key", to=str(their), text="ctrl+c")
    until(lambda: not status(their), 10)
    check("when it ends the shell is their again", (runs(their, f"key {asks} enter"), answered()), ("pressed", True))
    for i in (asks, their, inner, deep, deeper):
        ask("close", to=str(i))

    # 2. A busy shell the user opened is not closed by an AI
    busy, idle = new(), new()
    time.sleep(1)
    ask("send", to=str(busy), text="sleep 300"); time.sleep(0.8)
    said = runs(boss, f"close {busy}")
    check("an AI cannot close a busy shell it did not open", "still working" in said and "--asked" in said and busy in ids())
    check("nor stop what runs in it", "still working" in runs(boss, f"key {busy} ctrl+c"))
    check("an idle shell may still be closed", (runs(boss, f"close {idle}"), idle in ids()), ("closed", False))
    ask("send", to=str(shell), text="sleep 300"); time.sleep(0.8)
    check("the AI may close a busy shell it opened itself", runs(boss, f"close {shell}"), "closed")
    check("the user's word is enough", (runs(boss, f"close {busy} --asked"), busy in ids()), ("closed", False))

    # 3. An AI moves chats while the user types
    asks, three, five = new(run=c.ai("agy", ASKS)), new(), new()
    command, log = ai(4)
    other = new(run=command)
    check("the next question is open", bool(until(lambda: status(asks) == "needs you" and status(other) == "working", 15)))
    ask("join", to=str(asks), text=str(three))
    front(three)
    check("the user is typing in 3", typing(), three)
    said = runs(boss, f"join {three} {five}"); press("\r", 36)
    check("an AI join leaves the keyboard on the chat that had it", (said, typing(), answered()), ("joined", three, False))
    ask("join", to=str(asks), text=str(three))
    front(three)
    said = runs(boss, f"split-off {three}"); press("\r", 36)
    check("an AI split leaves the keyboard on that chat too", (said, typing(), answered()), ("on its own", three, False))
    ask("join", to=str(other), text=str(three))
    front(three)
    with open(log, "a") as f:
        f.write(event("task_complete"))
    until(lambda: state(other)["unseen"], 9)
    runs(boss, f"join {three} {five}")
    check("a finished chat next to it is still marked new", (typing(), state(other)["unseen"]), (three, True))
    press("f", 3, mods=CMD); time.sleep(0.3)
    press("j"); runs(boss, f"join {other} {three}"); press("q"); runs(boss, f"split-off {three}"); press("k"); time.sleep(0.4)
    last = read(three).rstrip().splitlines()[-1]
    check("what the user types in a search box stays out of the chat", (typing(), [x for x in "jqk" if last.endswith(x)]), (three, []))
    press("\x1b", 53); time.sleep(0.2)
    front()
    runs(boss, f"join {three} {five}")
    check("the keyboard is not taken while the user is in another app", [w["key"] for w in windows() if w["key"]], [])
    ask("split-off", to=str(three)); ask("join", to=str(asks), text=str(three))
    front(three)
    said = runs(boss, f"close {three}"); press("\r", 36)
    check("closing their chat does not send their Return to a question", (said, answered()), ("closed", False))
    front(asks); press("\r", 36)
    check("until the user goes to it himself", answered())

    # 4. A changes pane is reused only for the same folder or the same chat
    a, b, d = (f"{c.home}/{x}" for x in "abd")
    for x in (a, b, d):
        os.makedirs(x)
    three = new()
    pane_a, pane_b = int(runs(boss, f"changes {a}")), int(runs(three, f"changes {b}"))
    check("another chat does not repoint a changes pane", changes(), {pane_a: "a", pane_b: "b"})
    check("the same folder reuses the pane that shows it", (int(runs(three, f"changes {a}")), changes()), (pane_a, {pane_a: "a", pane_b: "b"}))
    check("the same chat reuses its own", (int(runs(three, f"changes {d}")), changes()), (pane_b, {pane_a: "a", pane_b: "d"}))
    far = int(outside("changes", c.home))
    check("so does an AI in another app", (int(outside("changes", b)), changes().get(far)), (far, "b"))
    time.sleep(3) # one round of saving
    c.stop(); c.start()
    until(lambda: status(boss) == "working", 12)
    was = changes()
    check("after a restart it still does", (len(was), sorted(changes().values()) if runs(boss, f"changes {c.home}") else ""), (3, sorted(["b", "d", os.path.basename(c.home)])))
done()
