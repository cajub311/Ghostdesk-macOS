#!/usr/bin/env python3
"""Saved conversations can be searched by words, including closed chats."""
import json, os, sqlite3, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until

IDS = {
    "claude": "aaaaaaaa-0000-4000-8000-000000000011",
    "codex": "aaaaaaaa-0000-4000-8000-000000000012",
    "grok": "aaaaaaaa-0000-4000-8000-000000000013",
    "cursor": "aaaaaaaa-0000-4000-8000-000000000014",
    "agy": "aaaaaaaa-0000-4000-8000-000000000015",
    "opencode": "ses_pastjob1",
}


def write(path, *rows):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        for row in rows:
            f.write(json.dumps(row) + "\n")


with Copy(keep=False) as c:
    check("the hidden copy is up", bool(until(lambda: ask("who"), 15)))
    logs, cwd = c.home + "/ai", c.home + "/work"
    os.makedirs(cwd)
    write(f"{logs}/.claude/projects/demo/{IDS['claude']}.jsonl",
          dict(type="user", cwd=cwd, message=dict(content="Please fix the orchard gate")),
          dict(type="assistant", message=dict(content=[dict(type="text", text="The orchard gate is fixed.")])),
          dict(type="user", message=dict(content=[dict(type="tool_result", content="orchard gate in a tool")])))
    write(f"{logs}/.codex/sessions/2026/01/01/rollout-2026-01-01T00-00-00-{IDS['codex']}.jsonl",
          dict(type="session_meta", payload=dict(cwd=cwd, source="cli")),
          dict(type="event_msg", payload=dict(type="user_message", message="Codex orchard gate")),
          dict(type="event_msg", payload=dict(type="agent_message", message="Codex closed the orchard gate.")))
    grok = f"{logs}/.grok/sessions/%2Ftmp/{IDS['grok']}"
    write(f"{grok}/chat_history.jsonl",
          dict(type="user", content="<user_query>Grok orchard gate</user_query>"),
          dict(type="assistant", content="Grok finished the orchard gate."))
    open(f"{grok}/summary.json", "w").write(json.dumps(dict(info=dict(cwd=cwd))))
    write(f"{logs}/.cursor/projects/a/agent-transcripts/{IDS['cursor']}/{IDS['cursor']}.jsonl",
          dict(role="user", message=dict(content=[dict(type="text", text="Cursor orchard gate")])),
          dict(role="assistant", message=dict(content=[dict(type="text", text="Cursor orchard gate done.")])))
    os.makedirs(f"{logs}/.cursor/chats/hash/{IDS['cursor']}")
    open(f"{logs}/.cursor/chats/hash/{IDS['cursor']}/meta.json", "w").write(json.dumps(dict(cwd=cwd)))
    write(f"{logs}/.gemini/antigravity-cli/brain/{IDS['agy']}/.system_generated/logs/transcript.jsonl",
          dict(type="USER_INPUT", content="<USER_REQUEST>Agy orchard gate</USER_REQUEST>"),
          dict(type="PLANNER_RESPONSE", content="Agy orchard gate done."),
          dict(type="GENERIC", content="orchard gate tool output"))
    db = f"{logs}/.local/share/opencode/opencode.db"
    os.makedirs(os.path.dirname(db), exist_ok=True)
    now = int(time.time() * 1000)
    con = sqlite3.connect(db)
    con.execute("create table session_v2(id text, title text, directory text, time_updated integer, parent_id text, time_archived integer)")
    con.execute("create table session_message(id text, session_id text, type text, seq integer, data text)")
    con.execute("create table session_part(message_id text, session_id text, ordinal integer, type text, data text)")
    con.execute("insert into session_v2 values(?,?,?,?,null,null)", (IDS["opencode"], "t", cwd, now))
    con.execute("insert into session_message values(?,?,?,?,?)",
                ("m1", IDS["opencode"], "user", 1, json.dumps(dict(text="OpenCode orchard gate"))))
    con.execute("insert into session_part values(?,?,?,?,?)",
                ("m2", IDS["opencode"], 1, "text", json.dumps(dict(text="OpenCode orchard gate done."))))
    con.execute("insert into session_part values(?,?,?,?,?)",
                ("m2", IDS["opencode"], 2, "tool", json.dumps(dict(text="orchard gate tool"))))
    con.commit()
    con.close()
    said = c.gdesk("search", "--past", "orchard gate")
    check("past search finds each AI", all(i in said for i in IDS.values()))
    check("each hit can be resumed", said.count("gdesk resume ") >= 6)
    check("the folder and a matching line are shown", cwd in said and "orchard gate" in said.lower())
    check("tool output stays out", "tool output" not in said and "in a tool" not in said)
    only = json.loads(c.gdesk("search", "--past", "--json", "--ai", "claude", "orchard gate"))
    check("one AI can be chosen", [h["id"] for h in only["matches"]] == [IDS["claude"]])
    check("open-chat search still ignores saved logs", "No AI chats are open." in c.gdesk("search", "orchard"))
    write(f"{logs}/.claude/projects/demo/aaaaaaaa-0000-4000-8000-000000000016.jsonl",
          dict(type="user", cwd=cwd, message=dict(content="\n\nBlank start orchard\nmore")))
    blank = json.loads(c.gdesk("search", "--past", "--json", "--ai", "claude", "blank start"))
    check("the request skips blank first lines", blank["matches"][0]["request"] == "Blank start orchard")
done()
