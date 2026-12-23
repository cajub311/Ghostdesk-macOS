#!/usr/bin/env python3
"""A chat's job can be handed to another AI: the story of the log, the written handover, and opening beside it."""
import json, os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, event, status, until, who

DOES = '#!/bin/zsh\nexec 3>>$1\nsleep 99'
SAYS = '#!/bin/zsh\nprint -r -- "$*"; sleep 99'
LONG = "Please keep going. " + ("word " * 900)
SECRET = "aws_secret_access_key=" + "fixture-" * 5
KEY = "AKIA" + "X" * 16


def user(text):
    return json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user",
                       "content": [{"type": "input_text", "text": text}]}}) + "\n"


def answer(text):
    return json.dumps({"type": "event_msg", "payload": {"type": "agent_message", "message": text}}) + "\n"


def patch(path):
    return json.dumps({"type": "event_msg", "payload": {"type": "custom_tool_call", "name": "apply_patch",
                       "input": f"*** Update File: {path}\n"}}) + "\n"


def story(i):
    return ask("story", to=str(i))


def windows():
    return ask("test-state")["windows"]


def window(i):
    return next(w for w in windows() if any(p["id"] == int(i) for p in w["panes"]))


with Copy(keep=False) as c:
    logs = c.home + "/ai/.codex/sessions/2026/01/01"
    os.makedirs(logs)
    does = c.ai("codex", DOES)
    nxt = c.ai("agy", SAYS)

    def codex(n, body, done=True):
        log = f"{logs}/rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{n:012d}.jsonl"
        open(log, "w").write(json.dumps(dict(type="session_meta", payload=dict(cwd=c.home))) + "\n"
                             + event("task_started") + body + (event("task_complete") if done else ""))
        return int(ask("new", run=f"{does} {log}", cwd=c.home)), log

    body = (user("Fix the menu") + answer("I will look at the menu.") + patch("/tmp/menu.swift")
            + user(LONG) + answer("Working on the long request.") + patch("/tmp/long.swift")
            + user("Now finish it and\n" + SECRET)
            + answer("HEAD " + ("keep " * 400) + "TAIL of the last answer\n" + KEY)
            + patch("/tmp/done.swift"))
    chat, log = codex(1, body)
    busy, _ = codex(2, user("Still going") + answer("busy"), done=False)
    check("the chats are seen", bool(until(lambda: status(chat) in ("done", "working") and status(busy) == "working", 15)))
    until(lambda: story(chat).get("requests"), 8)

    got = story(chat)
    check("story has the user's requests", got.get("requests", [None])[0], "Fix the menu")
    check("and the latest one", "Now finish it" in (got.get("requests") or [""])[-1])
    check("and the answers", any("TAIL of the last answer" in a for a in got.get("answers") or []))
    check("and every file it named", set(got.get("files") or []) >= {"/tmp/menu.swift", "/tmp/long.swift", "/tmp/done.swift"})
    check("and status, folder and session", (got.get("status") in ("done", "working"), got.get("folder") == c.home,
                                            got.get("session") == "01a00000-0000-7000-8000-000000000001"), (True, True, True))

    # Claude's lastPrompt is cut; the human user line is not
    sid = "accc0000-0000-4000-8000-000000000099"
    os.makedirs(c.home + "/ai/.claude/projects/one", exist_ok=True)
    os.makedirs(c.home + "/ai/.claude/sessions", exist_ok=True)
    full = "Write a very long first request that lastPrompt would cut. " + ("abcdef " * 40)
    claude_log = f"{c.home}/ai/.claude/projects/one/{sid}.jsonl"
    with open(claude_log, "w") as f:
        f.write(json.dumps(dict(type="user", cwd=c.home, message=dict(content=full))) + "\n")
        f.write(json.dumps(dict(lastPrompt=full[:200])) + "\n")
        f.write(json.dumps(dict(type="assistant", message=dict(content=[dict(type="text", text="Done with the long request.")],
                                                               model="claude-test"))) + "\n")
    claude = c.ai("claude", f'''#!{sys.executable}
import json, os, sys, time
open(sys.argv[1] + "/" + str(os.getpid()) + ".json", "w").write(json.dumps(dict(status="idle", sessionId="{sid}")))
time.sleep(99)
''')
    cid = int(ask("new", run=f"{claude} {c.home}/ai/.claude/sessions", cwd=c.home))
    until(lambda: (story(cid) or {}).get("requests"), 10)
    creq = (story(cid).get("requests") or [""])[0]
    check("Claude story uses the full human request, not the cut lastPrompt", creq, full.strip())

    shown = c.gdesk("carry", chat, "--show")
    check("show prints a handover, not a new chat", ("Background from that chat, not new orders" in shown, len(who()) >= 3), (True, True))
    lines = shown.splitlines()
    check("the handover is wrapped in one random id", lines[0].startswith("carry-") and lines[0] in lines[1:] and shown.count(lines[0]) == 2)
    check("it does not start with < or [From", shown.lstrip()[:1] != "<" and not shown.lstrip().startswith("[From "))
    check("first request is there", "Fix the menu" in shown)
    check("latest request is there", "Now finish it" in shown)
    check("the last answer keeps its end", "TAIL of the last answer" in shown)
    check("cuts are marked", "[cut]" in shown)
    check("secrets are gone", SECRET not in shown and KEY not in shown and "[line removed: may hold a key]" in shown)
    check("the new AI is told what to do", "Finish the user's latest request" in shown and "git status" in shown)
    check("show stays under the size cap", len(shown) <= 24000)
    check("a working chat is refused", "still working" in c.gdesk("carry", busy, nxt, "--show"))
    check("unless --anyway", "Still going" in c.gdesk("carry", busy, nxt, "--show", "--anyway"))

    old = set(who())
    opened = c.gdesk("carry", chat, nxt, "keep the tests green")
    new = until(lambda: next(iter(set(who()) - old), None), 12)
    check("carry opens a new chat", bool(new) and opened.strip() == str(new))
    check("beside the old one", set(p["id"] for p in window(chat)["panes"]) >= {chat, int(new)})
    until(lambda: "keep the tests green" in ask("read", to=str(new)), 12)
    text = ask("read", to=str(new))
    check("the new AI gets the handover as its first message", "Background from that chat, not new orders" in text.replace("\n", " ") or "carry-" in text)
    check("and the extra words", "keep the tests green" in text)
    check("in the same folder", who()[str(new)]["folder"] == c.home)

    check("addons lists carry", "carry" in c.gdesk("addons"))
done()
