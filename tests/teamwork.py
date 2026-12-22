#!/usr/bin/env python3
"""What one AI may do to the others, long first messages, waiting for several, finished chats and the menu."""
import shlex
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, state, status, until, who, CMD

ASKS = '#!/bin/zsh\nseq 100; echo "Run this command?"; echo "❯ 1. Yes"; echo "  2. No"; read x; echo "answered:$x"; sleep 99'
DOES = '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do eval "$l"; done' # an AI that runs what it is told
SAYS = '#!/bin/zsh\nfor a in "$@"; do print -r -- "[${#a}:$(print -rn -- "$a" | md5)]"; done; sleep 99'


with Copy(keep=False) as c:
    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs)
    does = c.ai("codex", DOES)
    def codex(n, *events):
        log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{n:012d}.jsonl"
        open(log, "w").write("".join(events))
        return int(ask("new", run=f"{does} {log}")), log
    boss, boss_log = codex(1, event("task_started"))
    busy, busy_log = codex(2, event("task_started"))
    asks = int(ask("new", run=c.ai("agy", ASKS)))
    check("all three are seen", bool(until(lambda: [status(i) for i in (boss, busy, asks)] == ["working", "working", "needs you"], 15)))
    tool = os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/gdesk"
    n = 0
    def boss_runs(words):
        """The pretend AI runs a gdesk command. Gives back what it said."""
        global n
        n += 1
        out = f"{c.home}/said{n}"
        ask("send", to=str(boss), text=f"GHOSTDESK_HOME={c.home} {shlex.quote(tool)} {words} > {out}.new 2>&1; mv {out}.new {out}")
        until(lambda: os.path.exists(out), 12)
        return open(out).read().strip()
    check("the test's AI knows itself", boss_runs("me"), str(boss))
    for words in (f"key {asks} enter", f"type {asks} 1", f"close {asks}"):
        check(f"an AI can't {words.split()[0]} a question it did not cause", "waiting for the user" in boss_runs(words) and "--asked" in boss_runs(words))
    check("the question is still open", "answered:" in ask("read", to=str(asks)), False)
    check("nor close a busy chat", "still working" in boss_runs(f"close {busy}") and status(busy) == "working")
    mine = int(boss_runs(f"new {c.home}/ai/bin/agy"))
    check("its own chat asks too", bool(until(lambda: status(mine) == "needs you", 12)))
    boss_runs(f"key {mine} enter")
    check("it can answer the chat it opened", bool(until(lambda: "answered:" in ask("read", to=str(mine)))))
    check("and close it", boss_runs(f"close {mine}"), "closed")
    boss_runs(f"key {asks} enter --asked")
    check("the user's word is enough", bool(until(lambda: "answered:" in ask("read", to=str(asks)))))
    ask("close", to=str(asks)); time.sleep(0.3)
    check("the user is never stopped", str(asks) in who(), False)

    # Finished while the user was looking somewhere else
    ask("test-front", to=boss)
    with open(busy_log, "a") as f:
        f.write(event("task_complete"))
    check("a finished chat waits to be seen", bool(until(lambda: state(busy)["unseen"], 8)))
    check("its status word stays the same", status(busy), "done")
    ask("test-key", to=boss, text="y", code=16, mods=CMD)
    time.sleep(0.5)
    front = next(w["focused"] for w in ask("test-state")["windows"] if any(p["id"] == busy for p in w["panes"]))
    check("⌘Y goes to it", front, busy)
    ask("test-front", to=busy)
    check("and then it has been seen", bool(until(lambda: not state(busy)["unseen"])))

    # Waiting for several
    third, third_log = codex(3, event("task_started"))
    until(lambda: status(third) == "working", 8)
    check("the first of several", c.gdesk("wait", f"{busy},{third}", 20, "--any").startswith(f"#{busy} "))
    check("not all are done", "still working" in c.gdesk("wait", f"{busy},{third}", 6))
    with open(third_log, "a") as f:
        f.write(event("task_complete"))
    said = c.gdesk("wait", f"{busy},{third}", 20).splitlines()
    check("all of them", sorted(l.split()[0] for l in said) == sorted([f"#{busy}", f"#{third}"]) and all(l.endswith("done") for l in said))
    check("one alone answers as before", c.gdesk("wait", busy, 20), "done")

    # Long and odd first messages arrive whole
    import hashlib
    for name, before in (("claude", 0), ("agy", 1), ("opencode", 1)):
        path = c.ai(name, SAYS)
        for job in ("short one", "x" * 1500, "it's \"$HOME\" `date` ü👋 " * 400, "two\nlines\tand a tab", "- starts with a dash"):
            chat = c.gdesk("new", path, job).splitlines()[-1]
            sent = " " + job if job.startswith("-") else job
            want = f"[{len(sent)}:{hashlib.md5(sent.encode()).hexdigest()}]"
            check(f"{name} gets a job of {len(job)} letters", bool(until(lambda: want in ask("read", to=chat).replace("\n", ""), 12)))
            ask("close", to=chat)
    check("no job is left on disk", os.listdir(c.home + "/jobs"), [])

    # The menu
    report = {"at": "9:41 AM", "best": "", "ais": [
        {"name": "Claude Code", "limits": [{"what": "Session", "used": 12, "when": "resets 9 PM"}, {"what": "Week", "used": 40, "when": ""}]},
        {"name": "Claude Code 2", "limits": [{"what": "Week", "used": 100, "when": ""}]},
        {"name": "Codex / GPT", "limits": [{"what": "Weekly", "used": 44, "when": ""}]},
        {"name": "Cursor", "limits": [{"what": "Included", "used": 100, "when": ""}, {"what": "Auto", "used": 4, "when": ""}]}]}
    badges = {t: b for t, b, _ in ask("test-limits", text=json.dumps(report))}
    check("the menu shows what is used up", badges, {"New Claude Chat": "40% used", "New Claude 2 Chat": "used up", "New Codex Chat": "44% used", "New Cursor Chat": "1 of 2 limits full"})
    check("nonsense changes nothing", len(ask("test-limits", text="oops")), 4)
    check("peek stays on the screen", [ask("test-grid", n=n, w=1470, h=890) for n in (1, 4, 24, 40)], [[1, 1], [3, 2], [3, 8], [4, 10]])
    old = set(who())
    ask("test-front", to=boss)
    ask("test-team", ais=["echo", "printf"], text="  same question?  ", cwd=c.home)
    check("one question to several AIs", bool(until(lambda: len(set(who()) - old) == 2, 12)))
    new = sorted(set(who()) - old, key=int)
    check("each gets it", bool(until(lambda: all("\nsame question?" in ask("read", to=i) for i in new))))
    check("and they are the user's, not the front AI's", [state(int(i))["opener"] for i in new], ["", ""])
    check("in one window", any({int(i) for i in new} == {p["id"] for p in w["panes"]} for w in ask("test-state")["windows"]))
done()
