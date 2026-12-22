"""Hidden check.sh fixture for a Codex resume whose server holds the log."""
from datetime import datetime
import json
import os
from pathlib import Path
import shlex
import subprocess
import time

home = Path(os.environ["GHOSTDESK_HOME"])
root = Path(os.environ["GHOSTDESK_LOGS"])
assert root == home / "ai" and home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()
folder = (root / "resume-project").resolve()
folder.mkdir()
script = folder / "codex"
with script.open("x") as out:
    out.write("#!/bin/zsh\nprintf '\\033]0;Same topic | Codex\\007'\nread -r line\n")
script.chmod(0o700)

# Codex uses timestamped IDs and files the log under the local creation day.
made = datetime(2026, 3, 9, 12)
stamp = f"{int(made.timestamp() * 1000):012x}"
target, neighbor, missing = [f"{stamp[:8]}-{stamp[8:]}-7000-8000-{n:012d}" for n in range(3)]
account = root / ".codex2"
day = account / "sessions" / made.strftime("%Y/%m/%d")
day.mkdir(parents=True)
with (account / "session_index.jsonl").open("x") as index:
    for sid, task in [(target, "Requested"), (neighbor, "Wrong neighbor")]:
        print(json.dumps(dict(id=sid, thread_name="Same topic")), file=index)
        with (day / f"rollout-{made:%Y-%m-%dT%H-%M-%S}-{sid}.jsonl").open("x") as log:
            print(json.dumps(dict(type="session_meta", payload=dict(cwd=str(folder)))), file=log)
            print(json.dumps(dict(type="event_msg", payload=dict(type="user_message", message=task))), file=log)


def g(*args):
    return subprocess.check_output(["./gdesk", *args], text=True, timeout=15).strip()


panes = []
try:
    for sid in (target, missing):
        panes.append(g("new", "--cwd", str(folder), shlex.join([str(script), "resume", sid])))
    until = time.monotonic() + 12
    while True:
        rows = {c["id"]: c for c in json.loads(g("who", "--json")) if c["id"] in panes}
        if len(rows) == 2 and all(c["title"] == "Same topic" for c in rows.values()):
            break
        assert time.monotonic() < until, rows
        time.sleep(.25)
    good, absent = (rows[p] for p in panes)
    assert good["matched"] and good["task"] == "Requested", good
    print("ok    Codex resume ID wins over a newer chat with the same title")
    assert not absent["matched"], absent
    print("ok    Missing Codex resume ID cannot borrow a neighbor's log")
finally:
    for pane in panes:
        g("close", pane)
