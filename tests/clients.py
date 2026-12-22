"""Use fake processes and a small, local OpenCode database inside check.sh's hidden copy."""
import json
import os
from pathlib import Path
import shlex
import sqlite3
import subprocess
import sys
import time

home = Path(os.environ["GHOSTDESK_HOME"])
root = Path(os.environ["GHOSTDESK_LOGS"])
assert root == home / "ai" and home.name.startswith("gdesk.") and (home / "gdesk.sock").is_socket()
folder = root / "same-project"
folder.mkdir()
opened = []


def g(*args, fail=False):
    r = subprocess.run(["./gdesk", *args], text=True, capture_output=True, timeout=15)
    assert (r.returncode != 0) == fail, (args, r.stderr)
    return (r.stderr if fail else r.stdout).strip()


def launch(name, *args):
    pane = g("new", "--cwd", str(folder), shlex.join([str(folder / name), *args]))
    assert pane.isdigit()
    opened.append(pane)
    return pane


def script(name, body):
    with (folder / name).open("x") as f:
        f.write("#!/bin/zsh\n" + body + "\nwhile read -r line; do echo received; done\n")
    (folder / name).chmod(0o700)


def check(label, value):
    assert value, label
    print("ok   ", label)


def wait(pane, state):
    until = time.monotonic() + 10
    while time.monotonic() < until:
        c = json.loads(g("raw", json.dumps(dict(op="find", to=pane))))
        if c["status"] == state and c.get("matched"):
            return c
        time.sleep(.35)
    raise RuntimeError((pane, state, c))


def cursor(n):
    sid = f"df000000-0000-0000-0000-{n:012d}"
    store = root / ".cursor/chats/dummy" / sid / "store.db"
    store.parent.mkdir(parents=True)
    store.touch()
    log = root / ".cursor/projects/test/agent-transcripts" / sid / (sid + ".jsonl")
    log.parent.mkdir(parents=True)
    with log.open("x") as out:
        for row in [
            {"role":"user", "message":{"content":f"</user_query><user_query>Task {n}</user_query>"}},
            {"role":"assistant", "message":{"content":[{"type":"tool_use","name":"Write","input":{"path":f"file{n}.py"}},
                                                     {"type":"text","text":f"Answer {n}"}]}},
            {"type":"turn_ended", "status":"success"}
        ]:
            print(json.dumps(row), file=out)
    return launch("cursor-agent", str(store))


