#!/usr/bin/env python3
"""What an AI may do in chats it did not open, messages that meet a question, and marks and names that must not get lost."""
import shlex
import json, os, re, subprocess, sys, threading, time, uuid
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, state, status, until, who, CMD, CTRL

ASKS = '#!/bin/zsh\nseq 100; echo "Run this command?"; echo "❯ 1. Yes"; echo "  2. No"; read x; echo "answered:$x"; sleep 99'
DOES = '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do eval "$l"; done' # an AI that runs what it is told
SAYS = '#!/bin/zsh\nprint -r -- "[$*]"; sleep 99'
# Ask as soon as the first bytes of a paste arrive. The CLI can take several seconds
# to start, so a wall-clock delay could put the question up before the paste starts.
BUSY = f'''#!{sys.executable}
import os, sys, time, tty, select
tty.setraw(0); asked = False; n = 0
while True:
    data = os.read(0, 65536) if select.select([0], [], [], .02)[0] else b""
    if data and not asked and sys.argv[1] == "ask":
        asked = True
        os.write(1, "\\r\\nRun rm -rf build?\\r\\n❯ 1. Yes\\r\\n  2. No\\r\\n".encode())
    if b"\\r" in data:
        os.write(1, b"\\r\\nPICKED YES\\r\\n" if asked else b"\\r\\nqueued\\r\\n"); time.sleep(99)
    n += 1
    if not asked and n % 25 == 0: os.write(1, b".")
'''
CLAUDE = '''#!%s
import json, os, sys, time
def say(s): json.dump(dict(status=s, sessionId="accc0000-0000-4000-8000-000000000001"), open(sys.argv[1] + "/" + str(os.getpid()) + ".json", "w"))
say("idle"); time.sleep(6); say("busy"); time.sleep(4); print("the answer", flush=True); say("idle"); time.sleep(99)
''' % sys.executable
tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"

def read(i):
    return ask("read", to=str(i))
def windows():
    return ask("test-state")["windows"]
def window(i):
    return next(w for w in windows() if any(p["id"] == int(i) for p in w["panes"]))
def found(section, words):
    ask("test-history", section=section)
    return until(lambda: ask("test-find", query=words)["names"], 4)

