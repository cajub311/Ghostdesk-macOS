"""Fixture-only conversation discovery, resume and last-quit tests for check.sh."""
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import time

root = Path(os.environ["GHOSTDESK_LOGS"])
assert root == Path(os.environ["GHOSTDESK_HOME"]) / "ai" and root.parent.name.startswith("gdesk.")
active, codex = sys.argv[1:3]
claude, grok, agy, cursor, work, helper = [f"ffb00000-0000-7000-8000-{i:012d}" for i in range(6)]
oc = "ses_test123"
cwd = str(root)


def write(path, *items):
    f = root / path
    f.parent.mkdir(parents=True, exist_ok=True)
    with f.open("x") as out:
        for item in items:
            print(json.dumps(item), file=out)


def g(*args, fail=False):
    r = subprocess.run(["./gdesk", *args], text=True, capture_output=True, timeout=15)
    assert (r.returncode != 0) == fail, (args, r.stderr)
    return (r.stderr if fail else r.stdout).strip()


def raw(op, **kw):
    return json.loads(g("raw", json.dumps(dict(op=op, **kw))))


def until(test):
    end = time.monotonic() + 6
    while time.monotonic() < end:
        if test():
            return True
        time.sleep(.1)
    return False


def check(label, condition):
    assert condition, label
    print("ok   ", label)


write(f".claude/projects/one/{claude}.jsonl", dict(type="user", cwd=cwd, message=dict(content="Blueberry pie 🥧")))
write(f".claude/projects/two/{claude}.jsonl", dict(type="user", cwd=cwd, message=dict(content="Blueberry pie 🥧")))
write(f".grok/sessions/%2Ftmp/{grok}/chat_history.jsonl", dict(type="user", content="raspberry"))
write(f".gemini/antigravity-cli/brain/{agy}/.system_generated/logs/transcript.jsonl",
      dict(type="USER_INPUT", content="<USER_REQUEST>Banana</USER_REQUEST>"))
write(f".cursor/projects/a/agent-transcripts/{cursor}/{cursor}.jsonl", dict(role="user", message=dict(content="Mango")))
write(f".cursor/chats/hash/{cursor}/meta.json", dict(cwd=cwd))
for session in (work, helper):
    write(f".codex2/sessions/2026/01/01/rollout-2026-01-01T00-00-00-{session}.jsonl",
          dict(type="session_meta", payload=dict(id=session, cwd=cwd, source="cli" if session == work else {"subagent": {}})),
          dict(type="event_msg", payload=dict(type="user_message", message="Kiwi")))
db = root / ".local/share/opencode/opencode.db"
db.parent.mkdir(parents=True, exist_ok=True)
with sqlite3.connect(db) as con:
    con.execute("create table session_v2(id text,title text,directory text,time_updated integer,parent_id text,time_archived integer)")
    for key in (oc, "ses_bad;echo"):
        con.execute("insert into session_v2 values(?,?,?,1000,null,null)", (key, "Pineapple", cwd))
con.close()
rows = json.loads(g("history", "--json"))
check("six agents, both Codex accounts, no duplicate or helper", {r["id"] for r in rows} == {claude, codex, grok, agy, cursor, work, oc} and len(rows) == 7)
check("find saved by AI and words", "Blueberry pie 🥧" in g("history", "CLAUDE", "berry"))
for session, prefix in [(claude, "claude --resume"), (codex, "codex resume"), (work, "codex2 resume"),
                        (grok, "grok --resume"), (agy, "agy --conversation"),
                        (cursor, "cursor-agent --resume"), (oc, "opencode --session")]:
    check("resume preview " + prefix, g("resume", session, "--show") == prefix + " " + session)
