#!/usr/bin/env python3
"""The title says how long a chat has been working or done, by its log's own clock."""
import datetime, json, os, sys
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, status, until

DOES = '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do eval "$l"; done' # an AI whose log stays open, as Codex's does

def line(kind, minutes_ago, **more):
    t = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=minutes_ago, seconds=10)
    return json.dumps({"timestamp": t.strftime("%Y-%m-%dT%H:%M:%S.000Z"), "type": "event_msg", "payload": {"type": kind, **more}}) + "\n"
def title(i):
    return next(w["title"] for w in ask("test-state")["windows"] for p in w["panes"] if p["id"] == i)

with Copy(keep=False) as c:
    does = c.ai("codex", DOES)
    folder = f"{c.home}/ai/.codex/sessions/2026/01/01"
    os.makedirs(folder, exist_ok=True)
    def codex(i, *events):
        log = f"{folder}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{i:012d}.jsonl"
        open(log, "w").write("".join(events))
        return int(ask("new", run=f"CODEX_HOME={c.home}/ai/.codex {does} {log}")), log
    busy, log = codex(1, line("task_started", 12))
    answered, _ = codex(2, line("task_started", 75), line("agent_message", 65, message="Fixed."), line("task_complete", 64))
    fresh, _ = codex(3, line("task_started", 5), line("task_complete", 0))
    check("all three are seen", bool(until(lambda: status(busy) == "working" and status(answered) == status(fresh) == "done", 20)))
    check("a busy chat says how long", bool(until(lambda: "working 12m" in title(busy), 5)) or title(busy))
    check("a finished one says since when", bool(until(lambda: "done 1h 4m" in title(answered), 5)) or title(answered))
    check("under a minute it says nothing extra", title(fresh).rstrip().endswith("done") or title(fresh))
    check("gdesk who keeps its own words", status(answered), "done")
    open(log, "a").write(line("task_complete", 3))
    check("and the time starts again with a new status", bool(until(lambda: "done" in title(busy) and " 3m" in title(busy), 15)) or title(busy))
done()