with Copy(keep=False) as c:
    does, n = c.ai("codex", DOES), 0
    def codex(i, *events, home=".codex"):
        folder = f"{c.home}/ai/{home}/sessions/2026/01/01"
        os.makedirs(folder, exist_ok=True)
        log = f"{folder}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{i:012d}.jsonl"
        open(log, "w").write("".join(events))
        return int(ask("new", run=f"CODEX_HOME={c.home}/ai/{home} {does} {log}")), log
    def runs(chat, words):
        """The program in a chat runs a gdesk command. Gives back what it said."""
        global n
        n += 1
        out = f"{c.home}/said{n}"
        ask("send", to=str(chat), text=f"GHOSTDESK_HOME={c.home} {shlex.quote(tool)} {words} > {out}.new 2>&1; mv {out}.new {out}")
        until(lambda: os.path.exists(out), 12)
        return open(out).read().strip()
    def outside(*args, session="0f000000-0000-7000-8000-000000000009"):
        """An AI whose chat can't be found, only its conversation."""
        r = subprocess.run([tool, *map(str, args)], env={**c.env, "CODEX_THREAD_ID": session}, capture_output=True, text=True, timeout=60)
        return (r.stdout + r.stderr).strip()
    def code(*args):
        return subprocess.run([tool, *map(str, args)], env=c.env, capture_output=True, text=True, timeout=60).returncode

    # A slow start, so it runs beside the rest: idle for 6 s before it takes its first message
    sessions = c.home + "/ai/.claude/sessions"
    os.makedirs(sessions)
    slow = c.gdesk("new", f"{c.ai('claude', CLAUDE)} {sessions}", "count the files").splitlines()[-1]
    waited = []
    waiting = threading.Thread(target=lambda: waited.append((c.gdesk("wait", slow, 40), read(slow))))
    waiting.start()

    boss, boss_log = codex(1, event("task_started"))
    busy, busy_log = codex(2, event("task_started"))
    second, _ = codex(3, event("task_started"), home=".codex2")
    asks = int(ask("new", run=c.ai("aider", ASKS)))
    shell = int(ask("new"))
    goose = c.ai("goose", BUSY)
    late = [int(ask("new", run=f"{goose} {mode}")) for mode in ("ask", "ask", "quiet")]
    check("all are seen", bool(until(lambda: [status(i) for i in (boss, busy, second, asks, *late)] == ["working"] * 3 + ["needs you"] + ["working"] * 3, 20)))

    # Whose chat is it
    check("an AI can't stop work in a chat it did not open", "still working" in runs(boss, f"key {busy} ctrl+c"))
    check("nor press keys there at all", "--asked" in runs(boss, f"key {busy} cmd+w") and str(busy) in who())
    check("an AI that can't be placed is still an AI", "waiting for the user" in outside("key", asks, "enter") and "still working" in outside("close", busy))
    check("the question is still open", "answered:" in read(asks), False)
    its = outside("new", f"{c.home}/ai/bin/aider")
    check("it runs the chat it opened itself", bool(until(lambda: status(its) == "needs you", 12)) and outside("key", its, "enter"), "pressed")
    check("another one does not", "you did not open it" in outside("close", its, session="0f000000-0000-7000-8000-000000000008") or status(its) != "working")
    manual_chat = int(runs(shell, f"new {c.home}/ai/bin/aider"))
    check("a chat opened manually has no AI owner", (bool(until(lambda: status(manual_chat) == "needs you", 12)), state(manual_chat)["opener"]), (True, ""))
    log = f"{c.home}/ai/.codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{4:012d}.jsonl"
    open(log, "w").write(event("task_started"))
    ask("send", to=str(shell), text=f"{does} {log}")
    until(lambda: status(shell) == "working", 10)
    check("also for an AI the user starts in that terminal later", "waiting for the user" in runs(shell, f"key {manual_chat} enter"))
    worker = int(runs(shell, f"new {c.home}/ai/bin/aider"))
    check("an AI's own chat is its own", state(worker)["opener"], str(shell))
    ask("key", to=str(shell), text="ctrl+c")
    check("until that AI ends", bool(until(lambda: state(worker)["opener"] == "", 10)))

    # The second ChatGPT account
    check("codex2 is the second account", ask("find", to="codex2").get("id"), str(second))
    fresh = c.home + "/codex"
    open(fresh, "w").write(f"#!{sys.executable}\nimport time; time.sleep(99)")
    os.chmod(fresh, 0o755)
    fresh = int(ask("new", run=f"CODEX_HOME={c.home}/ai/.codex2 {fresh}"))
    until(lambda: status(fresh) == "done", 12)
    said = c.gdesk("tell", "codex2", "hi")
    check("also before it has a log", f"{fresh} " in said and f"{second} " in said and f"{boss} " not in said)
    ask("close", to=str(fresh)); time.sleep(0.3)
    check("codex is only the first", "matches" in c.gdesk("tell", "codex", "hi") and f"{second} " not in c.gdesk("tell", "codex", "hi"))
    ask("close", to=str(second)); time.sleep(0.3)
    check("a closed one is not swapped for the other", c.gdesk("tell", "codex2", "hi").startswith("No chat called codex2"))

    # A question that comes up while a message goes in
    long = "Please look at this log. " * 1200
    def meets(i, *args):
        said = outside(*args)
        screen = read(late[i])
        return "Return was not pressed" in said and "Run rm -rf build?" in screen and "PICKED YES" not in screen
    check("a message stops at a question that just came up", meets(0, "tell", late[0], long))
    check("so does typing", meets(1, "type", late[1], long))
    check("without a question it is sent", (outside("type", late[2], "hello"), bool(until(lambda: "queued" in read(late[2])))), ("sent", True))

    # An answer that only looks like a question
    ask("send", to=str(busy), text="clear; print 'Turn it on:'; print '1. Allow Ghostdesk in System Settings'; print '2. Open it again'")
    with open(busy_log, "a") as f:
        f.write(event("task_complete"))
    check("numbered steps in an answer are not a question", until(lambda: status(busy) == "done", 9))
    check("and it still takes a message", c.gdesk("tell", busy, ": thanks").startswith("sent"))
    ask("send", to=str(busy), text="clear; print 'Build this plan?'; print '› 1. Yes, build it'; print '  2. No'")
    check("a marked choice after finishing is one", bool(until(lambda: status(busy) == "needs you", 9)))

    # Signs
    check("Find says new", [ask("test-front", to=shell), bool(found(0, "needs"))][1])
    ask("join", to=str(busy), text=str(shell))
    check("a joined window says who needs them", bool(until(lambda: "(needs you)" in window(busy)["title"])))
    ask("send", to=str(busy), text="clear")
    until(lambda: status(busy) == "done", 9)
    ask("split-off", to=str(busy))
    u = str(uuid.uuid4())
    cursor_log = f"{c.home}/ai/.cursor/projects/a/agent-transcripts/{u}/{u}.jsonl"
    os.makedirs(os.path.dirname(cursor_log))
    open(cursor_log, "w").write(json.dumps(dict(role="user", message=dict(content="make it harder"))) + "\n")
    cursor = int(ask("new", run=f"{c.ai('cursor-agent', DOES)} --resume {u}", cwd=c.home))
    until(lambda: status(cursor) == "working", 12)
    ask("test-front", to=shell)
    with open(cursor_log, "a") as f:
        f.write(json.dumps(dict(type="turn_ended", status="failed")) + "\n")
    with open(boss_log, "a") as f:
        f.write(event("task_complete"))
    check("a failed chat sends a notice", bool(until(lambda: [a for a in ask("test-alerts") if a["id"] == str(cursor) and "failed" in a["text"]], 9)))
    until(lambda: state(boss)["unseen"], 9)
    names = found(0, "")
    state_of = [next(x["status"] for x in who().values() if x["name"] == name) for name in names if name in {x["name"] for x in who().values()}]
    check("Find puts it above finished ones", state_of.index("failed") < state_of.index("done") if {"failed", "done"} <= set(state_of) else state_of)
    check("gdesk who says new", bool(re.search(rf"^ *{boss} .*done, new,", c.gdesk("who"), re.M)))

    # A long job that ends sends a notice: a user task, not a helper's, and not a short one
    def ends(n, seconds):
        i, log = codex(n, event("task_started"))
        until(lambda: status(i) == "working", 12)
        ask("test-front", to=shell)
        ask("test-worked", to=i, x=seconds)
        with open(log, "a") as f:
            f.write(event("task_complete"))
        until(lambda: status(i) == "done", 9)
        said = [a["text"] for a in ask("test-alerts") if a["id"] == str(i)]
        return i, log, said
    long_one, long_log, said = ends(5, 1500)
    check("a long job that ends sends a notice", said, ["It worked for 25 minutes: no task named"])
    with open(long_log, "a") as f:
        f.write(event("task_started"))
    check("it goes away when work goes on", until(lambda: status(long_one) == "working" and not [a for a in ask("test-alerts") if a["id"] == str(long_one)], 9))
    short_one, _, said = ends(6, 300)
    check("a short job does not", said, [])
    for i in (long_one, short_one):
        ask("close", to=str(i))

    # Moving windows about is not looking at them
    ask("test-front", to=shell)
    before = {p["id"] for w in windows() for p in w["panes"] if p["unseen"]}
    ask("test-key", to=shell, text="j", code=38, mods=CTRL | CMD); time.sleep(1)
    now = {p["id"] for w in windows() for p in w["panes"] if p["unseen"]}
    check("joining all windows keeps the new marks", (len(windows()), boss in before, before - now), (1, True, set()))
    ask("test-key", to=shell, text="z", code=6, mods=CTRL | CMD); time.sleep(1)
    check("so does undoing it", {p["id"] for w in windows() for p in w["panes"] if p["unseen"]}, now)

    waiting.join()
    check("wait does not take a slow start for an answer", waited and (waited[0][0], "the answer" in waited[0][1]), ("done", True))

    # A name lasts as long as the conversation
    ask("name", to=str(cursor), text="Maps")
    ask("close", to=str(cursor)); time.sleep(0.5)
    check("a closed chat is found by its name", found(4, "maps"), ["Cursor · Maps"])
    again = ask("reopen")
    check("and comes back with it", until(lambda: "Maps" in window(again)["title"]))
    ask("name", to=str(again), text="A name that is far too long for a small title bar")
    check("a cut name says so", "A name that is far too long f…" in window(again)["title"])

    # A new window never hides another
    for i in (boss, busy, *late, asks):
        ask("close", to=str(i))
    for _ in range(12):
        ask("test-key", to=shell, text="n", code=45, mods=CMD)
    time.sleep(1)
    corners = [(round(w["frame"][0]), round(w["frame"][1] + w["frame"][3])) for w in windows()]
    check("new windows never open exactly on another", (len(corners) > 12, len(corners) - len(set(corners))), (True, 0))

    # Slips in a command
    check("wait says how to name several", (code("wait", 3, 4, 5), "gdesk wait 3,4,5" in c.gdesk("wait", 3, 4, 5)), (1, True))
    count = len(who())
    check("close and key take one chat", ("Usage" in c.gdesk("close", shell, 1), "Usage" in c.gdesk("key", shell, "a", "b"), len(who())), (True, True, count))
    check("a wrong AI in a list opens nothing", (c.gdesk("new", "claude,codx", "hi"), len(who())), ("No AI or program called codx. Did you mean codex?", count))
    check("a wrong option is not part of the job", (c.gdesk("new", "echo", "--coppy", "fix", "go"), len(who())), ("Unknown option --coppy. Did you mean --copy?", count))
    i = c.gdesk("new", f"{c.ai('agy', SAYS)} --model x", "do it").splitlines()[-1]
    check("options before a job", bool(until(lambda: "[--model x -i do it]" in read(i))))
    repo = c.home + "/work/repo"
    os.makedirs(repo)
    git = ["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t"]
    for words in (["init", "-q"], ["commit", "-q", "--allow-empty", "-m", "x"], ["branch", "fix-printf"]):
        subprocess.run(git + words, check=True)
    said = c.gdesk("new", "echo,printf", "go", "--cwd", repo, "--copy", "fix")
    check("a team is copied whole or not at all", ("Nothing was made" in said, os.path.exists(c.home + "/work/.gdesk-copies")), (True, False))
done()