check("refuse ambiguous prefix", "longer" in g("resume", "ffb0", fail=True))
check("refuse unknown ID", "No saved" in g("resume", "ses_bad;echo", fail=True))
check("return existing chat", g("resume", codex) == active)
check("remember local session IDs only", raw("test-history", text="save") == [codex])
check("last quit filters history", [r["id"] for r in json.loads(g("history", "--last", "--json"))] == [codex])
check("no closed AI after closing plain terminals", "No recently closed" in g("reopen", fail=True))
check("cannot pin a shell", "No saved" in g("pin", "1", fail=True))
check("cannot pin an ambiguous saved chat", "longer" in g("pin", "ffb0", fail=True))
g("pin", "#" + active)
pinned = json.loads(g("history", "--pinned", "--last", "--json"))
check("pins use the conversation ID and link to the open pane", len(pinned) == 1 and pinned[0]["id"] == codex
      and pinned[0]["pinned"] and pinned[0]["openID"] == active)
check("pin file contains only the ID", json.loads((root.parent / "pinned-chats.json").read_text()) == [codex])
check("history shows an open pin", "★ Open #" + active in g("history", "codex", "--pinned"))
g("unpin", codex)
raw("test-history", section=0)
check("Find by exact number with AI", until(lambda: raw("test-find", query="#" + active + " Codex")["names"] == ["Codex Blue"]))
check("Find prioritizes an open number", raw("test-find", query=active)["selected"] == active)
raw("test-history", section=1)
check("Saved tab searches old prompts", until(lambda: raw("test-find", query="blueberry")["names"] == ["Claude"]))
check("Cmd+D pins the selected saved chat", raw("test-find", text="pin") and claude in g("history", "--pinned"))
raw("test-find", query="")
preview = Path(raw("test-find", text="shot"))
check("Find renders saved rows, pin and open indicators", preview.parent == root.parent / "pictures" and preview.stat().st_size > 5000)
print("Find preview", preview, flush=True)
raw("test-history", section=3)
check("Pinned tab has just the selected chat", until(lambda: raw("test-find")["names"] == ["Claude"]))
check("Cmd+D unpins without opening the chat", raw("test-find", text="pin") and raw("test-find")["names"] == [])
g("pin", claude)
check("CLI pin updates an open Find panel", raw("test-find")["selected"] == claude)
raw("test-find", text="pick")
time.sleep(1)
pane = g("resume", claude)
check("one new pane even after two clicks", len([r for r in json.loads(g("who", "--json")) if r["in"] == "Ghostdesk"]) == 4)
check("hidden resume runs a stand-in", "TEST claude --resume" in g("read", pane))
check("history links a starting pane before its first scan", "Open #" + pane in g("history", "--pinned"))
check("save also counts a chat starting up", set(raw("test-history", text="save")) == {codex, claude})
g("close", pane)
check("no stale chat in Last Quit", raw("test-history", text="save") == [codex])
again = g("reopen")
check("reopen after close and resume share one pane", again != pane and g("resume", claude) == again)
check("reopen exhausts once", "No recently closed" in g("reopen", fail=True))
g("close", again)
raw("test-key", to=1, code=17, text="T", mods=(1 << 20) | (1 << 17))
check("Cmd+Shift+T restores last closed chat", until(lambda: claude in raw("test-history", text="save")))
g("close", g("resume", claude))
g("close", g("resume", grok))
check("recently closed chats are newest first", [r["id"] for r in json.loads(g("history", "--closed", "--json"))] == [grok, claude])
raw("test-history", section=4)
check("Closed tab can go back two chats", until(lambda: raw("test-find")["names"] == ["Grok", "Claude"]))
raw("test-find", query="blueberry", text="pick")
check("picking a closed chat removes just that chat", until(lambda: [r["id"] for r in json.loads(g("history", "--closed", "--json"))] == [grok]))
g("close", g("resume", claude))
raw("test-history", text="save")
with sqlite3.connect(db) as con:
    con.execute("update session_v2 set time_archived=1234")
con.close()
check("refuse archived OpenCode session", "no longer available" in g("resume", oc, fail=True))
raw("test-history", section=2)
check("Last Quit tab", raw("test-find", query="codex")["names"] == ["Codex"])
raw("test-find", text="pick")
