"""Both Claude launchers share one transcript tree. Only run in check.sh's hidden copy."""
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import time

home = Path(os.environ["GHOSTDESK_HOME"])
root = Path(os.environ["GHOSTDESK_LOGS"])
assert root == home / "ai" and home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()


def g(*args):
    return subprocess.check_output(["./gdesk", *args], text=True, timeout=15).strip()


def raw(op, **fields):
    return json.loads(g("raw", json.dumps(dict(op=op, **fields))))


def check(label, passed):
    assert passed, label
    print("ok   ", label)


launchers = raw("test-launchers")
check("Claude menu uses primary launcher", launchers.get("New Claude Chat") == "claude")
check("Claude 2 menu uses alternate launcher", launchers.get("New Claude 2 Chat") == "claude2")

sessions = root / ".claude/sessions"
projects = root / ".claude/projects/test-logins"
second = root / ".claude2"
fake = root / "bin/claude"
for folder in (sessions, projects, second, fake.parent):
    folder.mkdir(parents=True, exist_ok=True)
with (second / ".claude.json").open("x") as out:
    json.dump({"oauthAccount": {"accountUuid": "second"}}, out)
with fake.open("x") as out:
    # macOS hides the config directory of a system shell process. Use a regular
    # user executable like the real Claude binary for the session owner.
    out.write(f"""#!{sys.executable}
import json, os, sys
from pathlib import Path
with (Path({str(sessions)!r}) / (str(os.getpid()) + '.json')).open('w') as session:
    json.dump(dict(status='idle', sessionId=sys.argv[1]), session)
input()
""")
fake.chmod(0o700)

chats = {}
try:
    for n, command in enumerate(("claude", "claude2"), 1):
        sid = f"accc0000-0000-4000-8000-{n:012d}"
        with (projects / (sid + ".jsonl")).open("x") as out:
            print(json.dumps(dict(type="session-owner", accountUuid="second" if n == 2 else "first")), file=out)
            print(json.dumps(dict(type="user", cwd=str(root), message=dict(content=f"Login test {n}"))), file=out)
        start = ("CLAUDE_CONFIG_DIR=" + shlex.quote(str(second)) + " ") if n == 2 else ""
        chats[command] = (sid, g("new", "--cwd", str(root), start + shlex.join([str(fake), sid])))
    until = time.monotonic() + 10
    while time.monotonic() < until:
        if all(raw("find", to=pane)["matched"] for _, pane in chats.values()):
            break
        time.sleep(.3)
    saved = {row["id"]: row["name"] for row in json.loads(g("history", "--json"))}
    for command, (sid, pane) in chats.items():
        label = "Claude 2" if command == "claude2" else "Claude"
        live = raw("find", to=command)
        check(label + " resolves its own running terminal", live["id"] == pane and live["matched"])
        check(label + " live and saved labels agree", live["name"].startswith(label) and saved[sid] == label)
        check(label + " reopens on its own login", g("resume", sid, "--show") == f"{command} --resume {sid}")
    check("Claude 2 also accepts a space", raw("find", to="Claude 2")["id"] == chats["claude2"][1])
    hits = json.loads(g("history", "claude2", "--json"))
    check("find the second login by launcher", [c["id"] for c in hits] == [chats["claude2"][0]])
finally:
    for _, pane in chats.values():
        g("close", pane)