script("cursor-agent", 'exec 3<"$1"')
# Run the browser check inside the test terminal. A shared background
# service intentionally ignores DESK_PANE inherited from the launching shell.
page_command = shlex.join(["env", "GHOSTDESK_HOME=" + str(home), str(Path("gdesk").resolve()), "page", "text"])
script("opencode", f"""echo 'OpenCode test'
while read -r line; do
    if [[ "$line" == page-check ]]; then
        {page_command} > "browser-$$" 2>&1
    fi
done""")
db = root / ".local/share/opencode/opencode.db"
assert db.is_file()
con = sqlite3.connect(db)
con.executescript("""
alter table session_v2 add column time_created integer;
alter table session_v2 add column time_busy integer;
alter table session_v2 add column time_idle integer;
create table session_message(id text, session_id text, seq integer, type text, data text);
create table session_part(message_id text, ordinal integer, type text, data text);
""")
try:
    a, b = cursor(1), cursor(2)
    for n, pane in enumerate((a,b), 1):
        c = wait(pane, "done")
        check(f"Cursor {n} has its own task in a shared folder", c["task"] == f"Task {n}" and c["files"] == [f"file{n}.py"])
        check(f"Cursor {n} has its own reply", g("reply", pane) == f"Answer {n}")
    check("collect Cursor replies in caller order", [row["reply"] for row in json.loads(g("replies", b, a, "--json"))]
          == ["Answer 2", "Answer 1"])
    check("no duplicate or fuzzy reply targets", "Usage" in g("replies", a, "#" + a, fail=True)
          and "Usage" in g("replies", "cursor", fail=True))
    g("raw", json.dumps(dict(op="test-label", to=int(a), text="done", name="Read file · 🔐 Waiting for confirmation")))
    check("Cursor confirmation blocks a stray message", "waiting for the user" in g("tell", a, "yes", fail=True))
    for pane in (a,b):
        g("close", pane)
        opened.remove(pane)

    # Current Cursor often writes no turn_ended. Tools mean working; a text-only reply means done.
    sid = "df000000-0000-0000-0000-000000000003"
    store = root / ".cursor/chats/dummy" / sid / "store.db"
    store.parent.mkdir(parents=True)
    store.touch()
    log = root / ".cursor/projects/test/agent-transcripts" / sid / (sid + ".jsonl")
    log.parent.mkdir(parents=True)
    with log.open("x") as out:
        print(json.dumps({"role":"user","message":{"content":"</user_query><user_query>No end marker</user_query>"}}), file=out)
        print(json.dumps({"role":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"notes.txt"}}]}}), file=out)
    bare = launch("cursor-agent", str(store))
    check("Cursor without turn_ended stays working while tools run", wait(bare, "working")["task"] == "No end marker")
    with log.open("a") as out:
        print(json.dumps({"role":"assistant","message":{"content":[{"type":"text","text":"Finished without a marker"}]}}), file=out)
    check("Cursor without turn_ended is done after a text reply", wait(bare, "done")["matched"])
    check("Cursor without turn_ended still yields the reply", g("reply", bare) == "Finished without a marker")
    g("close", bare)
    opened.remove(bare)

    for sid, outcome in [("ses_ok","succeeded"),("ses_fail","failed"),("ses_f","interrupted")]:
        con.execute("insert into session_v2 values(?,?,?,?,null,null,1,2,3)", (sid, "Matching titles", str(folder.resolve()), 3))
        for n, (kind, data) in enumerate([("user",{"text":sid}),("assistant",{"content":[]}),("idle",{"outcome":outcome})]):
            con.execute("insert into session_message values(?,?,?,?,?)", (sid+str(n), sid, n, kind, json.dumps(data)))
        for n, part in enumerate([
            {"type":"text", "text":"First"},
            {"type":"reasoning", "text":"omit me"},
            {"type":"tool", "name":"edit", "state":{"status":"completed","input":{"path":"src/yes.swift"}}},
            {"type":"tool", "name":"write", "state":{"status":"error","input":{"path":"src/no.swift"}}},
            {"type":"text", "text":"Second"}
        ]):
            con.execute("insert into session_part values(?,?,?,?)", (sid+"1", n, part["type"], json.dumps(part)))
    con.commit()
    a, b, c = launch("opencode", "--session", "ses_ok"), launch("opencode", "-s", "ses_fail"), launch("opencode", "--session", "ses_f")
    good = wait(a, "done")
    check("OpenCode 2 reads ordered text parts only", g("reply", a) == "First\nSecond")
    g("raw", json.dumps(dict(op="test-front", to=int(a))))
    check("Copy Last AI Reply targets the focused chat", g("raw", json.dumps(dict(op="test-copy-reply"))) == a)
    for _ in range(12):
        copied = json.loads(g("raw", json.dumps(dict(op="test-clip"))))
        if copied == "First\nSecond":
            break
        time.sleep(.15)
    check("Chat menu copies only the saved answer", copied == "First\nSecond")
    check("OpenCode 2 reports completed edits only", good["files"] == ["src/yes.swift"])
    check("check shows last tool", "Last tool  write" in g("check", a))
    check("OpenCode matches failed session with same title", wait(b, "failed")["task"] == "ses_fail")
    check("interrupted is distinct from done", wait(c, "interrupted")["task"] == "ses_f")
    # The shared service inherited another pane's ID. ses_f is also a prefix of ses_fail.
    service = "import subprocess; subprocess.run(['./gdesk', 'who', '--json'], start_new_session=True, check=True)"
    peers = json.loads(subprocess.check_output([sys.executable, "-c", service, "serve", "--service"], timeout=15,
                                              env=dict(os.environ, OPENCODE_SESSION_ID="ses_f", DESK_PANE=b)))
    check("OpenCode sender matches a whole session ID", [p["id"] for p in peers if p["me"]] == [c])
    batch = json.loads(g("replies", "999999", c, a, b, "--json"))
    check("one missing or failed chat never hides another answer",
          [r["status"] for r in batch] == ["missing", "interrupted", "done", "failed"]
          and [r.get("reply") for r in batch] == [None, None, "First\nSecond", None])
    check("failed turn has no successful reply", "failed" in g("reply", b, fail=True))
    check("wait returns error on failure", "failed" in g("wait", b, "5", fail=True))

    # Issue a browser request with only the conversation ID, before the
    # terminal can be found. Once identified, the same chat should retain it.
    pending = folder / "early.html"
    pending.write_text("<title>Early page</title>")
    req = json.dumps(dict(op="browse", text=str(pending)))
    early = json.loads(subprocess.check_output(["./gdesk", "raw", req], text=True,
                       env=dict(os.environ, OPENCODE_SESSION_ID="ses_new"), timeout=15))["id"]
    opened.append(early)
    blank = launch("opencode")
    working = launch("opencode", "--prompt", "pick a color")
    con.execute("update session_v2 set time_archived=1234 where id='ses_fail'")
    con.execute("update session_v2 set title='Other job' where id='ses_ok'")
    con.commit()
    # The terminal returns its pane ID before the shell has launched its child.
    for pane in (blank, working):
        until = time.monotonic() + 12
        while json.loads(g("raw", json.dumps(dict(op="find", to=pane))))["agent"] != "OpenCode":
            assert time.monotonic() < until, pane
            time.sleep(.25)
    g("raw", json.dumps(dict(op="test-label", to=int(working), name="OC | Other job")))
    until = time.monotonic() + 10
    while True:
        starting = json.loads(g("raw", json.dumps(dict(op="find", to=working))))
        if starting["title"] == "Other job":
            break
        assert time.monotonic() < until, starting
        time.sleep(.25)
    check("OpenCode cannot borrow a title while waiting for its own prompt", not starting["matched"])
    check("OpenCode drops archived sessions", not json.loads(g("raw", json.dumps(dict(op="find", to=b))))["matched"])
    now = int(time.time()*1000)
    con.execute("insert into session_v2 values(?,?,?,?,null,null,?,?,null)",
                ("ses_new", "Matching titles", str(folder.resolve()), now, now, now))
    con.executemany("insert into session_message values(?,'ses_new',?,?,?)", [
        ("req", 1, "user", '{"text":"pick a color"}'),
        ("ans", 2, "assistant", '{"content":[]}')
    ])
    con.execute("insert into session_part values('ans',0,'tool',?)",
                (json.dumps({"type":"tool", "name":"question", "state":{"status":"running"}}),))
    con.commit()
    check("OpenCode question needs input", wait(working, "needs you")["task"] == "pick a color")
    def page_for(pane):
        before = set(folder.glob("browser-*"))
        g("type", pane, "page-check")
        end = time.monotonic() + 10
        while time.monotonic() < end:
            for reply in set(folder.glob("browser-*")) - before:
                text = reply.read_text()
                if text.endswith("\n"):
                    return text
            time.sleep(.1)
        raise RuntimeError("The test chat did not answer the page check")

    check("A blank chat cannot claim a pending browser", "No browser open" in page_for(blank))
    check("A newly matched OpenCode chat retains its early page", "Early page" in page_for(working))
    idle = json.loads(g("raw", json.dumps(dict(op="find", to=blank))))
    check("Blank OpenCode chat cannot borrow a neighbor's log",
          idle["agent"] == "OpenCode" and not idle["matched"] and "pick a color" not in idle["task"])
    check("OpenCode does not copy unfinished answers", "needs you" in g("reply", working, fail=True))
    check("OpenCode question blocks a stray message", "waiting for the user" in g("tell", working, "yes", fail=True))
    con.execute("update session_v2 set time_idle=? where id='ses_new'", (now + 5000,))
    con.execute("insert into session_message values('last','ses_new',3,'assistant',?)",
                (json.dumps({"content":[{"type":"text","text":"Blue"}]}),))
    con.execute("insert into session_message values('end','ses_new',4,'idle',?)",
                (json.dumps({"outcome":"succeeded"}),))
    con.commit()
    wait(working, "done")
    check("OpenCode sees a later completion with inline content", g("reply", working) == "Blue")
finally:
    con.close()
    for pane in opened:
        g("close", pane)
