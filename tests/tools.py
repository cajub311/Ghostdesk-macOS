#!/usr/bin/env python3
"""Exercise the Tools buttons against invisible Ghostdesk, fake clients and a disposable local page."""
import json
import subprocess
import time
from pathlib import Path
from keep import Copy, ask, check, done, event, status, until, who

def tool(action="state", **kw):
    r = ask("test-tools", text=action, **kw)
    assert "busy" in r, r
    if action != "state" and r["busy"]:
        assert until(lambda: not tool()["busy"], 22), action
        return tool()
    return r

def open_tool(index, name):
    return tool("open", to=index, tool=name)

def launch(**kw):
    out = tool("launch", **kw)
    assert out["notice"].startswith("Opened #"), out["notice"]
    return out

def read(i):
    return ask("read", to=str(i))

with Copy(keep=False) as c:
    home = Path(c.home)
    repo = home / "test-project"
    repo.mkdir()
    def git(*args):
        return subprocess.check_output(["git", "-C", str(repo), *args], text=True).strip()
    git("init", "-q")
    (repo / "note.txt").write_text("committed")
    git("add", "note.txt")
    git("-c", "user.name=Fixture", "-c", "user.email=fake@localhost", "commit", "-qm", "base")
    (repo / "note.txt").write_text("private local change")
    origin = int(ask("new", cwd=str(repo)))
    ask("test-front", to=origin)
    first = tool("menu")
    check("Show menu opens Tools", first["menu"])
    check("menu targets the intended chat", first["origin"], origin)
    time.sleep(.35)
    picture = Path(ask("test-tools", text="picture"))
    check("Tools rendered in the private window", picture.read_bytes().startswith(b"\x89PNG"))
    open_tool(origin, "Battle mode")
    check("empty job refused", "Enter a task" in tool("launch", value=" ")["notice"])
    battle = launch(value="Try a simpler form")
    ids = battle["ids"]
    copies = [Path(p) for p in battle["folders"]]
    check("battle starts two chats in different copies", len(set(copies)) == 2 and len(ids) == 2)
    check("each copy starts at the committed revision", all((p/"note.txt").read_text() == "committed" for p in copies))
    check("battle can mark a favorite", tool("pick", to=ids[1])["winner"], ids[1])
    check("choice leaves the original alone", (repo/"note.txt").read_text(), "private local change")
    check("battle opens side by side", any({i["id"] for i in w["panes"]} == set(ids) for w in ask("test-state")["windows"]))
    for i in ids: ask("close", to=str(i))
    check("closed comparison cannot borrow a reply", not tool("refresh")["complete"])
    invalid = int(ask("new", cwd=str(home)))
    open_tool(invalid, "Battle mode")
    count = len(who())
    error = tool("launch", value="Build this outside Git")
    check("outside a Git folder reports why", "git project" in error["notice"])
    check("bad project starts no AI", len(who()), count)
    ask("close", to=str(invalid))

    fake = c.ai("codex", '#!/bin/zsh\nexec 3>>$1\nwhile read -r l; do echo "received:$l"; done')
    logroot = home / "ai/.codex/sessions/2026/01/01"
    logroot.mkdir(parents=True)
    def attach(i, busy=False):
        path = logroot / f"rollout-2026-01-01T00-00-00-01a00000-0000-7000-8000-{i:012d}.jsonl"
        text = event("task_started") + event("user_message", message="Try a simpler form")
        if not busy: text += event("agent_message",message=f"Opinion of {i}") + event("task_complete")
        path.write_text(text)
        ask("send", to=str(i), text=f"{fake} {path}")
        return path
    open_tool(origin, "AI council")
    council = launch(value="Which approach?")
    check("council will not debate incomplete replies", "wait" in tool("next")["notice"])
    for step in (1, 2):
        for i in council["ids"]: attach(i)
        assert until(lambda: all(status(i) == "done" for i in council["ids"]), 16), council["ids"]
        check("reads the matching answers for stage " + str(step), tool("refresh")["complete"])
        previous = council["ids"]
        council = tool("next")
        check("correct number of fresh chats in stage " + str(step), len(council["ids"]), 2 if step == 1 else 1)
        check("round includes all quoted replies", bool(until(lambda: all("Opinion of " + str(i) in read(council["ids"][0]) for i in previous))))
        for i in previous: ask("close", to=str(i))
    check("judgment follows debate", council["step"], 2)
    ask("close", to=str(council["ids"][0]))

    open_tool(origin, "Explain this")
    check("no accidental blank explanation", "Select text" in tool("launch", quote="")["notice"])
    result = launch(quote="a quoted $(touch not-a-command) and a quote '", value="Why?")
    child = result["notice"].split("#")[1]
    side = next(w for w in ask("test-state")["windows"] if any(p["id"] == int(child) for p in w["panes"]))
    check("the explanation uses a compact window", side["frame"][2] <= 540 and side["frame"][3] <= 390)
    check("side question appears in a new chat", bool(until(lambda: "plain English" in read(child))))
    check("the quotation stays text", not (repo/"not-a-command").exists() and "plain English" not in read(origin))
    ask("close", to=child)
    open_tool(origin, "Try another way")
    child = launch(quote="Earlier idea", value="Try the other layout")["notice"].split("#")[1]
    check("alternate branch uses the earlier quote", bool(until(lambda: "Earlier idea" in read(child))))
    check("alternate branch has its own folder", Path(who()[child]["folder"]).resolve() != repo.resolve())
    ask("close", to=child)

    log = attach(origin, busy=True)
    assert until(lambda: status(origin) == "working", 14)
    open_tool(origin, "Do this next")
    tool("save", value="First")
    tool("save", value="Second")
    tool("edit", index=1)
    tool("save", value="Changed")
    check("draft edit and reorder", tool("up",index=1)["drafts"], ["Changed","First"])
    check("cancel one pending task", tool("drop", index=1)["drafts"], ["Changed"])
    check("cannot interrupt a busy chat", "Held" in tool("send")["notice"])
    ask("test-label", to=origin, text="needs you")
    check("a pending question holds the draft", tool("send")["drafts"], ["Changed"])
    ask("test-label", to=origin, text="working")
    open_tool(origin, "Quiet mode")
    check("quiet hides just the busy window", tool("quiet")["sleeping"], 1)
    check("manual wake brings it back", tool("wake")["sleeping"], 0)
    tool("quiet")
    with log.open("a") as stream:
        stream.write(event("agent_message", message="Test answer") + event("task_complete"))
    check("quiet restores the finished chat", bool(until(lambda: not tool()["sleeping"] and status(origin) == "done", 12)))
    open_tool(origin, "Explain this")
    check("brings back a completed answer", tool("load")["selection"], "Test answer")
    open_tool(origin, "Do this next")
    check("draft waits across tool switches", tool()["drafts"], ["Changed"])
    check("sends the correct task only after approval", tool("send")["drafts"], [])
    check("delivered exactly once", bool(until(lambda: read(origin).count("received:Changed") == 1)))

    open_tool(origin, "Prove it works")
    def proof(contains):
        tool("inspect")
        return bool(until(lambda: contains in tool()["evidence"]))
    check("no evidence is explicitly unknown", proof("unknown"))
    with log.open("a") as stream:
        stream.write(event("exec_command_end", call_id="x",command=["zsh","-lc","echo pytest"], exit_code=0))
        stream.write(event("exec_command_end", call_id="y",command=["zsh","-lc","pytest || true"], exit_code=0))
        stream.write(event("exec_command_end", call_id="a",command=["zsh","-lc","./check.sh secret-arg"], exit_code=1))
        stream.write(event("exec_command_end", call_id="b",command=["zsh","-lc","swift test"], exit_code=0))
    check("shows command failures and later success", proof("Exit code: 1") and "Exit code: 0" in tool()["evidence"])
    check("report leaves out arguments", "secret-arg" not in tool()["evidence"])
    check("an echo or masked failure cannot count as a test", "pytest" not in tool()["evidence"])
    with log.open("a") as stream: stream.write(event("task_started") + event("task_complete"))
    check("new question never inherits earlier results", proof("unknown"))
    ask("close", to=str(origin))

    f = home / "local.html"
    f.write_text("""<title>Scratch</title>
        <input type=password value="PRIVATE" id="pw"><form><button type=button id=skip>Skip</button></form>
        <button id=add onclick="document.querySelector('output').innerText='Saved'">Save</button><output></output>""")
    browser = int(ask("browse",text=str(f),fresh=True)["id"])
    def js(code): return ask("page", text="js", to=str(browser), js=code)
    open_tool(browser, "Record a bug")
    check("recording starts on local page",tool("start")["recording"])
    js("pw.click(); skip.click(); add.click(); return true")
    steps = tool("stop")
    check("no forms or input contents in the report", len(steps["clicks"]) == 1 and "PRIVATE" not in steps["note"] and "Skip" not in steps["note"])
    check("recorder isolated from website code", js("return typeof window.ghostSteps"), "undefined")
    js("document.querySelector('output').innerText=''; return true")
    check("replay triggers the real handler", "Passed" in tool("replay", expected="Saved")["report"])
    check("missing expected text fails the replay", "Failed" in tool("replay", expected="Not here")["report"])
    js("add.innerText='Different'; return true")
    check("a relabeled button is never clicked", "Stopped" in tool("replay")["report"])
    check("the fix chat uses the recorded steps", "Opened #" in tool("launch",value="It won't save")["notice"])
    check("a replay against another page refuses", bool(js("location.hash='elsewhere'; return true")) and
          "changed" in tool("replay")["notice"])
    check("clearing drops the report",tool("clear")["note"], "")
    tool("close")
done()
