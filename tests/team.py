#!/usr/bin/env python3
"""Ask Several AIs keeps the draft, and can give each its own copy of a git project."""
import os, subprocess, sys
sys.path.insert(0, os.path.dirname(__file__))
from keep import Copy, ask, check, done, until, who

# Only echo and printf stand in for the AIs. Real claude or codex must never start from a test.
AIS = ["echo", "printf"]


def git(repo, *words):
    subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@t", *words], check=True, capture_output=True)


def form(**kw):
    """Opening the box looks at git in the background, so wait for that before touching anything in it."""
    if kw.get("open"):
        ask("test-team", open=True, cwd=kw["cwd"])
        until(lambda: ask("test-team", read=True)["looked"], 10)
        kw = {k: v for k, v in kw.items() if k not in ("open", "cwd")} | {"read": True}
    return ask("test-team", **kw)


c = Copy(keep=False)
try:
    c.start()
    plain = c.home + "/plain"
    repo = c.home + "/work/repo"
    os.makedirs(plain)
    os.makedirs(repo)
    git(repo, "init", "-q")
    git(repo, "commit", "-q", "--allow-empty", "-m", "x")
    copies = c.home + "/work/.gdesk-copies"

    s = form(open=True, cwd=plain)
    check("a folder without git cannot make copies", (s["canCopy"], s["copy"]), (False, False))
    form(press="cancel")

    s = form(open=True, cwd=repo)
    check("the copy box is off at first, and only in a git project", (s["canCopy"], s["copy"], s["open"]), (True, False, True))
    s = form(ais=[], text="keep this draft", press="ask")
    check("Ask with no AI ticked keeps the dialog and the text", (s["open"], s["text"], s["ask"]), (True, "keep this draft", False))
    s = form(ais=AIS[:1], text="   ", press="ask")
    check("Ask with no text stays unavailable", (s["open"], s["ask"]), (True, False))
    form(text="keep this draft", ais=AIS, press="cancel")
    s = form(open=True, cwd=repo)
    check("Cancel keeps the draft for next time", s["text"], "keep this draft")
    form(press="cancel")

    open(repo + "/local.txt", "w").write("not committed\n")
    s = form(open=True, cwd=repo, copy=True)
    check("uncommitted work is named in one line", "Uncommitted changes stay here. The copies won't have them." in s["note"])
    form(press="cancel")

    old = set(who())
    s = form(open=True, cwd=repo, ais=AIS, text="Fix the menu", copy=True)
    check("the box says where the copies go and what shows them", all(w in s["note"] for w in (".gdesk-copies", "gdesk copies")), True)
    s = form(press="ask")
    check("sending starts from a closed dialog", s["open"], False)
    check("each gets its own copy", bool(until(lambda: os.path.isdir(copies + "/repo-fix-the-menu-echo") and os.path.isdir(copies + "/repo-fix-the-menu-printf"), 12)))
    check("the copies do not have the uncommitted file", os.path.exists(copies + "/repo-fix-the-menu-echo/local.txt"), False)
    check("the draft is gone once they have started", bool(until(lambda: form(read=True)["text"] == "", 8)))
    check("two new chats opened", bool(until(lambda: len(set(who()) - old) == 2, 12)))
    new = sorted(set(who()) - old, key=int)
    check("they work in the copies", bool(until(lambda: all(os.path.realpath(next(p["cwd"] for w in ask("test-state")["windows"] for p in w["panes"] if p["id"] == int(i))).startswith(os.path.realpath(copies)) for i in new), 8)))
    check("gdesk copies lists them", "fix-the-menu" in c.gdesk("copies", repo))

    old = set(who())
    form(open=True, cwd=repo, ais=AIS, text="Fix the menu", copy=True)
    form(press="ask")
    check("a taken name gets a number", bool(until(lambda: os.path.isdir(copies + "/repo-fix-the-menu-2-echo"), 12)))
    check("the second pair opened", bool(until(lambda: len(set(who()) - old) == 2, 12)))
finally:
    if getattr(c, "app", None):
        c.__exit__(None, None, None)
done()
